#!/usr/bin/env python3
"""Read-on-GPU, write-on-CPU proxy for Inkling 2 Mini (run.sh MODE=handover; hand-off §24.2 and §24.4).

Sits in front of two llama-server processes on this Mac:
  reader  GPU placement (-ngl 99 -ncmoe 99): reads long prompts quickly, writes slowly
  writer  CPU placement: writes quickly and answers every request

A generation request with many new tokens is first sent to the reader with a one-token limit. Its slot
state (with the server's own context checkpoints, so the convolution state can be rewound) is saved,
restored into the writer, and the original request goes to the writer, which then has only the last few
prompt tokens left to read. Everything else is passed straight to the writer. If any step of the
hand-over fails, the writer simply reads the prompt itself.

A server that stops making progress is noticed through its /slots counters, whatever kind of request it is
working on: no new token for --stall-write seconds while writing, or no progress for --stall-read seconds while
reading. The request is then cancelled: a stuck reader means the writer reads the prompt itself, a stuck writer
means the client gets an error and the next request can run.

    python3 proxy.py --listen 8090 --reader 8091 --writer 8092 --slots DIR [--min-new 1500] [--reader-ctx 16384]
                     [--stall-write 120] [--stall-read 600]

Listens on 127.0.0.1 only. The log holds timings and counts, never prompt text. One generation at a time.
"""
import argparse, http.client, http.server, json, os, select, socket, socketserver, sys, threading, time

A = None                              # parsed arguments
GEN = {"/v1/messages": "anthropic", "/v1/chat/completions": "chat", "/chat/completions": "chat",
       "/completion": "raw", "/completions": "raw", "/v1/completions": "raw", "/v1/responses": "responses"}
SLOT_FILE = "handover.bin"
HOP = {"connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "te", "trailer", "transfer-encoding", "upgrade", "content-length", "host"}
gate = threading.Lock()               # the writer has one slot: one generation (and hand-over) at a time
stuck = {}                            # port -> id of a task that did not stop when it was cancelled
served = []                           # canonical texts of the conversations the writer should still hold
MAX_SERVED = 4
STALLED = "The model stopped making progress, so this request was cancelled. Please try again."


def log(**kw):
    print(json.dumps({"t": time.strftime("%H:%M:%S"), **kw}), flush=True)


def has_media(x):
    if isinstance(x, dict):
        if x.get("type") in ("image", "image_url", "input_image", "input_audio", "audio", "document", "file", "input_file", "video_url"):
            return True
        return any(has_media(v) for v in x.values()) or "multimodal_data" in x
    return any(has_media(v) for v in x) if isinstance(x, list) else False


def flat(x):
    """Text of a message's content. Only used to estimate how much of a request is new."""
    if x is None:
        return ""
    if isinstance(x, str):
        return x
    if isinstance(x, list):
        return "\n".join(flat(i) for i in x)
    if isinstance(x, dict):
        x = {k: v for k, v in x.items() if k != "cache_control"}
        return x["text"] if set(x) <= {"type", "text"} and isinstance(x.get("text"), str) else json.dumps(x, sort_keys=True, ensure_ascii=False)
    return str(x)


def parts(kind, body):
    """The request as a list of (role, text) pieces in prompt order."""
    if kind == "raw":
        p = body.get("prompt", "")
        return [("prompt", p if isinstance(p, str) else json.dumps(p))]
    out = [("tools", json.dumps(body["tools"], sort_keys=True, ensure_ascii=False))] if body.get("tools") else []
    for k in ("system", "instructions"):
        if body.get(k):
            out.append(("system", flat(body[k])))
    msgs = body.get("input" if kind == "responses" else "messages") or []
    if isinstance(msgs, str):
        msgs = [{"role": "user", "content": msgs}]
    for m in msgs:
        if isinstance(m, dict):
            out.append((m.get("role", m.get("type", "")), flat(m.get("content")) + flat(m.get("tool_calls"))))
    return out


def new_text(kind, body):
    """(canonical text, the part the writer hasn't read yet, as far as the proxy can tell)"""
    ps = parts(kind, body)
    text = "".join(f"\x02{r}\x03{t}" for r, t in ps)
    best = max((len(os.path.commonprefix([text, s])) for s in served), default=0)
    if best == 0:
        return text, text
    tail, pos, skipped = [], 0, False
    for r, t in ps:
        piece = f"\x02{r}\x03{t}"
        if pos + len(piece) > best:
            rest = piece[max(0, best - pos):]
            # the writer wrote this reply itself, so it is already in its cache
            if r == "assistant" and not skipped and pos >= best and any(best == len(s) for s in served):
                skipped = True
            else:
                tail.append(rest)
        pos += len(piece)
    return text, "".join(tail)


def request(port, method, path, body=None, headers=None, watch=None, timeout=7200):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    c.connect()
    if watch:
        watch.add(c.sock)                  # the connection object forgets its socket when the answer says "Connection: close"
    c.request(method, path, body=body, headers=headers or {})
    return c, c.getresponse()


def call(port, path, obj, watch=None, timeout=7200):
    c, r = request(port, "POST", path, json.dumps(obj).encode(), {"Content-Type": "application/json"}, watch, timeout)
    try:
        data = r.read()
        try:
            out = json.loads(data)
        except ValueError:
            out = {}
        return r.status, out
    finally:
        c.close()


class Watch:
    """Notices when the client hangs up and cuts the upstream connections, which cancels the work there."""
    def __init__(self, sock):
        self.sock, self.socks, self.gone, self.done = sock, [], threading.Event(), threading.Event()
        threading.Thread(target=self.loop, daemon=True).start()

    def add(self, sock):
        self.socks.append(sock)

    def cut(self):
        for s in list(self.socks):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:                # already closed
                pass

    def loop(self):
        while not self.done.wait(0.5):
            try:
                r, _, _ = select.select([self.sock], [], [], 0)
                if r and self.sock.recv(1, socket.MSG_PEEK) == b"":
                    break
            except (OSError, ValueError):
                break
        if self.done.is_set():
            return
        self.gone.set()
        while not self.done.wait(0.2):     # a connection may be opened just after the hang-up was seen
            self.cut()


def progress(port, timeout):
    """(busy, task, tokens read, tokens written) of a server's slot; None if it did not answer, () if it doesn't say."""
    try:
        c, r = request(port, "GET", "/slots", timeout=timeout)
        try:
            s = json.loads(r.read())[0] if r.status == 200 else None
        finally:
            c.close()
        if s is None:
            return ()
        n = s.get("next_token") or [{}]
        n = n[0] if isinstance(n, list) else n
        return bool(s["is_processing"]), s.get("id_task"), s.get("n_prompt_tokens_processed", 0), n.get("n_decoded", 0)
    except (OSError, http.client.HTTPException):
        return None
    except (ValueError, KeyError, IndexError, TypeError, AttributeError):
        return ()


class Stall:
    """Cuts a request's connections when its server makes no progress. Use as a context manager around the request."""
    def __init__(self, port, watch):
        self.port, self.watch, self.over, self.stalled, self.task = port, watch, threading.Event(), False, None
        self.writing = False               # set when part of the answer has passed through

    def __enter__(self):
        threading.Thread(target=self.loop, daemon=True).start()
        return self

    def __exit__(self, *exc):
        self.over.set()

    def loop(self):
        last, since = None, time.time()
        while not self.over.wait(A.stall_poll):
            p = progress(self.port, A.stall_write)
            now = time.time()
            if p == ():                    # this server doesn't report its progress, so a stall can't be told from work
                return
            if p is not None and (p != last or not p[0]):
                last, since = p, now
                continue
            if now - since > (A.stall_write if self.writing or last and last[3] > 0 else A.stall_read) and not self.over.is_set():
                self.stalled, self.task = True, last[1] if last else None
                while not self.over.wait(0.2):     # until the request gives up
                    self.watch.cut()
                return


def settle(port, task):
    """Wait for a cancelled task to stop (normally a couple of seconds); remember it if it doesn't."""
    end = time.time() + A.settle
    while time.time() < end:
        p = progress(port, min(10, A.settle))
        if p is not None and not (p and p[0] and p[1] == task):
            return
        time.sleep(0.2)
    stuck[port] = task


def is_stuck(port):
    if port not in stuck:
        return False
    p = progress(port, min(10, A.settle))
    if p is None or (p and p[0] and p[1] == stuck[port]):
        return True
    del stuck[port]
    return False


def hand_over(kind, path, body, watch):
    """Read on the reader and move the state to the writer. Returns (moved, info)."""
    info = {}
    b = dict(body, stream=False)
    for k in ("max_completion_tokens", "n_predict", "max_tokens", "max_output_tokens", "stream_options"):
        b.pop(k, None)
    b["max_output_tokens" if kind == "responses" else "n_predict" if path in ("/completion", "/completions") else "max_tokens"] = 1
    b.pop("n", None)
    b.pop("id_slot", None)
    f = os.path.join(A.slots, SLOT_FILE)
    restored = False
    try:
        t = time.time()
        with Stall(A.reader, watch) as stall:
            try:
                st, out = call(A.reader, path, b, watch)
            except (OSError, http.client.HTTPException):
                if not stall.stalled or watch.gone.is_set():
                    raise
        if stall.stalled:
            info["read_s"], info["fail"] = round(time.time() - t, 1), "reader stalled"
            settle(A.reader, stall.task)
            return False, info
        info["read_s"] = round(time.time() - t, 1)
        tm = out.get("timings") or {}
        u = out.get("usage") or {}
        info["read_tokens"] = tm.get("prompt_n", u.get("input_tokens", u.get("prompt_tokens")))
        if st != 200:
            info["fail"] = f"reader status {st}"
            return False, info
        t = time.time()
        st, out = call(A.reader, "/slots/0?action=save", {"filename": SLOT_FILE}, watch, 600)
        info["save_s"], info["state_mb"] = round(time.time() - t, 1), round(out.get("n_written", 0) / 1e6)
        if st != 200 or not out.get("n_saved"):
            info["fail"] = f"save status {st}"
            return False, info
        t = time.time()
        restored = True                    # from here on the writer's old contents may be gone
        st, out = call(A.writer, "/slots/0?action=restore", {"filename": SLOT_FILE}, watch, 600)
        info["restore_s"], info["state_tokens"] = round(time.time() - t, 1), out.get("n_restored")
        if st != 200 or not out.get("n_restored"):
            info["fail"] = f"restore status {st}"
            return False, info
        return True, info
    except (OSError, http.client.HTTPException) as e:
        info["fail"] = type(e).__name__
        return False, info
    finally:
        if restored:
            served.clear()
        try:
            os.remove(f)                   # it holds the conversation
        except OSError:
            pass


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "inkling-handover"

    def log_message(self, *args):
        pass

    def do_any(self):
        path = self.path.split("?")[0]
        if self.headers.get("Transfer-Encoding"):
            return self.fail(411, "Content-Length required")
        try:
            raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        except ValueError:
            return self.fail(400, "bad Content-Length")
        if self.command == "POST" and path.startswith("/slots"):
            return self.fail(403, "slot actions are not available through the proxy")
        kind = GEN.get(path) if self.command == "POST" else None
        body = None
        if kind:
            try:
                body = json.loads(raw)
            except ValueError:
                body = None
            if not isinstance(body, dict):
                kind = None
        watch = Watch(self.connection)
        try:
            if not kind:
                self.relay(raw, watch)
                return
            t0 = time.time()
            while not gate.acquire(timeout=0.5):
                if watch.gone.is_set():
                    return
            try:
                if not watch.gone.is_set():
                    self.generate(kind, path, body, raw, watch, t0)
            finally:
                gate.release()
        finally:
            watch.done.set()

    do_GET = do_POST = do_PUT = do_DELETE = do_OPTIONS = do_HEAD = do_PATCH = do_any

    def generate(self, kind, path, body, raw, watch, t0):
        rec = {"path": path, "stream": bool(body.get("stream")), "waited_s": round(time.time() - t0, 1)}
        route, text, est = "writer", "", 0
        try:
            text, fresh = new_text(kind, body)
            if has_media(body):
                rec["why"] = "media"
            elif kind == "raw" and not isinstance(body.get("prompt"), str):
                est = len(body["prompt"]) if isinstance(body.get("prompt"), list) else 0
            else:
                est = len(fresh) // 3
                if est >= A.min_new // 2:  # close enough to matter: count properly
                    st, out = call(A.writer, "/tokenize", {"content": fresh}, watch, 60)
                    est = len(out.get("tokens", [])) if st == 200 else est
            rec["est_new"] = est
            if "why" not in rec:
                if est < A.min_new:
                    rec["why"] = "short"
                elif len(text) / 3.0 > A.reader_ctx and len(call(A.writer, "/tokenize", {"content": text}, watch, 60)[1].get("tokens", [])) > A.reader_ctx - 600:
                    rec["why"] = "longer than the reader's context"
                elif is_stuck(A.reader):
                    rec["why"] = "the reader is stuck"
                else:
                    route = "handover"
        except Exception as e:             # routing must never break a request
            rec["why"] = f"routing error {type(e).__name__}"
            route = "writer"
        if route == "handover":
            moved, info = hand_over(kind, path, body, watch)
            rec.update(info)
            route = "handover" if moved else "handover (cancelled)" if watch.gone.is_set() else "writer (hand-over failed)"
        rec["route"] = route
        if watch.gone.is_set():
            log(**rec, result="client hung up")
            return
        t = time.time()
        if is_stuck(A.writer):
            log(**rec, result="refused, the writer is stuck")
            return self.fail(503, "The model is stuck on an earlier request. Stop it with Ctrl-C and start it again.")
        with Stall(A.writer, watch) as stall:
            status, first = self.relay(raw, watch, kind, stall)
        if stall.stalled and not watch.gone.is_set():
            served.clear()
            settle(A.writer, stall.task)
            log(**rec, status=status, result="writer stalled", total_s=round(time.time() - t0, 1), still_stuck=A.writer in stuck)
            return
        rec.update(status=status, writer_first_byte_s=round((first or time.time()) - t, 1), total_s=round(time.time() - t0, 1))
        if status == 200 and text:
            served[:] = ([s for s in served if not text.startswith(s)] + [text])[-MAX_SERVED:]
        log(**rec, result="client hung up" if watch.gone.is_set() else "ok")

    def relay(self, raw, watch, kind=None, stall=None):
        """Pass the request to the writer unchanged and stream the answer back."""
        c, started, stream = None, False, False
        try:
            hdr = {k: v for k, v in self.headers.items() if k.lower() not in HOP}
            try:
                c, r = request(A.writer, self.command, self.path, raw or None, hdr, watch)
            except (OSError, http.client.HTTPException):
                if stall and stall.stalled:
                    if not watch.gone.is_set():
                        self.fail(504, STALLED)
                    return 504, None
                if not watch.gone.is_set():
                    self.fail(502, "the writer is not answering")
                return 502, None
            self.send_response_only(r.status, r.reason)
            length = r.getheader("Content-Length")
            for k, v in r.getheaders():
                if k.lower() not in HOP:
                    self.send_header(k, v)
            chunked = length is None and self.command != "HEAD" and r.status not in (204, 304)
            if length is not None:
                self.send_header("Content-Length", length)
            elif chunked:
                self.send_header("Transfer-Encoding", "chunked")
            else:
                self.send_header("Content-Length", "0")
            self.end_headers()
            started, stream = True, chunked and "event-stream" in (r.getheader("Content-Type") or "")
            first = None
            while self.command != "HEAD":
                d = r.read1(65536)
                if not d:
                    break
                first = first or time.time()
                if stall and b"data:" in d and b"prompt_progress" not in d:
                    stall.writing = True
                self.wfile.write(b"%x\r\n%s\r\n" % (len(d), d) if chunked else d)
                self.wfile.flush()
            if stall and stall.stalled:
                return self.stop_stalled(kind, stream), first
            if chunked:
                self.wfile.write(b"0\r\n\r\n")
            return r.status, first
        except (OSError, http.client.HTTPException):
            self.close_connection = True   # the client went away, or the writer stopped mid-answer
            if stall and stall.stalled and not watch.gone.is_set():
                return self.stop_stalled(kind, started and stream), None
            return 499 if watch.gone.is_set() else 502, None
        finally:
            if c:
                c.close()

    def stop_stalled(self, kind, stream):
        """The answer has begun, so the error can only be told inside a stream; otherwise the connection just ends."""
        self.close_connection = True
        if stream:
            err = {"type": "error", "error": {"type": "api_error", "message": STALLED, "code": 504}}
            if kind == "responses":
                err = {"type": "error", "code": "server_error", "message": STALLED, "param": None}
            d = (b"" if kind in ("chat", "raw") else b"event: error\n") + b"data: " + json.dumps(err).encode() + b"\n\n"
            try:
                self.wfile.write(b"%x\r\n%s\r\n0\r\n\r\n" % (len(d), d))
                self.wfile.flush()
            except OSError:
                pass
        return 504

    def fail(self, code, msg):
        data = json.dumps({"type": "error", "error": {"message": msg, "type": "proxy_error", "code": code}}).encode()
        self.send_response_only(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(data)
        self.close_connection = True


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def handle_error(self, request, client_address):
        e = sys.exc_info()[1]              # a client that drops its connection is normal; log anything else by type only
        if not isinstance(e, OSError):
            log(error=type(e).__name__)


def main(argv=None):
    global A
    p = argparse.ArgumentParser()
    p.add_argument("--listen", type=int, default=8090)
    p.add_argument("--reader", type=int, default=8091)
    p.add_argument("--writer", type=int, default=8092)
    p.add_argument("--slots", required=True, help="folder both servers use as --slot-save-path")
    p.add_argument("--min-new", type=int, default=1500, help="hand over when at least this many tokens are new")
    p.add_argument("--reader-ctx", type=int, default=16384)
    p.add_argument("--stall-write", type=float, default=120, help="cancel after this many seconds without a new token")
    p.add_argument("--stall-read", type=float, default=600, help="cancel after this many seconds without progress in reading")
    p.add_argument("--stall-poll", type=float, default=10, help="seconds between progress checks")
    p.add_argument("--settle", type=float, default=30, help="seconds a cancelled task may take to stop")
    A = p.parse_args(argv)
    os.makedirs(A.slots, mode=0o700, exist_ok=True)
    os.chmod(A.slots, 0o700)
    s = Server(("127.0.0.1", A.listen), Handler)
    log(listening=A.listen, reader=A.reader, writer=A.writer, min_new=A.min_new, reader_ctx=A.reader_ctx)
    return s


if __name__ == "__main__":
    try:
        main().serve_forever()
    except KeyboardInterrupt:
        sys.exit(0)

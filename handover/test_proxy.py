#!/usr/bin/env python3
"""Tests of proxy.py against fake reader and writer servers (no model). Run: python3 -m unittest -v test_proxy"""
import http.client, http.server, json, os, socket, socketserver, sys, tempfile, threading, time, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import proxy

class Fake:
    """Records requests; behaviour is set per test."""
    def __init__(self, name):
        self.name, self.seen, self.hung_up, self.active, self.max_active = name, [], 0, 0, 0
        self.delay, self.status, self.save_ok, self.restore_ok, self.chunks, self.chunk_delay = 0, 200, True, True, 3, 0.15
        self.decoded, self.processed, self.task, self.slots_status, self.slots_delay, self.hang_after, self.stays_busy, self.rate, self.close_conn = 0, 5, 0, 200, 0, None, False, 0, False
        self.lock = threading.Lock()
        fake = self
        class H(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            def log_message(self, *a): pass
            def reply(self, code, obj):
                d = json.dumps(obj).encode()
                self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(d))); self.end_headers(); self.wfile.write(d)
            def do_GET(self):
                if self.path == "/slots":
                    time.sleep(fake.slots_delay)
                    if fake.rate and fake.active: fake.decoded += fake.rate
                    return self.reply(fake.slots_status, [{"id": 0, "is_processing": fake.active > 0 or fake.stays_busy, "id_task": fake.task, "n_prompt_tokens_processed": fake.processed, "next_token": [{"n_decoded": fake.decoded}]}])
                fake.seen.append(("GET", self.path, b"")); self.reply(200, {"path": self.path, "from": fake.name})
            def do_POST(self):
                raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                fake.seen.append(("POST", self.path, raw))
                p = self.path
                if p == "/tokenize": return self.reply(200, {"tokens": list(range(len(json.loads(raw)["content"]) // 4))})
                if "action=save" in p:
                    if not fake.save_ok: return self.reply(500, {"error": {}})
                    open(os.path.join(SLOTS, json.loads(raw)["filename"]), "w").write("state")
                    return self.reply(200, {"n_saved": 10, "n_written": 1000000})
                if "action=restore" in p:
                    ok = fake.restore_ok and os.path.exists(os.path.join(SLOTS, json.loads(raw)["filename"]))
                    return self.reply(200 if ok else 400, {"n_restored": 10} if ok else {"error": {}})
                with fake.lock: fake.task += 1; fake.active += 1; fake.max_active = max(fake.max_active, fake.active)
                try:
                    end = time.time() + fake.delay
                    while time.time() < end:        # notice a hang-up the way llama-server does
                        time.sleep(0.1)
                        self.connection.setblocking(False)
                        try:
                            if self.connection.recv(1, socket.MSG_PEEK) == b"": fake.hung_up += 1; return
                        except (BlockingIOError, OSError): pass
                        finally: self.connection.setblocking(True)
                    try: body = json.loads(raw)
                    except ValueError: return self.reply(400, {"error": {}})
                    if fake.status != 200: return self.reply(fake.status, {"error": {"message": "fake"}})
                    if body.get("stream"):
                        self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.send_header("Transfer-Encoding", "chunked")
                        if fake.close_conn: self.send_header("Connection", "close")
                        self.end_headers()
                        for i in range(fake.chunks):
                            if i == fake.hang_after:            # stuck: only keep-alive lines from here on, until cut off
                                try:
                                    while True: self.wfile.write(b"9\r\n: ping  \n\r\n"); self.wfile.flush(); time.sleep(0.2)
                                except OSError: fake.hung_up += 1; return
                            d = b"data: %d\n\n" % i
                            try: self.wfile.write(b"%x\r\n%s\r\n" % (len(d), d)); self.wfile.flush()
                            except OSError: fake.hung_up += 1; return
                            time.sleep(fake.chunk_delay)
                        self.wfile.write(b"0\r\n\r\n")
                    else: self.reply(200, {"from": fake.name, "timings": {"prompt_n": 5}})
                finally:
                    with fake.lock: fake.active -= 1
        class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True; allow_reuse_address = True
        self.srv = S(("127.0.0.1", 0), H); self.port = self.srv.server_address[1]
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
    def gen(self): return [json.loads(b) for m, p, b in self.seen if m == "POST" and p in proxy.GEN]
    def paths(self): return [p for m, p, b in self.seen]
    def close(self): self.srv.shutdown(); self.srv.server_close()

SLOTS = tempfile.mkdtemp()
LONG = "word " * 4000
def msg(text, role="user"): return {"role": role, "content": text}

class T(unittest.TestCase):
    def setUp(self):
        self.r, self.w = Fake("reader"), Fake("writer")
        proxy.served.clear(); proxy.stuck.clear()
        self.log = []; proxy.log = lambda **k: self.log.append(k)
        self.p = proxy.main(["--listen", "0", "--reader", str(self.r.port), "--writer", str(self.w.port), "--slots", SLOTS, "--reader-ctx", "16384"])
        self.port = self.p.server_address[1]
        threading.Thread(target=self.p.serve_forever, daemon=True).start()
    def tearDown(self):
        self.p.shutdown(); self.p.server_close(); self.r.close(); self.w.close()
        self.assertFalse(os.path.exists(os.path.join(SLOTS, proxy.SLOT_FILE)), "state file left behind")
        self.assertTrue(proxy.gate.acquire(timeout=3), "gate still held"); proxy.gate.release()
    def post(self, path, body, raw=None, method="POST", headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=20)
        c.request(method, path, raw if raw is not None else json.dumps(body).encode(), dict({"Content-Type": "application/json"}, **(headers or {})))
        r = c.getresponse(); d = r.read(); c.close()
        with proxy.gate: pass                       # the answer arrives before the log line; the proxy holds its lock until both are done
        return r.status, d
    def chat(self, msgs, **k): return self.post("/v1/chat/completions", dict({"messages": msgs}, **k))
    def routes(self): return [k["route"] for k in self.log if "route" in k]

    def test_short_goes_to_writer(self):
        self.assertEqual(self.chat([msg("hi")])[0], 200); self.assertEqual(self.r.seen, []); self.assertEqual(self.routes(), ["writer"])
    def test_long_is_handed_over_and_body_is_unchanged(self):
        raw = json.dumps({"messages": [msg(LONG)], "max_tokens": 700, "stream": False, "z": 1}, indent=3).encode()
        s, d = self.post("/v1/chat/completions", None, raw=raw)
        self.assertEqual((s, json.loads(d)["from"]), (200, "writer"))
        self.assertEqual(self.r.gen()[0]["max_tokens"], 1); self.assertFalse(self.r.gen()[0]["stream"]); self.assertEqual(self.r.gen()[0]["messages"], [msg(LONG)])
        self.assertIn(("POST", "/v1/chat/completions", raw), self.w.seen)
        self.assertEqual([p for p in self.r.paths() if "slots" in p], ["/slots/0?action=save"]); self.assertEqual([p for p in self.w.paths() if "slots" in p], ["/slots/0?action=restore"])
        order = [p for m, p, b in self.w.seen if p != "/tokenize"]; self.assertLess(order.index("/slots/0?action=restore"), order.index("/v1/chat/completions"))
    def test_anthropic_tools_and_completion_limits(self):
        b = {"system": [{"type": "text", "text": LONG, "cache_control": {"type": "ephemeral"}}], "tools": [{"name": "t"}], "messages": [msg([{"type": "text", "text": "hi"}])], "max_tokens": 8192, "stream": True, "thinking": {"type": "adaptive"}}
        self.assertEqual(self.post("/v1/messages", b)[0], 200); g = self.r.gen()[0]
        self.assertEqual((g["max_tokens"], g["stream"], g["tools"], g["thinking"]), (1, False, b["tools"], b["thinking"]))
        self.post("/completion", {"prompt": LONG + "x", "n_predict": 50}); self.assertEqual(self.r.gen()[-1]["n_predict"], 1)
        self.post("/completion", {"prompt": list(range(2000)), "n_predict": 50}); self.assertEqual(self.routes()[-1], "handover")
    def test_follow_up_stays_on_writer(self):
        m = [msg(LONG)]; self.chat(m)
        self.chat(m + [msg("a long reply " * 500, "assistant"), msg("short question")])
        self.assertEqual(self.routes(), ["handover", "writer"])
        self.chat(m + [msg("a long reply " * 500, "assistant"), msg("short question"), msg("ok", "assistant"), msg(LONG + "more")])
        self.assertEqual(self.routes()[-1], "handover")
    def test_side_request_keeps_main_conversation(self):
        m = [msg(LONG)]; self.chat(m); self.chat([msg("make a title")]); self.chat(m + [msg("r", "assistant"), msg("next")])
        self.assertEqual(self.routes(), ["handover", "writer", "writer"])
    def test_streaming_arrives_piece_by_piece(self):
        self.w.chunks, self.w.chunk_delay = 4, 0.4
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=20)
        c.request("POST", "/v1/chat/completions", json.dumps({"messages": [msg("hi")], "stream": True}).encode()); r = c.getresponse()
        t = time.time(); first = r.read1(100); dt = time.time() - t; rest = r.read()
        self.assertEqual(r.getheader("Content-Type"), "text/event-stream"); self.assertIn(b"data: 0", first); self.assertLess(dt, 0.5); self.assertGreater(time.time() - t, 1.0); self.assertIn(b"data: 3", rest)
    def test_reader_down(self):
        self.r.close(); self.r.close = lambda: None
        self.assertEqual(self.chat([msg(LONG)])[0], 200); self.assertEqual(self.routes(), ["writer (hand-over failed)"])
    def test_reader_error_save_error_restore_error(self):
        self.r.status = 400; self.assertEqual(self.chat([msg("a" + LONG)])[0], 200)
        self.r.status, self.r.save_ok = 200, False; self.assertEqual(self.chat([msg("b" + LONG)])[0], 200)
        self.r.save_ok, self.w.restore_ok = True, False; self.assertEqual(self.chat([msg("c" + LONG)])[0], 200)
        self.assertEqual(self.routes(), ["writer (hand-over failed)"] * 3)
        self.assertEqual([k.get("fail") for k in self.log if "route" in k], ["reader status 400", "save status 500", "restore status 400"])
    def test_writer_error_is_passed_on(self):
        self.w.status = 400; s, d = self.chat([msg("hi")]); self.assertEqual(s, 400); self.assertIn(b"fake", d); self.assertEqual(proxy.served, [])
    def test_writer_down(self):
        self.w.close(); self.w.close = lambda: None
        self.assertEqual(self.chat([msg("hi")])[0], 502)
    def hang_up(self, body, after):
        s = socket.create_connection(("127.0.0.1", self.port)); d = json.dumps(body).encode()
        s.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nHost: x\r\nContent-Length: %d\r\n\r\n%s" % (len(d), d)); time.sleep(after); s.close()
    def test_hang_up_while_reading_cancels_reader(self):
        self.r.delay = 8; t = time.time(); self.hang_up({"messages": [msg(LONG)]}, 1.0); time.sleep(2.5)
        self.assertEqual(self.r.hung_up, 1); self.assertEqual(self.w.gen(), []); self.assertLess(time.time() - t, 6)
        self.r.delay = 0; self.assertEqual(self.chat([msg("hi")])[0], 200)
    def test_hang_up_while_writing_cancels_writer(self):
        self.w.chunks, self.w.chunk_delay = 100, 0.1; self.hang_up({"messages": [msg("hi")], "stream": True}, 1.0); time.sleep(2.5)
        self.assertEqual(self.w.hung_up, 1); self.w.chunks = 2; self.assertEqual(self.chat([msg("hi")])[0], 200)
    def test_hang_up_while_queued(self):
        self.w.delay = 3; th = threading.Thread(target=self.chat, args=([msg("one")],)); th.start(); time.sleep(0.3)
        self.hang_up({"messages": [msg("two")]}, 0.5); th.join(); time.sleep(1); self.assertEqual(len(self.w.gen()), 1)
    def test_one_at_a_time(self):
        self.w.delay = 0.5; ths = [threading.Thread(target=self.chat, args=([msg(str(i))],)) for i in range(4)]
        [t.start() for t in ths]; [t.join() for t in ths]; self.assertEqual((self.w.max_active, len(self.w.gen())), (1, 4))
    def test_other_paths(self):
        s, d = self.post("/health", None, raw=b"", method="GET"); self.assertEqual(json.loads(d)["path"], "/health")
        self.assertEqual(self.post("/slots/0?action=erase", {})[0], 403); self.assertEqual(self.w.paths(), ["/health"])
        self.assertEqual(self.post("/v1/chat/completions", None, raw=b"{bad")[0], 400)
    def test_media_and_too_long_stay_on_writer(self):
        self.chat([msg([{"type": "text", "text": LONG}, {"type": "image_url", "image_url": {"url": "data:"}}])])
        self.chat([msg("word " * 20000)]); self.assertEqual(self.routes(), ["writer", "writer"]); self.assertEqual(self.r.seen, [])
    def test_log_has_no_prompt_text(self):
        self.chat([msg("SECRET " + LONG)]); self.assertEqual(self.routes(), ["handover"]); self.assertNotIn("SECRET", json.dumps(self.log))

    # stalls
    def quick(self, write=1.0, read=3.0): proxy.A.stall_write, proxy.A.stall_read, proxy.A.stall_poll, proxy.A.settle = write, read, 0.2, 2.0
    def results(self): return [k.get("result") for k in self.log if "route" in k]
    def test_stalled_stream_gets_an_error_and_frees_the_queue(self):
        for path, body, mark in (("/v1/chat/completions", {}, b'data: {"type": "error"'), ("/v1/messages", {"max_tokens": 9}, b"event: error\ndata: "), ("/v1/responses", {}, b"event: error\ndata: ")):
            self.quick(); self.w.hang_after, self.w.chunks, self.w.decoded, self.w.hung_up = 2, 5, 7, 0; t = time.time()
            s, d = self.post(path, dict({"messages": [msg("hi")], "input": "hi", "stream": True}, **body)); dt = time.time() - t
            self.assertEqual(s, 200); self.assertIn(b"data: 1", d); self.assertIn(mark, d); self.assertIn(b"stopped making progress", d); self.assertTrue(0.9 < dt < 4, dt)
            time.sleep(0.5); self.assertEqual(self.w.hung_up, 1); self.assertEqual(self.results()[-1], "writer stalled"); self.assertNotIn(self.w.port, proxy.stuck)
            self.w.hang_after = None; self.assertEqual(self.chat([msg("hi")])[0], 200)
    def test_cut_works_when_the_server_closes_connections(self):
        self.quick(); self.w.close_conn, self.w.hang_after, self.w.chunks, self.w.decoded = True, 2, 5, 7; t = time.time()
        s, d = self.chat([msg("hi")], stream=True); self.assertIn(b"stopped making progress", d); self.assertLess(time.time() - t, 4); time.sleep(0.5); self.assertEqual(self.w.hung_up, 1)
        self.w.hang_after, self.w.chunks, self.w.chunk_delay, self.w.hung_up = None, 100, 0.1, 0; self.hang_up({"messages": [msg("hi")], "stream": True}, 1.0); time.sleep(2.5); self.assertEqual(self.w.hung_up, 1)
    def test_frozen_before_the_first_progress_check(self):
        self.quick(write=1.0, read=30); self.w.hang_after, self.w.chunks, self.w.slots_delay = 2, 5, 60; t = time.time()
        s, d = self.chat([msg("hi")], stream=True); self.assertIn(b"stopped making progress", d); self.assertLess(time.time() - t, 6); self.w.slots_delay = 0
    def test_stalled_non_streaming_gets_504(self):
        self.quick(); self.w.delay, self.w.decoded = 30, 7; t = time.time(); s, d = self.chat([msg("hi")])
        self.assertEqual(s, 504); self.assertIn("stopped making progress", json.loads(d)["error"]["message"]); self.assertLess(time.time() - t, 5); self.w.delay = 0; self.assertEqual(self.chat([msg("x")])[0], 200)
    def test_slow_but_moving_is_left_alone(self):
        self.quick(write=0.6, read=0.6); self.w.delay, self.w.decoded, self.w.rate = 4, 1, 1; self.assertEqual(self.chat([msg("hi")])[0], 200); self.assertEqual(self.results(), ["ok"])
    def test_reading_gets_the_longer_limit(self):
        self.quick(write=0.5, read=3.0); self.w.delay = 2; self.assertEqual(self.chat([msg("hi")])[0], 200)
        self.w.delay = 30; t = time.time(); self.assertEqual(self.chat([msg("ho")])[0], 504); self.assertTrue(2.5 < time.time() - t < 8)
    def test_no_answer_from_slots_while_reading(self):
        self.quick(write=0.5, read=4.0); self.w.delay, self.w.slots_delay = 3, 2; self.assertEqual(self.chat([msg("hi")])[0], 200)
    def test_server_without_slots_is_never_cut(self):
        self.quick(write=0.5, read=0.5); self.w.delay, self.w.decoded, self.w.slots_status = 3, 5, 501; self.assertEqual(self.chat([msg("hi")])[0], 200)
    def test_stalled_reader_falls_back_to_the_writer(self):
        self.quick(); self.r.delay = 30; t = time.time(); s, d = self.chat([msg(LONG)])
        self.assertEqual((s, json.loads(d)["from"]), (200, "writer")); self.assertEqual([k.get("fail") for k in self.log if "route" in k], ["reader stalled"]); self.assertLess(time.time() - t, 8); self.assertEqual(self.r.hung_up, 1)
    def test_reader_that_stays_stuck_is_skipped_until_it_recovers(self):
        self.quick(); self.r.delay, self.r.stays_busy = 30, True; self.chat([msg("a" + LONG)]); self.assertIn(self.r.port, proxy.stuck); t = time.time()
        self.assertEqual(self.chat([msg("b" + LONG)])[0], 200); self.assertLess(time.time() - t, 2); self.assertEqual(self.log[-1]["why"], "the reader is stuck")
        self.r.delay, self.r.stays_busy = 0, False; self.chat([msg("c" + LONG)]); self.assertEqual(self.routes()[-1], "handover")
    def test_writer_that_stays_stuck_refuses_quickly_until_it_recovers(self):
        self.quick(); self.w.delay, self.w.decoded, self.w.stays_busy = 30, 7, True; self.assertEqual(self.chat([msg("hi")])[0], 504); self.assertTrue(self.log[-1]["still_stuck"])
        t = time.time(); s, d = self.chat([msg("again")]); self.assertEqual(s, 503); self.assertLess(time.time() - t, 2); self.assertIn("stuck", json.loads(d)["error"]["message"])
        self.w.delay, self.w.stays_busy = 0, False; self.assertEqual(self.chat([msg("again")])[0], 200); self.assertEqual(proxy.stuck, {})
    def test_hang_up_during_a_stall_is_a_hang_up(self):
        self.quick(write=5); self.w.hang_after, self.w.chunks, self.w.decoded = 1, 5, 7; self.hang_up({"messages": [msg("hi")], "stream": True}, 1.0); time.sleep(2.5)
        self.assertEqual(self.w.hung_up, 1); self.assertEqual(self.results(), ["client hung up"])

if __name__ == "__main__":
    unittest.main()

# Local pass-through proxy for the session-start test: forwards every request on 127.0.0.1:LISTEN to 127.0.0.1:UPSTREAM, streams the
# response back, and saves each POST body to OUTDIR/req-NNN-<path>.json.
# usage: python3 -I capture_proxy.py LISTEN UPSTREAM OUTDIR
import http.client, http.server, os, sys, threading

LISTEN, UPSTREAM, OUT = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
os.makedirs(OUT, exist_ok=True)
lock = threading.Lock(); count = [0]
HOP = {"connection", "keep-alive", "transfer-encoding", "content-length", "proxy-connection", "upgrade", "te", "trailer"}


class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, *a):
        pass

    def relay(self, method):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else None
        if method == "POST" and body:
            with lock:
                count[0] += 1
                name = "req-%03d-%s.json" % (count[0], self.path.strip("/").replace("/", "_").split("?")[0])
            with open(os.path.join(OUT, name), "wb") as f:
                f.write(body)
        up = http.client.HTTPConnection("127.0.0.1", UPSTREAM, timeout=3600)
        hdr = {k: v for k, v in self.headers.items() if k.lower() not in HOP and k.lower() != "host"}
        up.request(method, self.path, body=body, headers=hdr)
        r = up.getresponse()
        self.send_response(r.status)
        for k, v in r.getheaders():
            if k.lower() not in HOP:
                self.send_header(k, v)
        self.send_header("Connection", "close")
        self.end_headers()
        while True:
            chunk = r.read1(65536) if hasattr(r, "read1") else r.read(65536)
            if not chunk:
                break
            self.wfile.write(chunk)
            self.wfile.flush()
        up.close()

    def do_GET(self):
        self.relay("GET")

    def do_POST(self):
        self.relay("POST")

    def do_HEAD(self):
        self.relay("HEAD")


http.server.ThreadingHTTPServer(("127.0.0.1", LISTEN), H).serve_forever()

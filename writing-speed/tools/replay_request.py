#!/usr/bin/env python3
"""Send captured /v1/messages request bodies (from capture_proxy.py) to the model server again,
one after another, without streaming, and print the server's timings for each.

    python3 replay_request.py captured/002-v1_messages.json [more.json ...]
"""
import json, sys, time, urllib.request

URL = "http://127.0.0.1:8080/v1/messages"
for path in sys.argv[1:]:
    body = json.load(open(path))
    body["stream"] = False
    t0 = time.time()
    req = urllib.request.Request(URL, json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=7200) as r:
        out = json.loads(r.read())
    usage = out.get("usage", {})
    print(f"{time.strftime('%H:%M:%S')} {path}: {time.time() - t0:.1f} s, usage {usage}", flush=True)

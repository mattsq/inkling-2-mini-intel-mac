#!/usr/bin/env python3
"""Writing speed against context depth through llama-server, in one growing conversation.

usage: longctx_bench.py URL OUT.jsonl [--depths 256,4096,...] [--gen 64] [--reps 2] [--src DIR]

The text is llama.cpp's C++ sources, tokenized once. Each stage appends just enough tokens to reach the next
depth, then writes --gen tokens --reps times at temperature 0. Start the server without prompt lookup. The
generated tokens are fed back as token IDs, so the server only ever appends (no rollback, no re-reading).
"""
import argparse
import glob
import json
import os
import sys
import time
import urllib.request


def post(url, body, timeout):
    req = urllib.request.Request(url, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("out")
    ap.add_argument("--depths", default="256,4096,8192,16384,24576,32768,49152,65536")
    ap.add_argument("--gen", type=int, default=64)
    ap.add_argument("--reps", type=int, default=2)
    ap.add_argument("--src", default=os.path.expanduser("~/inkling-2-mini/gpu/src/src"))
    ap.add_argument("--timeout", type=int, default=3000)
    a = ap.parse_args()
    depths = [int(x) for x in a.depths.split(",")]

    text = ""
    for f in sorted(glob.glob(os.path.join(a.src, "*.cpp"))):
        with open(f, encoding="utf-8", errors="replace") as fh:
            text += fh.read()
        if len(text) > 6 * depths[-1]:
            break
    toks = post(a.url + "/tokenize", {"content": text, "add_special": True}, 600)["tokens"]
    print(f"text: {len(text)} characters, {len(toks)} tokens", flush=True)
    if len(toks) < depths[-1]:
        sys.exit("not enough text for the last depth")

    cur, pos = [], 0
    with open(a.out, "w") as out:
        for d in depths:
            add = d - len(cur)
            if add < 0:
                sys.exit(f"depth {d} is below the current length {len(cur)}")
            cur = cur + toks[pos:pos + add]
            pos += add
            for rep in range(a.reps):
                expect = add if rep == 0 else 0
                t0 = time.time()
                r = post(a.url + "/completion", {
                    "prompt": cur, "n_predict": a.gen, "temperature": 0.0, "ignore_eos": True,
                    "cache_prompt": True, "return_tokens": True}, a.timeout)
                wall = time.time() - t0
                tm = r.get("timings", {})
                gen = r.get("tokens") or []
                rec = {"depth": len(cur), "rep": rep, "appended": expect,
                       "prompt_n": tm.get("prompt_n"), "prompt_ms": tm.get("prompt_ms"),
                       "prompt_per_second": tm.get("prompt_per_second"),
                       "predicted_n": tm.get("predicted_n"), "predicted_ms": tm.get("predicted_ms"),
                       "predicted_per_second": tm.get("predicted_per_second"), "wall_s": round(wall, 1),
                       "time": time.strftime("%H:%M:%S")}
                out.write(json.dumps(rec) + "\n")
                out.flush()
                print(json.dumps(rec), flush=True)
                # stop if the server re-read the conversation instead of appending, or returned no tokens
                if (tm.get("prompt_n") or 0) > expect + 64:
                    sys.exit(f"server re-read {tm.get('prompt_n')} tokens (expected about {expect}); stopping")
                if len(gen) != a.gen:
                    sys.exit(f"got {len(gen)} generated token IDs, expected {a.gen}; stopping")
                cur = cur + gen


if __name__ == "__main__":
    main()

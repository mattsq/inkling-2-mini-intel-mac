#!/usr/bin/env python3
"""Draft-heavy writing at depth: the server reads about N tokens of a C++ file, then copies two functions from it.

usage: copy_test.py URL SOURCE_FILE [--tokens 16000]

Each request is the file text followed by "// An exact copy of NAME from above:" and the function's first line, at temperature 0
with cache_prompt on (the second request reuses the first one's cells). Prompt lookup drafts the rest of the function from the
file, so most tokens come from checked 17-token batches. Prints writing speed, draft counts and how closely the copy matches.
"""
import argparse
import difflib
import json
import re
import sys
import time
import urllib.request


def post(url, body, timeout=3600):
    req = urllib.request.Request(url, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("source")
    ap.add_argument("--tokens", type=int, default=16000)
    a = ap.parse_args()
    text = open(a.source, encoding="utf-8", errors="replace").read()
    toks = post(a.url + "/tokenize", {"content": text[: 6 * a.tokens], "add_special": False})["tokens"][: a.tokens]
    body = post(a.url + "/detokenize", {"tokens": toks})["content"]
    # whole top-level functions (closing brace at column 0), 800-3000 characters, in the middle of the text
    funcs = []
    for m in re.finditer(r"^static [^\n;]*?\b(\w+)\([^;{]*?\)\s*\{\n.*?^\}\n", body, re.S | re.M):
        if 800 <= len(m.group(0)) <= 3000 and 0.3 * len(body) <= m.start() <= 0.85 * len(body):
            funcs.append(m)
    if len(funcs) < 2:
        print("FAIL: fewer than 2 suitable functions")
        return 1
    picks = [funcs[len(funcs) // 3], funcs[(2 * len(funcs)) // 3]]
    total_ok = 0
    for m in picks:
        name, fn = m.group(1), m.group(0)
        first, rest = fn.split("\n", 1)
        n_rest = len(post(a.url + "/tokenize", {"content": rest, "add_special": False})["tokens"])
        prompt = body + "\n\n// An exact copy of " + name + " from above:\n" + first + "\n"
        t0 = time.time()
        r = post(a.url + "/completion", {"prompt": prompt, "n_predict": n_rest + 16, "temperature": 0.0, "cache_prompt": True})
        out = r.get("content", "")
        tm = r.get("timings", {})
        got = out[: len(rest)]
        ratio = difflib.SequenceMatcher(None, rest, got, autojunk=False).ratio()
        same = 0
        while same < min(len(rest), len(out)) and rest[same] == out[same]:
            same += 1
        ok = ratio >= 0.95
        total_ok += ok
        print("%s (%d tokens): %s similarity %.4f, exact for %d of %d characters | read %s tokens (%.1f t/s), wrote %s tokens at %.3f t/s, "
              "drafts %s accepted %s, %.0f s" % (name, n_rest, "pass" if ok else "FAIL", ratio, same, len(rest), tm.get("prompt_n"),
              tm.get("prompt_per_second", 0.0), tm.get("predicted_n"), tm.get("predicted_per_second", 0.0), tm.get("draft_n"),
              tm.get("draft_n_accepted"), time.time() - t0), flush=True)
    print("total %d/2" % total_ok)
    return 0 if total_ok == 2 else 1


if __name__ == "__main__":
    sys.exit(main())

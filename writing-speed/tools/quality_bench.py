# usage: [PORT=8080] python3 quality_bench.py LABEL edit_src.py OUT.json   (four quality prompts against a running server)
import json, os, sys, re, time, urllib.request
URL = "http://127.0.0.1:%s/v1/chat/completions" % os.environ.get("PORT", "8080")
label, src_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
SRC = open(src_path).read()
EXPECTED_EDIT = SRC.replace("largest_transactions", "top_transactions")
P = [
 ("train", "A train leaves at 9:40 and travels 210 km at 84 km/h, then stops 15 minutes, then travels 96 km at 64 km/h. When does it arrive? Give the final time on the last line as HH:MM.",
  lambda c: "13:55" in c.strip().splitlines()[-1] if c.strip() else False),
 ("batball", "A bat and a ball cost $1.10 in total. The bat costs $1.00 more than the ball. How much does the ball cost? Answer with just the amount.",
  lambda c: bool(re.search(r"(\$?0?\.05\b|5 cents|five cents)", c))),
 ("primes", "How many prime numbers are there between 1 and 50? Answer with just the number.",
  lambda c: bool(re.search(r"\b15\b", c))),
 ("edit", "Here is a Python file. Rename the function `largest_transactions` to `top_transactions` everywhere it appears, and change nothing else. Reply with the complete updated file in one code block and no other text.\n\n```python\n" + SRC + "```",
  lambda c: (lambda m: (m.group(1) if m else c).rstrip() == EXPECTED_EDIT.rstrip())(re.search(r"```(?:python)?\n(.*?)```", c, re.S))),
]
tot_n = tot_ms = 0; ok = 0
for name, text, check in P:
    body = json.dumps({"model": "inkling-2-mini", "messages": [{"role": "user", "content": text}],
                       "max_tokens": 1200, "seed": 1234, "chat_template_kwargs": {"reasoning_effort": "low"}}).encode()
    with urllib.request.urlopen(urllib.request.Request(URL, data=body, headers={"Content-Type": "application/json"}), timeout=3600) as r:
        resp = json.load(r)
    t = resp.get("timings", {}); msg = resp["choices"][0]["message"]; c = msg.get("content") or ""
    n, ms = t.get("predicted_n", 0), t.get("predicted_ms", 0.0); tot_n += n; tot_ms += ms
    good = check(c); ok += good
    print(f"  {label} {name:8s} {'OK ' if good else 'BAD'} {n:4d} tok @ {1000*n/ms if ms else 0:.2f} t/s, finish {resp['choices'][0].get('finish_reason')}, answer: {c.strip()[-90:]!r}", flush=True)
    with open(f"{out_path}.{label}.{name}.txt", "w") as f:
        f.write((msg.get("reasoning_content") or "") + "\n=====\n" + c)
print(f"== {label}: {ok}/{len(P)} correct, {1000*tot_n/tot_ms:.2f} t/s over {tot_n} tokens", flush=True)

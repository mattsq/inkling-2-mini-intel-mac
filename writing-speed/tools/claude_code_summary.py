# Summary of one Claude Code run on the local model (claude_code_ab.sh): what the agent did, whether its last test run passed, and
# the server's per-request drafting and speed lines.
# usage: python3 -I claude_code_summary.py RUN.jsonl SERVER.log
import json, re, sys

jsonl, log = sys.argv[1:3]
tools, last_test, result = {}, None, None
pending = {}
for line in open(jsonl, errors="replace"):
    try:
        d = json.loads(line)
    except json.JSONDecodeError:
        continue
    if d.get("type") == "assistant":
        for b in d["message"].get("content", []):
            if b.get("type") == "tool_use":
                tools[b["name"]] = tools.get(b["name"], 0) + 1
                if b["name"] == "Bash" and "unittest" in json.dumps(b.get("input", {})):
                    pending[b["id"]] = True
    elif d.get("type") == "user":
        for b in d["message"].get("content", []) if isinstance(d["message"].get("content"), list) else []:
            if b.get("type") == "tool_result" and pending.pop(b.get("tool_use_id"), False):
                c = b.get("content")
                text = c if isinstance(c, str) else " ".join(x.get("text", "") for x in c or [] if isinstance(x, dict))
                m = re.search(r"Ran (\d+) tests?.*?\n\s*(OK|FAILED[^\n]*)", text, re.S)
                last_test = f"{m.group(1)} tests, {m.group(2)}" if m else "unittest output not parsed"
    elif d.get("type") == "result":
        result = d
print(f"  tool calls: {', '.join(f'{k} {v}' for k, v in sorted(tools.items()))}")
print(f"  last unittest run: {last_test}")
if result:
    print(f"  result: {result.get('subtype')}, is_error {result.get('is_error')}, turns {result.get('num_turns')}, "
          f"duration {result.get('duration_ms', 0) / 60000:.1f} min")

t = open(log, errors="replace").read()
rows = {}
for n, ms, tok in re.findall(r"task (\d+) \| prompt eval time =\s*([\d.]+) ms /\s*(\d+) tokens", t):
    rows.setdefault(int(n), {})["p"] = (float(ms), int(tok))
for n, ms, tok in re.findall(r"task (\d+) \|\s+eval time =\s*([\d.]+) ms /\s*(\d+) tokens", t):
    rows.setdefault(int(n), {})["e"] = (float(ms), int(tok))
for n, acc, gen in re.findall(r"task (\d+) \| draft acceptance = [\d.]+ \(\s*(\d+) accepted /\s*(\d+) generated\)", t):
    rows.setdefault(int(n), {})["d"] = (int(acc), int(gen))
P = sum(r["p"][0] for r in rows.values() if "p" in r) / 1000; PT = sum(r["p"][1] for r in rows.values() if "p" in r)
E = sum(r["e"][0] for r in rows.values() if "e" in r) / 1000; ET = sum(r["e"][1] for r in rows.values() if "e" in r)
A = sum(r["d"][0] for r in rows.values() if "d" in r); G = sum(r["d"][1] for r in rows.values() if "d" in r)
corp = sum(int(x) for x in re.findall(r"(\d+) drafts of the last request came from the escaped prompt", t))
print(f"  server: {len(rows)} requests; prompt {PT} tok in {P:.0f} s; writing {ET} tok in {E:.0f} s ({ET / E if E else 0:.2f} t/s); "
      f"drafts {A} accepted of {G} ({100 * A / G if G else 0:.1f}%); drafts from the escaped copy (all but the last request): {corp}")
big = sorted((r for r in rows.values() if "e" in r), key=lambda r: -r["e"][1])[:5]
for r in big:
    d = r.get("d", (0, 0))
    print(f"    request: writing {r['e'][1]} tok at {r['e'][1] / (r['e'][0] / 1000):.2f} t/s, drafts {d[0]}/{d[1]}")

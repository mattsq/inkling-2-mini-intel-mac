# Client for toolcall_draft_test.sh: sends edit tasks in Claude Code's /v1/messages format (Read result in the prompt, the answer as a
# Write or Edit tool call) or as a plain code-block reply, and reads draft acceptance and speeds from the server log.
# usage: python3 toolcall_draft.py SERVER_LOG CASE...   (cases: plain-S write-raw-S write-num-S edit-num-S plain-L write-num-L; TEMP=temperature, default 0)
import json, os, re, sys, time, urllib.request

SMALL = open("writing-speed/tools/edit_src.py").read()
LONG = open("writing-speed/tools/long_edit_src.py").read()
FILES = {"S": ("/work/report.py", SMALL, "largest_transactions", "top_transactions"),
         "L": ("/work/bench_server.py", LONG, "send_prompt", "submit_prompt")}
TOOLS = [
    {"name": "Read", "description": "Reads a file from the local filesystem. The result has numbered lines, in cat -n format.",
     "input_schema": {"type": "object", "properties": {"file_path": {"type": "string", "description": "The absolute path to the file to read"}},
                      "required": ["file_path"]}},
    {"name": "Write", "description": "Writes a file to the local filesystem, overwriting it if it exists.",
     "input_schema": {"type": "object", "properties": {"file_path": {"type": "string", "description": "The absolute path to the file to write"},
                                                       "content": {"type": "string", "description": "The content to write to the file"}},
                      "required": ["file_path", "content"]}},
    {"name": "Edit", "description": "Performs an exact string replacement in a file. old_string must match the file exactly and be unique in it.",
     "input_schema": {"type": "object", "properties": {"file_path": {"type": "string", "description": "The absolute path to the file to modify"},
                                                       "old_string": {"type": "string", "description": "The text to replace"},
                                                       "new_string": {"type": "string", "description": "The text to replace it with"}},
                      "required": ["file_path", "old_string", "new_string"]}},
]


def numbered(text):
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines = lines[:-1]
    return "".join(f"{i:6d}\t{line}\n" for i, line in enumerate(lines, 1))


def request(case):
    kind, size = case.rsplit("-", 1)
    path, src, a, b = FILES[size]
    body = {"model": "inkling-2-mini", "max_tokens": 9000, "temperature": float(os.environ.get("TEMP", "0"))}
    if kind == "plain":
        body["messages"] = [{"role": "user", "content": f"Here is a Python file. Rename the function `{a}` to `{b}` everywhere it appears, and change nothing else. Reply with the complete updated file in one code block and no other text.\n\n```python\n{src}```"}]
        return body
    if kind.startswith("write"):
        task = f"In {path}, rename the function `{a}` to `{b}` everywhere it appears, and change nothing else. Read the file, then use the Write tool once to write the complete updated file."
    else:
        task = (f"In {path}, change `print_report` so that it prints the \"By category\" section first, then \"Monthly totals\", then "
                f"\"Largest transactions\", and change nothing else. Read the file, then use the Edit tool once, with old_string the whole "
                f"current `print_report` function and new_string the whole updated function.")
    result = numbered(src) if "-num" in case else src
    body["tools"] = TOOLS
    body["messages"] = [
        {"role": "user", "content": task},
        {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_01", "name": "Read", "input": {"file_path": path}}]},
        {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_01", "content": result}]},
    ]
    return body


def check(case, resp):
    kind, size = case.rsplit("-", 1)
    path, src, a, b = FILES[size]
    blocks = resp.get("content") or []
    if kind == "plain":
        text = "".join(x.get("text", "") for x in blocks if x.get("type") == "text")
        m = re.search(r"```(?:python)?\n(.*?)```", text, re.S)
        return "correct" if m and m.group(1).rstrip() == src.replace(a, b).rstrip() else "WRONG plain: " + text[:120].replace("\n", "\\n")
    uses = [x for x in blocks if x.get("type") == "tool_use"]
    if not uses:
        return "NO TOOL CALL: " + json.dumps(blocks)[:160]
    u = uses[0]; inp = u.get("input") or {}
    if kind.startswith("write"):
        if u.get("name") != "Write":
            return "WRONG tool " + str(u.get("name"))
        return "correct" if (inp.get("content") or "").rstrip() == src.replace(a, b).rstrip() else "WRONG content: " + (inp.get("content") or "")[:120].replace("\n", "\\n")
    if u.get("name") != "Edit":
        return "WRONG tool " + str(u.get("name"))
    old, new = inp.get("old_string") or "", inp.get("new_string") or ""
    if src.count(old) != 1:
        return "WRONG: old_string matches %d times" % src.count(old)
    out = src.replace(old, new)
    body = out[out.find("def print_report"):]
    i, j, k = body.find('"By category"'), body.find('"Monthly totals"'), body.find('"Largest transactions"')
    return "correct" if 0 <= i < j < k else "WRONG order in new_string"


def log_stats(log, after):
    t = open(log, errors="replace").read()
    tasks = [int(x) for x in re.findall(r"task (\d+) \|\s+total time", t)]
    tasks = [x for x in tasks if x > after]
    if not tasks:
        return after, "no finished task in the log"
    n = max(tasks)
    pe = re.findall(r"task %d \| prompt eval time =\s*([\d.]+) ms /\s*(\d+) tokens .*?([\d.]+) tokens per second" % n, t)
    ev = re.findall(r"task %d \|\s+eval time =\s*([\d.]+) ms /\s*(\d+) tokens .*?([\d.]+) tokens per second" % n, t)
    da = re.findall(r"task %d \| draft acceptance = ([\d.]+) \(\s*(\d+) accepted /\s*(\d+) generated\)" % n, t)
    s = "prompt %s tok at %s t/s, writing %s tok at %s t/s" % (pe[-1][1], pe[-1][2], ev[-1][1], ev[-1][2]) if pe and ev else "no timing lines"
    s += ", drafts %s accepted of %s (%.1f%%)" % (da[-1][1], da[-1][2], 100 * float(da[-1][0])) if da else ", no drafts accepted or none drafted"
    return n, s


log = sys.argv[1]; last = -1
for case in sys.argv[2:]:
    t0 = time.time()
    try:
        req = urllib.request.Request("http://127.0.0.1:8097/v1/messages", data=json.dumps(request(case)).encode(),
                                     headers={"Content-Type": "application/json", "x-api-key": "local", "anthropic-version": "2023-06-01"})
        resp = json.load(urllib.request.urlopen(req, timeout=2200))
    except Exception as e:
        print(f"  {case}: request failed: {e}", flush=True); continue
    time.sleep(2)
    last, stats = log_stats(log, last)
    u = resp.get("usage") or {}
    print(f"  {case}: {check(case, resp)}; {stats}; output_tokens {u.get('output_tokens')}, stop {resp.get('stop_reason')}, wall {time.time() - t0:.0f} s", flush=True)
    with open(log.replace(".log", "") + f"-{case}.json", "w") as f:
        json.dump(resp, f)

# Speed and quality tests

Run from the repository root (`~/inkling-2-mini`). The server tests start their own `llama-server` on port 8097 with the live
settings of `run.sh`, through the machine queue in `hunt6/shared/run-locked.sh`, and stop it afterwards. They use the patched
build in `gpu/build/bin` unless `B=<bin dir>` is set.

| File | What it does |
|---|---|
| `quality_bench.py`, `edit_src.py` | four quality prompts (arithmetic, a trick question, primes, a code edit) against a running server |
| `toolcall_draft_test.sh`, `toolcall_draft.py`, `long_edit_src.py` | how well prompt lookup drafts when an edit comes back as a JSON tool call (Claude Code's Read/Write/Edit format) against a plain reply; `TEMP`, `EFFORT`, `SMALL`, `LONG_PLAIN`, `TAG` options |
| `toolcall_t1.sh` | the same at temperature 1, with and without thinking, lookup on and off |
| `claude_code_ab.sh`, `claude_code_summary.py` | a real Claude Code coding task with the JSON lookup on and off, and a per-request summary of drafting and speed |
| `session_start_test.sh`, `capture_proxy.py` | how much of Claude Code's first request a new session re-reads; the proxy saves each request |
| `replay_request.py` | send saved `/v1/messages` requests to the server again |
| `longctx_bench.sh`, `longctx_bench.py` | writing speed at 256 to 65,536 tokens of context, with llama.cpp's own sources as the text; its own server on port 8093 with `run.sh`'s hybrid settings (`DEPTHS`, `SPARSE`, `KV`, and `BIN` instead of `B`) |
| `copy_test.py URL SOURCE [--tokens N]` | draft-heavy writing at depth against a running server: reads about N tokens of a C++ file, then copies two of its functions at temperature 0; prints similarity, writing speed and drafts |

The Claude Code tests need throwaway workspaces that are not part of this repository: `claude_code_ab.sh` expects a git repository
at `~/agent-code` with a coding task in its README (it stashes and restores that workspace's changes), and `session_start_test.sh`
also uses `~/agent-test`.

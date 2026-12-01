# Your task (Codex, `codex`): round 11, writing at long context

You are working autonomously; nobody will answer questions in person. You can still reach the orchestrator through the board.
**Read `$HOME/inkling-2-mini/hunt6/shared/COMMON10.md` first.** Its machine queue, files, board, git flow and judging rules still
apply, with three changes: you are the only agent (the survey agent is not running); integration and the live build are now
`04e3ff7` (deployed 30 Nov 14:10; it changed only drafting in `common/`, not the CPU backend); and you may also edit
`tests/test-backend-ops.cpp` to add long-context cases.

**Stop by 20:29 local time**, with `REPORT-R11.md` complete. Write it first thing and keep it current. Use the whole time.
At most about 60 minutes on one idea without a judged gain, then move on.

## Your usage budget
- Last round you used your whole 5-hour window in 2h48m. This mission is a little shorter; keep the same habits:
  - **when a judge or a long locked run is going and you have no code to write, wait with `write_stdin` and `yield_time_ms` 300000**
    (or the most the tool allows), never less than 60000. Don't narrate the wait;
  - read logs with `grep` or `tail -n 20`; read only the parts of the brief and the code you need.

## Why this lane
- Every profile and judge so far ran at context depth 0. The owner's real use is Claude Code on this model, where the context is
  12,000-22,000 tokens. In a real session (`writing-speed/logs/claude-code-ab/server-*.log`, `REVIEW-HANDOFF.md` section 49),
  one-token writing at 20,000-22,000 tokens of context ran at about 5.6 t/s (about 175 ms a token), against 8.3 t/s (120 ms) at depth 0.
- The model (GGUF metadata): 48 layer visits; 40 use a 1,024-token sliding window, 8 use full attention (every 6th visit: 5, 11, ...,
  47); 24 query heads, 8 KV heads, head size 128; the KV cache is f16. At 20,000 tokens the 8 full-attention visits read about 650 MB
  of KV per token and the window visits about 170 MB. At 27.4 GB/s that explains about 30 ms of the extra 55 ms. **The other 20-25 ms
  a token (12-15%) is the target:** most likely the one-token attention path does not stream the KV cache at the memory limit at this
  length (threading and splitting over the KV length, the softmax, masks, the relative bias), but that is unmeasured.
- Draft batches (2-17 tokens) at depth verify most of the tokens in a long edit, so the same path for small batches is the second target.

## In order
1. **Measure first (about 30-40 minutes), CPU only like your judges, through the lock.**
   - tg32 at depth 16384 against depth 0 with the control binaries (`integration/bin`). `llama-bench -d N` reads the N tokens once per
     run and restores them for each repetition: about 9-10 minutes per run at N=16384 at 3 threads. Use N=8192 for quicker screens.
   - `GGML_CPU_PROFILE=1 GGML_CPU_PROFILE_ONE_TOKEN=1` at depth 16384: which ops grow with depth (`FLASH_ATTN_EXT`,
     `FLASH_ATTN_EXT_BANDED`, anything else), us per call, and GB/s against the KV bytes each one reads.
   - Then post a `FINDING` with the per-op numbers and a `PLAN` with your ranked ideas, each with an estimate worked from the
     measurement and whether it is bit-exact. Start on the first straight away.
   - A kernel probe of your own on the real shapes (KV length 16k, 24 query heads, 8 KV heads, 128 dims, f16 KV) is a good screen.
2. **Build and judge, best first:** `judge.sh NAME FLASH_ATTN_EXT --tgdepth 16384`. It adds two alternating rounds of tg32 at depth
   16384 (about 40 minutes); writing at depth 0 is still judged and must not get slower. If the change also reaches draft batches,
   add `--batch --depth 8192`.
3. **Then draft batches at depth** (2-17 tokens; pp2/pp4/pp7 at depth 8192 with `--batch --depth 8192`), the same way.

## Terms for every change
- Bit-exact against the current code where you can. The KLD gates use 2,048-token contexts, so they reach the full-attention path only
  up to 2,048 positions: **a change that is not bit-exact at depth needs coord's long-context check before it can merge.** Say in your
  MERGE-REQUEST whether it is bit-exact, and how you showed it (for example identical logits from a probe at depth).
- No lower precision (the KV cache stays f16), no skipped positions, the same softmax maths. Fixed reduction orders (repeatable output),
  `use_ref` fallbacks for the op tests, and `test-backend-ops -o FLASH_ATTN_EXT` must pass. Add long-KV cases to
  `tests/test-backend-ops.cpp` if the existing cases don't reach your code path.
- Anything outside `ggml/src/ggml-cpu/` and `tests/test-backend-ops.cpp` (for example the graph in `src/models/inkling2.cpp` or the KV
  cache layout): post a `PLAN` and wait for coord's `NOTE`.

## How to work with coord
- Post a PLAN on the board before each idea, and DEADEND or CANDIDATE after.
- **When a judge says keep:** commit it on `codex` with the verdict line in the message; post `MERGE-REQUEST <commit>: <what it does>;
  <verdict line>`; carry on with the next idea. coord re-checks it in the live hybrid settings at depth and posts a BASELINE; rebase
  onto it before your next screen or judge.
- coord may post a REVIEW of your commit. Fix real problems first.

## REPORT-R11.md
- Start with your measurements at depth. For each idea: what you tried and why; the exact commands; every probe and judge round's
  numbers; test, KLD, repeat and undo results; commit or patch name; what you'd try next.
- End it with a short list of what was merged, what was rejected, and what is left.

# Your task (Antigravity, `agy`, the writing lane): round 9

You are working autonomously; nobody will answer questions in person. You can still reach the orchestrator through the board.
**Read `$HOME/inkling-2-mini/hunt6/shared/COMMON9.md` first**: the shared machine queue, your files and functions, the board, the
git flow and how changes are judged. Codex (`codex`, the drafts lane) works at the same time on the multi-token paths, in some of
the same files, so stay inside your own functions and use the board.

**Stop by 18:37 local time**, with REPORT.md complete. Use the whole time: when one idea is done or dead, go on to the next.
At most about 60 minutes on one idea without a judged gain, then move on.

## Your folder
- `src/`: git, branch `agy`, reset to `integration` (commit `7383149`, the live build, which includes your round-8 commits). The
  remote is `integration`. Your round-8 branch is kept as `round8-agy`.
- `build/`: a Vulkan build, configured. `screen.sh` and `judge.sh` rebuild it.
- `REPORT-round8.md`: your round-8 report and its "What Is Left". Start a new `REPORT.md`.
- Your probes are still here (`nvfp4-chunk-probe`, `q4k-iq4-1tok-probe`, `f16-f32-gemv-probe`, ...).

## In order
1. **The one-token NVFP4 block: chunk-entry warm-up** (your round-8 probe: +1.3-1.7% on the block, about +0.8-1% of writing).
   - 12-line T0 warm-up at chunk entry, chunk-end clipping, and the chunk size / prefetch distance your probe favoured.
   - Bit-exact; judge with `judge.sh NAME MUL_MAT_ID`.
2. **Fewer passes over the attention input for one token** (your estimate: about 1-1.5%).
   - `wq`, `wk`, `wv` and `attn_gate` read the same input: one Q8_K quantization and one barrier instead of four.
   - First check what round 3's horizontal Q4_K fusion and the SIGMOID x mul x wo fusion already cover, so you build only what is missing.
   - Approved on these terms (no need to wait for a NOTE):
     - new functions with new names, called from `ggml_cpu_try_fuse_ops` only when there is one token, so drafts and prompts run
       exactly the current code;
     - each output row computed by the same kernel in the same order as now (bit-exact), and `use_ref` kept;
     - judge with `judge.sh NAME MUL_MAT --batch` (the batch rounds show the multi-token paths are untouched).
3. **A fused one-token expert block for layers 20-23** (Q4_K gate+up, SITU, IQ4_NL down, weighted sum; your estimate about 0.5-1%),
   modelled on your NVFP4 one.
   - Same terms as item 2, plus: the fixed slot-order sum, and repeatable run to run. Bit-exact with the current output if you can;
     if not, it must pass every KLD gate.
   - It may live in `repack.cpp`/`repack.h` as new functions. The existing drivers there are codex's: call them, don't change them.
   - Judge with `judge.sh NAME MUL_MAT_ID --batch`.
4. **Then whatever your measurements point to**, for example fusing `control()` for one token (CONCAT + RMS_NORM + `loop_down` +
   `loop_control_f16_fused`), on the same terms as item 2. Read the "Already tried" list first.

## How to work with the others
- Post a PLAN on the board before each idea, and DEADEND or CANDIDATE after.
- **When a judge says keep:**
  - commit it on `agy`, with the verdict line in the message;
  - post `MERGE-REQUEST <commit>: <what it does>; <verdict line>`;
  - carry on with the next idea without waiting. coord merges it and posts a BASELINE; rebase onto it before your next screen or judge.
- codex may post REVIEW lines about your commits, and you may review theirs: `git -C ../codex/src log -p integration/integration..`.
  **Fix real problems first**: post what you changed, or why it isn't a problem. Your round-8 review of codex's change found a real bug.
- The multi-token expert paths, the multi-column NVFP4 kernels, the GEMM kernels and the existing repack drivers are codex's. If your
  idea needs to change them, post a QUESTION.

## REPORT.md
- Keep it up to date as you go. For each idea:
  - what you tried and why;
  - the exact commands;
  - every probe and judge round's numbers;
  - test, KLD, repeat and undo results;
  - commit or patch name;
  - what you'd try next.
- End it with a short list of what was merged, what was rejected, and what is left.

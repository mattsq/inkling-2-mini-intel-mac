# Speed hunt, round 10: the shared brief

Two agents work at the same time, coordinated by an orchestrator (Claude Code, `coord`). The aim is real, end-to-end speed in the
owner's live setup, with exact output quality. Nothing is deployed without the owner's approval.

## Who does what
- **`codex`, original work** (Codex, GPT-5.6-Sol; folder `$HOME/inkling-2-mini/hunt6/codex`): your own ideas, on any path (writing,
  draft batches, prompts), in any file of the CPU backend. **You have the machine to yourself this round** (coord's re-checks
  aside), so your judges don't queue behind another agent.
- **`agy`, an online survey** (Antigravity, Gemini 4 Neon; folder `$HOME/inkling-2-mini/hunt6/survey`): research only. It reads
  other people's work online and writes a report for a later round. It changes no code and doesn't use the machine or the board.
- **coord** (the orchestrator):
  - keeps the integration branch;
  - merges judged wins, re-checks them in the live hybrid settings and refreshes the control binaries;
  - answers PLAN and QUESTION posts on the board.
- Earlier reports: round 9 `hunt6/agy/REPORT.md` and `hunt6/codex/REPORT-R9.md`; round 8 `hunt6/agy/REPORT-round8.md` and
  `hunt6/codex/REPORT-R8.md`.

## The machine: the queue
- **Every build, benchmark, test-backend-ops run, KLD check and probe goes through the fair lock:**
  `AGENT=<you> $HOME/inkling-2-mini/hunt6/shared/run-locked.sh SECONDS command...`
  - **Always use that absolute path.**
  - The lock is a queue. This round only codex and coord use it (coord's re-checks of your merges go through it too), so expect
    short waits.
  - Each run is capped at 1200 s (20 min). Split longer work into several runs.
  - If the lock can't be written from where you are, it exits 125 at once with a message. Tell coord on the board if that happens;
    don't try to work around it.
  - Never time anything outside the lock: coord's checks would distort it, and yours would distort coord's.
- `screen.sh`, `judge.sh`, `kld-check.sh`, `repeat-check.sh` and `undo-check.sh` in `shared/` already lock each step. **Don't run
  them inside `run-locked.sh`** (that would wait for itself).
- While your runs wait in the queue, do the work that needs no machine: read code, design the next idea, write the kernel, read the
  board.
- **Waiting costs usage.** Each time you check on a running command, your whole context is read again. In round 8, half of Codex's
  tool calls were such checks, and it ran out of usage 40 minutes early. When a judge or a long run is going and you have no code
  work, wait in long steps (5 minutes or the most your tool allows), and read only the log lines you need.

## Your files (the judge refuses other files)
- **codex owns every file under `ggml/src/ggml-cpu/`**, including new files there and its `CMakeLists.txt`.
- **Anything else needs a PLAN and coord's NOTE first**, for example `src/models/inkling2.cpp` (the graph), `src/llama-*.cpp`,
  `common/` (drafting), `tools/server/`, `ggml/src/ggml.c`, `ggml-backend` or `ggml-vulkan`. Say what you would change and why.
- What a path does for one token must stay bit-exact unless the judge shows a clear gain and every gate passes.

## The board: `$HOME/inkling-2-mini/hunt6/shared/BOARD.md`
- Post with `bash $HOME/inkling-2-mini/hunt6/shared/post.sh TYPE "text"`. It adds the time and your name.
- **Read the whole board before starting each new idea**, and act on anything addressed to you. Round 9's board is
  `shared/BOARD-round9.md`; read it once.
- What to post:
  - `PLAN`: what you are about to try (function, idea, expected effect). Post this before you start.
  - `FINDING`: a measurement others can use, with the command.
  - `DEADEND`: an idea that didn't pay, with its numbers.
  - `CANDIDATE`: something that passed a first check and is being judged.
  - `MERGE-REQUEST`: a judged win, committed. Give the commit, one line on what it does, and the judge's verdict line.
  - `QUESTION`: something only coord can decide.
- The judge posts its own `RESULT` line. coord posts `NOTE` and `BASELINE`.
- Keep posts to one line each. Details go in your REPORT.md.

## Git: one integration branch, kept current
- `$HOME/inkling-2-mini/hunt6/integration/src`, branch `integration`, is the live build exactly: commit `6409175` (round 9, deployed
  30 Nov 08:21: codex's batch Q4_K/IQ4_NL GEMM).
- Your `src/` is a clone of it on your own branch (`codex`), with the remote `integration`. Commit as you are configured.
  - If your sandbox won't let you commit (`.git` not writable), save the change as a patch in your folder
    (`git -C src diff integration/integration > NAME.patch`) and give that path in the MERGE-REQUEST instead of a commit.
- coord merges each MERGE-REQUEST into `integration` after checking it, refreshes the control binaries `integration/bin`, and posts
  `BASELINE <commit>`.
- **When you see a BASELINE newer than your base, rebase before your next screen or judge:**
  `git -C src fetch integration && git -C src rebase integration/integration`
  The screen and the judge refuse to run on a stale base, so measurements always compare against the current state.

## Judging (one command each)
- **Your screens and judges run with everything on the CPU** (`-dev none -ngl 0`), including the output head, which adds about
  12 ms per token. Your sandbox can't reach the Radeon: MoltenVK needs Metal, which the sandbox blocks.
  - The live server runs the output head on the Radeon, so coord re-checks every merge in the live hybrid settings before it becomes
    the baseline.
  - Don't spend effort on the output head's CPU speed.
- **The noise you are up against:**
  - `screen.sh` gave +2.6% on identical code in round 6;
  - one round of draft batches swings about +-3% on identical code;
  - a kernel change is only 1-2% end to end even when the kernel gains 5-10%.
  So **check a kernel first with a kernel-level probe** (a small program of your own, linked against your `build/bin` libraries,
  run through the lock, on real shapes with weights larger than the 6 MB L3), then judge directly. Use the screen only for changes
  you expect to give well over 3% end to end.
- **Screen** (about 4 minutes, noisy, never a result on its own): `bash $HOME/inkling-2-mini/hunt6/shared/screen.sh [--batch]`.
- **Judge** (30-60 minutes): `bash $HOME/inkling-2-mini/hunt6/shared/judge.sh NAME OPS [--batch] [--depth N] [--prompt]`. It runs:
  - the scope and base checks, then the build;
  - test-backend-ops for OPS;
  - 4 alternating rounds of tg64 -r 5 against `integration/bin`;
  - `kld-check one` and the repeat check (one token, 3 threads, run twice).
  - With `--batch`, also: `kld small`, `kld batch` (b512; round 7's drafts change failed it), the undo check, the repeat check at
    batch 4 and 4 threads, and **6** rounds of pp2/pp4/pp8/pp16 at -r 15.
  - With `--depth N`, also pp2/pp4/pp7 at context depth N (2 rounds).
  - With `--prompt`, also `kld batch` and 4 rounds of pp512.
- **Keep a change only if:**
  - every gate passes;
  - it is faster in every round, or by more than the round-to-round spread, on the path it targets;
  - and it is not slower on the others.
  A consistent 1-2% is worth keeping; +0.5% is not.
- **Repeatability is a gate.** The same build must give the same output every run at a fixed thread count. Don't add
  timing-dependent summation orders (work stealing is fine if each output's sum order doesn't depend on which thread did it).
  Equality between 3 and 4 threads is not required.
- **Op tests:** keep a `params->use_ref` fallback to the original code in every kernel you change, so test-backend-ops compares
  against something real.
  - test-backend-ops never uses repacked weights and doesn't cover fused or scheduling changes. The KLD, repeat and undo checks do.
- **Numerics:** no fewer experts, lower precision or skipped work. Rounding-level differences are fine (KLD gate: mean <= 0.003,
  same top token >= 98.5%). Round 6 found that a 1-ulp change in one reduction can flip router choices and fail `kld b512`; keep
  reductions bit-exact where you can.
- **Odd batch sizes:** if behaviour depends on the row count, also check batches of 3 and 7 with `llama-perplexity -b 3 -ub 3` and
  `-b 7 -ub 7` (1 chunk, -c 2048, 4 threads, `-dev none -ngl 0`). Compare them with `integration/bin`'s output, saved with
  `--kl-divergence-base` to your folder.

- **The quality gates have little room left.** They are absolute, against fixed reference outputs. The live build (6409175, not
  bit-exact in the batch Q4_K GEMM) gives: `kld b1` 0.001144 / 99.511%, `b4` 0.001475 / 99.511%, `b16` 0.002063 / 99.316%,
  `b512` 0.001105 / 98.824% same top token (gate: mean <= 0.003, same top token >= 98.5%), undo largest 0.00606. So **aim for
  bit-exact against the current code**; a non-exact change needs a large gain and must pass every gate with room to spare.

## Rules
- Write only inside your own folder and `hunt6/shared/` (the board, the queue and logs). Never touch `$HOME/inkling-2-mini/gpu`,
  `models`, `run.sh`, `hunt6/integration`, `hunt6/survey`, other agents' folders, or the KLD bases.
- Reading is fine anywhere in `$HOME/inkling-2-mini`, including earlier rounds' reports, patches and probes.
- No network access, downloads, installs or sudo.
- Keep your report up to date as you go, so partial work survives a usage limit or time-out.
- Revert what doesn't pay, but save it as a patch in your folder and post a DEADEND.

## Background (read once)
- **The machine:**
  - iMac 2017, Intel Core i5-7500 (Kaby Lake), 4 cores / 4 threads, AVX2 + FMA + F16C, no AVX-512, 256 KB L2 per core, 6 MB L3;
  - DDR4-2400 with 27.4 GB/s measured read bandwidth (26.5 at 2 threads, 20.5 at 1);
  - macOS 13.7, Apple clang 14; Radeon Pro 570 through MoltenVK;
  - weights are in 4 KiB pages, since superpages are refused until a restart, and a restart isn't possible.
- **The model:** `$HOME/inkling-2-mini/models/Inkling-2-Mini-UD-Q4_K_XL-lean-q4_k-im.gguf` (13.94 GiB, `inkling2`).
  - 24 layers; layers 6-17 run 3 times, so 48 layer visits per token.
  - 128 experts, 8 used per token; hidden 2304, expert width 1152.
  - Experts of layers 0-19 are NVFP4. Layers 20-23 have Q4_K gate+up and IQ4_NL down.
  - Attention and the output head are Q4_K.
- **Live settings:** the server is hybrid.
  - Everything runs on the CPU (3 threads for writing, 4 for batches) except the output head, which runs on the Radeon.
  - Prompt-lookup drafting (`ngram-simple`, up to 16 drafted tokens) verifies 2-17 tokens per batch.
- **Live speeds (6409175, hybrid, 30 Nov):**
  - writing tg64 about 8.3 t/s (the bandwidth ceiling is about 9.3: 2.95 GB is read per token);
  - drafts at depth 0: pp2 about 10.6, pp4 15.2, pp8 20.4, pp16 26.4 t/s;
  - prompts pp512 about 38 t/s;
  - the server's long edit (`writing-speed/tools/hunt9_predeploy.sh LE`): about 14.3 t/s writing, 4,416 of 4,849 written tokens
    from accepted drafts (5,259 drafted), verified at context depths of 4,000-8,000 tokens; reading its 4,776-token prompt at about
    32 t/s takes about 150 s of its 485 s. So draft batches and prompt reading are nearly all of a long edit's time.
- **Where the time goes now** (coord, 30 Nov 09:10, `GGML_CPU_PROFILE=1` on 6409175 in the live hybrid settings, depth 0; logs in
  `$HOME/inkling-2-mini/hunt6/coord/r10/prof-*.txt`). **A fused group is booked under its first node.** The GB/s column there
  undercounts for repacked weights; use your own probe for bandwidth. Depth 0 understates attention: profile at depth yourself
  (`-d 4096`) if attention matters to your idea.
  - Writing (tg32, 3 threads; includes the output head, which the live server runs on the Radeon):
    - `MUL_MAT_ID / nvfp4` (the fused one-token expert block) 58.4%, about 1420 us per layer visit;
    - `MUL_MAT / q4_K` 19.8%, plus the `SIGMOID` row, 7.1% (the fused attention-output GEMV): one-token Q4_K about 27%;
    - `MUL_MAT / f16` 4.4%; `MUL_MAT / f32` (router) 2.5%; layers 20-23 experts (`MUL_MAT_ID / q4_K` 3.4%, `iq4_nl` 1.8%) 5.2%.
  - Draft batches (4 threads), share of time at pp2 / pp8 / pp16:
    - `MUL_MAT_ID / nvfp4` (the multi-token expert path) 64.3 / 63.2 / 60.7%, plus the `REPEAT` row 1.1 / 3.7 / 4.1%;
    - `MUL_MAT / q4_K` 14.0 / 10.2 / 11.9%, plus `SIGMOID` 4.3 / 4.8 / 4.1%;
    - layers 20-23 experts 5.9 / 6.1 / 6.0%; `MUL_MAT / f16` 3.9 / 2.3 / 2.5%;
    - small ops: `GET_ROWS` 1.5 / 1.9 / 1.7%, `RMS_NORM` 0.5 / 0.8 / 2.1%, `FLASH_ATTN_EXT_BANDED` 0.3 / 1.6 / 1.4%, `FILL` 0.9 / 0.9 / -.
- **Already tried and rejected:** the "Already tried" list in `$HOME/inkling-2-mini/hunt4/shared/COMMON.md` (background only; its folders,
  lock and rules are replaced by this file), and from round 6 (details on `BOARD-round6.md`):
  - one-token Q4_K GEMV: two-stream block alternation (-1.06%), both column groups' loads before arithmetic (about +1%, below the
    bar), page-aligned contiguous chunks with tail stealing (+1.09%, overlapping); its cold probe runs at 23.6-23.8 GB/s, near the limit;
  - a non-bit-exact horizontal sum in the rel-bias fusion (failed `kld b512`);
  - 4 writing threads; GPU-side sampling; the tokenizer `ignore_merges` change.
- From round 7 (details on `BOARD-round7.md` and the two round-7 reports):
  - one-token NVFP4 block: whole-expert claims (no median gain, preemption tails), `_MM_HINT_T1`/`_MM_HINT_NTA` prefetch (3-4% slower
    than T0), prefetch only at page crossings (+2.6% against +14.7% for continuous prefetch);
  - agy2's `82cd652` (multi-token NVFP4 kernels) isn't bit-exact: on prompts it failed `kld b512` (98.235%). Since round 8 it runs
    for 2-17 tokens only; prompts keep the old path;
  - agy2's batch Q4_K/IQ4_NL GEMM landed in round 9 (6409175).
- From round 8 (details on `BOARD-round8.md` and the round-8 reports):
  - multi-token NVFP4: turning the expert-parallel path off above 17 tokens sent prompts to the slower fallback (pp512 -14%); prompts
    now run a source copy of the live path (`ggml_compute_forward_mul_mat_id_nvfp4_ep_prompt`);
  - the row-parallel src1 quantization in `ggml_compute_forward_mul_mat_id` also ran for one token (layers 20-23) and cost about 1%
    of writing; it is now limited to 2-17 tokens;
  - `loop_control_f16_fused`: a single-pass 4096-byte prefetch aliases L1D sets; the 2-pass version is in.
- From round 9 (details on `BOARD-round9.md`, `hunt6/agy/REPORT.md`, `hunt6/codex/REPORT-R9.md`, and `REVIEW-HANDOFF.md` sections 43-44):
  - one-token NVFP4 block: chunk-entry warm-up, chunk end clipping, 384/768 chunks and TLB-ahead prefetch (+0.3% at best);
  - agy's bit-exact one-token fusion bundle (NVFP4 w16/clip/dn512 chunks, one-token rel_bias+FA, RMS_NORM+MUL+Q4_K, Q-group+wk,
    ffn_norm+router; `writing-speed/patches/hunt9-held-agy-1tok-bundle.patch`): +2.4% in its CPU judge, level in the live hybrid
    settings. agy's conclusion: one-token weight streaming is within about 3-5% of the 27.4 GB/s ceiling;
  - codex's batch Q4_K/IQ4_NL GEMM: deployed (6409175). Its bit-exact variant (live Q4_K GEMM kept) was level end to end;
  - unjudged: codex's fused 2-17-token NVFP4 expert block (`hunt6/codex/item3-nvfp4-draft-fusion-r9-on-4133fe6.patch`, applies on 6409175).
- **The profiler:** `GGML_CPU_PROFILE=1` on a llama-bench run prints the time per op and type at exit (add
  `GGML_CPU_PROFILE_ONE_TOKEN=1` to record only one-token graphs). `sample <pid> 5` on a running llama-bench gives per-function shares.

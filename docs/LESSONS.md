# What didn't work, and other lessons

A record of ideas that were measured and dropped, so nobody has to try them again on similar hardware. Numbers are from the
machine described in `docs/RESULTS.md`.

## Writing one token at a time

- **4 writing threads** are about 15% slower than 3 on this 4-core CPU (`run.sh` defaults to cores - 1).
- **One-token NVFP4 expert block** (59% of a token): whole-expert work claims (no gain, preemption tails); `_MM_HINT_T1` and
  `_MM_HINT_NTA` prefetch (3-4% slower than T0); prefetching only at page crossings (+2.6% against +14.7% for continuous prefetch);
  chunk-entry warm-up, end clipping, 384/768 chunks and prefetching ahead of the TLB (+0.3% at best).
- **One-token Q4_K GEMV**: two-stream block alternation (-1.1%), loading both column groups before the arithmetic (+1%, below the
  bar), page-aligned chunks with tail stealing (+1.1%). A cold probe already runs at 23.6-23.8 GB/s against 27.4.
- **A bundle of exact one-token fusions** (RMS norm + matmul, Q/K groups, router, relative bias + attention) was +2.4% with
  everything on the CPU but level in the live hybrid mode.
- Conclusion: one-token weight streaming is within a few percent of the memory limit. What is left is outside weight streaming.

## Long contexts

- At 16,384 tokens of context, writing loses 31 ms a token (CPU only): attention takes 36 ms a token and reads about 705 MB of
  KV cache at 19.4 GB/s. About 10 ms a token is left to win.
- Three exact attention changes failed: keeping output slices in registers (15-19% slower), pairing K/V heads (-1.7% for full
  attention at 3 threads), and pairing plus prefetching V into L2 (a 2-thread probe said +5.1%; at 3 threads it was -0.3%, and the
  whole model was 5.5% slower at 16K). What worked in the end was approximate: patch 34's sparse attention (`docs/RESULTS.md`, Long
  contexts).
- **A q8_0 KV cache** halves the bytes attention reads, but wrote only 4.5-7% faster at 16K and failed the 512-token batch gate
  (98.235% same top token against 98.5%). Quantizing only K or only V passes the gates. Not used.
- **Building sparse attention:**
  - A fixed cap on the coarse selection stage silently limited every budget to 2,048 positions: budgets of 4,096 and 6,144 gave
    identical results. Identical numbers across settings point to a bug.
  - A 5-code retrieval test kept failing on one code whose answer was a 0.42-logit near-tie even with exact attention; it flipped
    even when blocks were chosen with the real keys. Test with many codes (we use 20) and report each answer's margin.
  - Checking cached block summaries by position alone is unsafe when the server reuses prompt states: a second document written
    over the same positions kept stale summaries and lost 2 of 5 codes. Each block now keeps a fingerprint of its keys.
- **Exact prompt attention still had room.** At 4 threads the old prompt kernel reached about 208 GFLOPS, under half the CPU's
  FMA peak; a tiled AVX2 kernel (patch 35) made the attention step about 40% faster and reading at 16K 7-8% faster, with
  bit-identical output.
- **A fast path's size limit hid a cliff:** the exact small-batch path stopped at 8 queries, so 9-17-token draft batches took the
  generic path. Extending it to 17 (patch 35) took 2-12% off each drafted token at 16K.

## Batches (draft verification and prompts)

- **Not bit-exact means risky.** A 1-ulp change in one reduction can flip the router's expert choice. A faster multi-token NVFP4
  kernel failed the 512-token KLD gate (98.235% same top token against 98.5%) and is used only for 2-17-token batches.
- **Gating by batch size** can push other sizes onto a slower path: turning the expert-parallel path off above 17 tokens cost
  prompts 14%.
- Prompt x8 column groups: +23-30% in an isolated probe, -3.3% in the real model (the L2 tiling already made the second pass cheap).
- A fused 2-17-token NVFP4 expert block (three versions): every gate passed, no consistent win.
- Shared gate/up activation prep (<0.1%), RMS norm, small fills and the recurrent convolution: already fast, under 1%.
- **Quality gates at round batch sizes can miss a tail bug.** A prompt kernel passed every gate (batches of 1, 4, 16 and 512
  tokens) but summed the last 1-3 tokens of other batch sizes in a different order. Replaying a real session at temperature 0
  found it (5 of 15 replies diverged); comparing logits at batches of 41, 85, 89 and 90 tokens located it. Test an uneven
  batch size too.
- **Smarter prompt-lookup drafting at depth** (round 14): a policy that asks for longer matches above 8K tokens of context was
  +6.7% in a simulator but +1% on a replay of real requests, inside the 2.2% noise; the simulator's rebuilt chat text made
  lookup hits look more common than they are.
- **A limit that splits work between agents is not a measurement.** For three rounds the prompt kernels ran only above 17
  tokens, because that line divided the work between two agents. Timed on 2-17 queries, the tiled attention kernel was 1.2-1.9
  times faster than the path drafts used, and the matmul kernels with lower row limits made draft checks 10-12% faster (patch
  37).
- **Averaged gates can hide large single-position changes.** The tiled attention kernel for draft batches passed every KLD gate
  (mean 0.0021 at 16-token batches), but at 7-token batches its largest KLD against the old build was 0.073, and 5 of 15
  replayed replies diverged. Report the maximum as well as the mean.

## Measuring

- **Noise is large.** Identical code gave +2.6% in a 4-minute screen; one round of draft batches swings about 3%; 100 identical
  16-token batch runs had an 11% standard deviation. Alternate old and new builds, and judge over several rounds.
- **Isolated kernel wins often vanish end to end** (three examples above). Probe on real shapes with weights larger than the L3,
  at the production thread count, then judge the whole model.
- Every profile at context depth 0 hid the long-context cost that real Claude Code sessions (12-22K tokens) pay.
- **Small batches at depth are too noisy for `llama-bench`**: single runs of 2-8-token batches at 16K spread about 30%. Timing
  teacher-forced batches from a saved 16K prompt state was stable to a few percent.
- **Background system processes.** One evening two macOS daemons kept about 1.2 of the 4 cores busy and every build, the old
  one included, measured about 25% slow. Check `top` before trusting a slow result.
- **One temperature-0 copy proves little.** With exact draft checks one of two function copies diverged after 476 characters
  (a near-tie), while the sparse run copied both exactly; repeat or vary such tests before blaming a change.
- **The machine drifts.** In one morning of back-to-back tests the Radeon's prompt speed fell from 56 to 25-32 tokens/s with
  identical code (no thermal limit recorded). Compare against the old build in the same session, not against old logs.
- **Replay totals mislead when replies differ.** In one replay a build's writing total was 10% up because a single diverging
  reply was a long edit that copied existing code, which prompt lookup drafts well. On the requests whose replies kept the same
  length the gain was 5%. Compare like with like.

## Elsewhere

- **The Radeon** (Polaris, 4 GB, MoltenVK): offloading layers stalls; only the output head runs there in the default mode.
  GPU-side sampling gave nothing. `MODE=handover` reads long prompts on the GPU with a second copy of the model.
- **2 MiB superpages** help, but macOS refuses them after uptime fragments memory, and this machine can't be restarted often.
- The `inkling2` tokenizer `ignore_merges` fix changed none of 162,254 tokens on our texts; pausing the thread pool between graph
  splits gave nothing at 3 threads.
- **Prompt lookup inside JSON tool calls** collapses (36% against 84% of drafts accepted) because the model escapes code inside
  tool-call arguments. Patch 32 fixes it.
- **Session start**: most of Claude Code's 6,400-token first request is already reused on a running server (context checkpoints
  plus the RAM prompt cache). The part after the user's message includes a per-session id and can never be cached.

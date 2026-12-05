# Results

All numbers are from one machine: a 2017 iMac with an Intel Core i5-7500 (4 cores, AVX2 + FMA + F16C, no AVX-512), 256 KB L2 per
core, 6 MB L3, DDR4-2400 measured at 27.4 GB/s, and a Radeon Pro 570 (4 GB) reached through Vulkan on MoltenVK; macOS 13.7.
Expect different numbers elsewhere.

## The model and why it is hard on this machine

- Inkling 2 Mini (llama.cpp architecture `inkling2`): 24 layers, of which layers 6-17 run three times, so 48 layer visits per token.
- 128 experts with 8 used per token. Experts in layers 0-19 are NVFP4; attention is Q4_K.
- 40 of the 48 visits use a 1,024-token sliding window; 8 use full attention.
- About 2.95 GB of weights are read for every token written. At 27.4 GB/s that caps one-token writing at about 9.3 tokens/s.

## Writing speed (one token at a time)

`llama-bench` tg64, hybrid mode (everything on the CPU except the output head on the Radeon), 3 threads:

| Date (Nov 2026) | Tokens/s | What changed |
|---|---|---|
| 21 | ~3.9 | as installed (Unsloth's CPU runtime, 4 threads) |
| 22 | 4.7 | early patches (1-23 in `docs/PATCHES.md` all predate 26 Nov) |
| 24 | 6.87 | |
| 26 | 7.27 | first agent rounds (patches 24-26) |
| 27-28 | 7.34-7.53 | rounds 3-6 (patches 26-28) |
| 29 | 7.99, then 8.1-8.25 | rounds 7 and 8 (patches 29-30, one-token streaming kernels) |
| 30 | ~8.3 | round 9 (patch 31, batch kernels; writing level) |
| Dec 2 | ~8.3 | round 12 (patch 34, sparse attention: faster only above 8,192 tokens of context) |
| Dec 2 | ~8.3 | round 13 (patch 35: prompt attention and draft batches at depth; one-token writing unchanged) |
| Dec 3-4 | 9.3-9.6 | round 14 (patch 36: prompt matmuls). One-token writing unchanged: the old build measured the same in each paired run (9.61 against 9.59-9.66 on 4 Dec); the rise since 2 Dec is not from the patches |
| Dec 5 | 9.0-9.5 | round 16 (patch 37: draft batches). One-token writing unchanged: 4 alternating rounds gave old 8.65-9.42, new 9.05-9.46 |

The estimated ceiling is about 9.3 (2.95 GB per token at 27.4 GB/s); the 3-4 Dec runs reached it on old and new builds alike, so
the estimate is a little low. At the live 3 threads, one-token weight streaming runs within a few percent of the memory limit.

## Other paths (30 Nov, live build)

| Path | Speed |
|---|---|
| Draft verification batches (prompt lookup), depth 0 | pp2 ~10.6, pp4 ~15.2, pp8 ~20.4, pp16 ~26.4 tokens/s |
| Prompt reading, 512 tokens, 4 threads | ~38 tokens/s |
| Prompt reading inside Claude Code requests | ~32 tokens/s (was 11.5 on 23 Nov) |
| Long code edit through the server, plain reply (4,800 tokens, ~84% of drafts accepted) | ~14.3-14.6 tokens/s |
| Writing at 16,384 tokens of context (CPU only, exact attention) | 6.43 tokens/s, against 8.05 at depth 0 (see Long contexts) |

## Long contexts

Writing slows as the context grows, because the 8 full-attention visits read the whole KV cache for every token (about 33 MB per
1,000 tokens of context). Live hybrid settings with exact attention (1 Dec): 7.68 tokens/s at 256 tokens, 6.37 at 16K, 5.31 at
32K, 4.13 at 64K. The exact attention kernels were already close to the memory limit (`docs/LESSONS.md`).

Patch 34 (sparse attention; `SPARSE=1` in `run.sh`, the default) lets each one-token step in those 8 visits read the first block,
the last 1,024 positions and the best-matching older 4-position blocks: at least 4,096 positions or 20% of the context. It acts
only above 8,192 tokens.

Live server, hybrid settings (`writing-speed/tools/longctx_bench.sh`, 64 tokens written twice at each depth, 1-2 Dec):

| Context | Exact (`SPARSE=0`) | Sparse (default) |
|---|---|---|
| 16,384 | 6.2-6.4 tokens/s | 7.2-7.4 tokens/s (+17%) |
| 32,768 | 4.6-5.3 tokens/s | 6.6-6.9 tokens/s (+30%) |

Accuracy, one token at a time over 256 positions after the given depth, against exact attention (CPU only):

| Context | ms per token, exact -> sparse | Mean KLD (p99) | Same top token | 20 hidden codes |
|---|---|---|---|---|
| 16,384 | 162 -> 140 | 0.0020 (0.039) | 99.6% | 20/20, same margins (mean 6.8 logits) |
| 32,768 | 193-202 -> 150-151 | 0.0025 (0.023) | 98.0% | 20/20, same margins (mean 6.3 logits) |

For scale: the exact model with 4 threads instead of 3 gives a KLD of 0.00095, and a q8_0 KV cache gives 0.0019 at 16K. The
98.0% at 32K is below the 98.5% bar of the depth-0 kernel gates (see Quality); the hidden-code test found every code, with the
same confidence as exact attention.

- **Reused prompt states.** The server reuses cached prompt states. A test that reuses one for a second document, with different
  codes at the same positions, answered 10/10; it answered 3/5 when the cached block summaries were checked by position alone,
  which is why each block keeps a fingerprint of its keys.
- **Not sped up by patch 34:** prompt reading and draft-verification batches (prompt lookup); patch 35 (below) speeds up both.
  CPU only (`MODE=gpu` is unaffected), F16 KV cache only. 64K was not measured with it.
- The KLD and hidden-code figures come from a llama.cpp tool written for this project (saved prompt states, then one teacher-forced
  token at a time); it is not part of the patch set.

### Patch 35: prompts and drafted tokens at depth

In the last measured Claude Code session (30 Nov, context 12-22K tokens) about a third of server time was spent reading prompts
and about a third of written tokens came from accepted drafts, checked in batches of up to 17 tokens that read the whole context.

- **Prompt reading** (exact; bit-identical output): `llama-bench` pp512, hybrid, 4 threads, two alternating rounds: 36.3 -> 36.8-36.9
  tokens/s at depth 0 (+1.5%), 25.4-25.9 -> 27.4-27.8 at 16,384 tokens of context (+7-8%). The attention step alone is about 40%
  faster at 16K.
- **Draft batches at 16K**, ms per token from a saved 16K prompt state (CPU, 3 threads, two rounds), before / exact 9-17 path /
  sparse batches (the default):

  | Batch | Before | Exact (`SPARSE_BATCH=0`) | Sparse (default) | KLD, sparse (same top token) |
  |---|---|---|---|---|
  | 8 tokens | 91.8-98.5 | 89.8-95.5 | 84.2-87.4 | 0.0019 |
  | 16 tokens | 75.0-82.1 | 71.5-76.5 | 67.2-67.6 | 0.0021 (99.6%) |
  | 17 tokens (the server's usual) | 77.0-81.5 | 72.1-75.6 | 64.9-65.5 | 0.0023 (99.2%) |

  Exact KLD at 17 tokens was 0.0009 (100%). Smaller batches only reuse a choice made in the last few steps; otherwise they stay exact.
- **Through the server** (prompt lookup on, 16K tokens of context): copying a 992-token function from a 16K-token C++ file
  (`writing-speed/tools/copy_test.py`) ran 10.5% faster with sparse batches on than off, with the same drafts (927 of about 1,200
  accepted); both copies were exact with sparse batches on. A moved-codes test with prompt lookup answered 10/10. These server
  runs happened while background macOS processes slowed every build by about 25%, so only the comparison counts.

### Patch 36: prompt matmuls

In a CPU profile, reading a 512-token prompt at 4K of context spent about half its time in the NVFP4 expert matmuls; a kernel
probe measured them at 190-203 G multiply-adds per second. Patch 36 (round 14) adds exact AVX2 kernels for batches of more than
17 tokens: the NVFP4 experts (310-329 G multiply-adds per second), the Q4_K and IQ4_NL matmuls, Q8_K quantization and some
fused gating steps. Output is the same as the build before it.

- **`llama-bench` pp512**, hybrid, 4 threads, superpages off, alternating old and new builds:

  | Context | Before | NVFP4 kernel only | Patch 36 |
  |---|---|---|---|
  | 0 | 38.9-41.6 | 51.4-51.9 | 54.2-56.9 |
  | 16,384 | 31.3-31.4 | 37.5 | 39.1-39.5 |

  In the deploy check (4 Dec) the old build read 41.6 tokens/s and the new one 56.3-56.9 (+36%).
- **A real Claude Code session replayed**: the 15 requests of a recorded session (30 Nov, 9-22K tokens of context; not published),
  sent at temperature 0 to a server with the live settings. Prompt reading 31.7-32.7 -> 40.7 tokens/s (+25-28%), writing level
  (8.6-8.8), and all 15 replies identical to the old build's.
- **Exactness**: logits equal the old build's at prompt batches of 24, 41, 85, 88, 89, 90 and 512 tokens. A first version
  passed every quality gate (batches of 1, 4, 16 and 512 tokens) but summed the last 1-3 tokens of other batch sizes in a
  different order (mean KLD 0.0001-0.0002 against the old build). Real prompts end in such batches: in the replay 5 of 15
  replies diverged part-way. The fix is part of the patch.

### Patch 37: draft batches

Prompt lookup drafts up to 16 tokens, and the server checks them in batches of 2-17 tokens. Patch 36's kernels and patch 35's
tiled attention kernel only ran for batches of more than 17 tokens; that limit split the work between two agents and had never
been measured. Patch 37 (rounds 15 and 16) brings the same kinds of kernels to draft batches: exact NVFP4 expert, Q4_K and
IQ4_NL kernels and fused steps (Antigravity), a faster exact 4-query attention path, and the tiled attention kernel for 2-17
queries (Codex).

- **Attention probe** (one full-attention visit, 4 threads, ms): the tiled kernel against the small-batch path it replaces.

  | Drafted tokens | 2 | 4 | 8 | 13 | 17 |
  |---|---|---|---|---|---|
  | 8,192 positions | 2.73 -> 2.23 | 3.89 -> 2.88 | 6.58 -> 3.97 | 9.94 -> 5.53 | 12.34 -> 6.68 |
  | 16,384 positions | 5.24 -> 4.26 | 7.58 -> 5.40 | 12.84 -> 7.68 | 19.53 -> 10.58 | 24.10 -> 12.90 |

  Above 8,192 tokens of context, batches of 8-17 normally use patch 35's sparse attention, so the tiled kernel only helps the
  rest there. Teacher-forced batches from a saved 16K state: against the exact path, 4-17-token batches 7-17% faster;
  against the live setting (sparse batches on), 4-token batches 7.8% faster, 8 level, 13 and 17 4-5% faster.
- **`llama-bench` draft batches**, depth 0, hybrid, 4 threads, deploy check (new / old / new): pp4 17.86 / 16.17 / 18.38,
  pp8 26.20 / 23.38 / 25.65, pp16 34.50 / 31.20 / 34.19 tokens/s (+10-12%). Prompt reading (pp512) and one-token writing level.
- **The recorded Claude Code session replayed** (15 requests, 9-22K tokens of context, temperature 0, live settings):

  | Build | Writing, all requests | Writing, the 11 requests with equal-length replies | Replies as the old build's |
  |---|---|---|---|
  | Before patch 37 | 8.59 | 8.97 | 15/15 |
  | Exact parts only | 8.81 | 9.22 (+2.8%) | 15/15 |
  | Patch 37 | 8.86 | 9.32 (+3.9%) | 10/15 |
  | Patch 37, sparse batches off | 9.44 | 9.41 (+4.8%) | 9/15 |
  | Patch 37, live after deploy (a later run of the same code) | 9.06 | 9.55 | 10/15 |

  Prompt reading was level (40.8-41.6 tokens/s). Where replies differ the totals mislead: with sparse batches off one request
  took a different path, a long edit that copied existing code at 12 tokens/s, and lifted that build's total to +10%. The
  diverging replies were sensible alternatives (other tool calls, or a summary worded differently). The live build's replies
  matched the tested build's 15/15; the same code measured 9.32 and 9.55 in two runs, so a few percent between runs is
  noise. Sparse batches stay on: off was about 1% faster on equal-length requests and changed more
  replies.
- **Exactness**: everything except the tiled attention routing gives the same logits as the build before it at batches of 7
  and 13 tokens. The tiled attention
  kernel sums in a different order, which can change which experts the router picks: against the old build at 7-token batches
  the mean KLD was 0.0011 and the largest 0.073. It passes the gates (16-token batches: mean KLD 0.0021, same top token 99.3%).
  `GGML_FA_TILED_DRAFT=0` restores the old routing.

## Claude Code on the local model

Measured with Claude Code driving the server through `agent-test/claude-local.sh` (sandboxed, Read/Edit/Write/Bash only).

- **JSON tool calls and prompt lookup.** The model writes tool calls as JSON, so code in a Write or Edit is escaped, while the file it
  copies from sits unescaped in the prompt. Prompt lookup then rarely matches. Patch 32 adds an escaped copy of the prompt to the
  lookup (`writing-speed/tools/toolcall_draft_test.sh`):

  | Case | Before | After |
  |---|---|---|
  | Long file rewritten with Write | 35.7% drafts accepted, 6.66 t/s, 1,037 s | 97.5%, 15.65 t/s, 566 s |
  | Small file, Write | 31-32%, 7.1-7.3 t/s | 83%, 12.2 t/s |
  | Small Edit | 58%, 9.5 t/s | 81%, 12.7 t/s |
  | Plain code-block reply | 80%, 12.6 t/s | unchanged |

  At temperature 1 with thinking on (the live default), the long Write ran at 15.55 t/s with the change and 6.63 t/s without it.
  Every answer was identical to the old build's.
- **A real coding task** (fix two bugs and finish a command so that 13 tests pass): 45 minutes on 23 Nov, 26.5-28.5 minutes on 30 Nov.
  About half of the model's output in that task is thinking, which prompt lookup cannot draft.
- **Session start.** Claude Code's first request is about 6,400 tokens. On a running server a new session in a known folder already
  reuses the shared part; patch 33 keeps it across restarts: 6,367 tokens (213 s) -> 2,395 tokens (76 s) for the first session
  after a restart. The rest (the user message and a system message with the session id after it) can never be reused.

## Quality

Every change was checked against the original model's outputs:

- KL divergence of the next-token distribution on fixed text, one token at a time and in batches of 4, 16 and 512 tokens.
  Gate: mean KLD <= 0.003 and the same top token >= 98.5%. Live build: 0.001144 / 99.511% (1 token), 0.001125 / 99.609% (4),
  0.002063 / 99.316% (16), 0.001105 / 98.824% (512).
- Against the stock runtime, with `gpu-setup.sh`'s own test (the original model, llama.cpp's README, 1,024 tokens in batches of
  512, CPU only): mean KLD 0.0042 +- 0.0028, same top token 99.0% (fresh clone and live build alike, 1 Dec).
- An undo check (draft rollback): 18/18 same top token, largest KLD 0.00606.
- Repeatability: the same build gives the same output on every run at a fixed thread count.
- Exact kernel changes are also compared with the build before them at batch sizes that are not a multiple of 4
  (`hunt6/shared/exact-check.sh`, since patch 36).
- End-to-end checks after every deploy: four quality prompts, two pictures, a 16,000-token document question and its follow-up.
- Sparse attention (patch 34, and patch 35 for drafted tokens) is the one deliberate approximation: see Long contexts.
  Patch 37's tiled attention for draft batches is exact arithmetic in a different order, so it rounds differently (see above).

The lean model (`lean/lean-model.sh`, 15 GB against 17.6 GB) changes the attention and output-head precision. Against the original
file it gave mean KLD 0.0122 and the same top token 98.4% of the time on 510 positions, and wrote 29% faster at the time.

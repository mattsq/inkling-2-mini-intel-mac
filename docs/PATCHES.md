# The patches

The build is Unsloth's llama.cpp source tag `b12588-mix-c0c3de8` plus the 37 patches in `gpu/kit/patches/`, applied in the order
listed in `gpu/gpu-setup.sh` (section 2). Counts are patch-file line counts, excluding the `---`/`+++` headers. "Coverage" says which
checks reach the code: `test-backend-ops` cases, or only end-to-end checks (KL divergence against the original model, repeatability,
and the server tests in `writing-speed/tools/`). Patches 1-26 were inventoried by an agent and recounted by hand on 27 Nov; 27-37 are
the later rounds (see `docs/RESULTS.md` for what each gained).

## 1. `ggml-vulkan-pregen.patch`

Files: `ggml/src/ggml-vulkan/CMakeLists.txt` (+146/-127). It changes Vulkan shader generation to consume pre-generated shader assets and adjusts feature/toolchain discovery. It touches CMake shader globbing, feature capability defines, and the `GGML_VULKAN_PREGEN_SHADERS` option. Adds CMake option `GGML_VULKAN_PREGEN_SHADERS` (unset by default; setup passes `gpu/kit/shaders`); no runtime environment variable. Check: not covered by `test-backend-ops` (build/configuration only).

## 2. `test-llama-archs-inkling2-host.patch`

Files: `tests/test-llama-archs.cpp` (+11/-2). It adds the Inkling 2 architecture to host-side architecture tests and adjusts a split-mode test setup. It exercises model metadata/architecture handling rather than a backend op. Adds no environment variable, flag, or CMake option. Check: model/architecture test only; no `test-backend-ops` op.

## 3. `ggml-cpu-nvfp4-avx2.patch`

Files: `ggml/src/ggml-cpu/arch/x86/quants.c`, `quants.h`, `ggml-cpu.c` (+181/-2). It adds AVX2 NVFP4 dequantization and dot-product support, including type traits and CPU capability registration. The affected paths are quantized `MUL_MAT`/NVFP4 weight handling. Adds no switch. Check: `test-backend-ops` `MUL_MAT_ID` with `GGML_TYPE_NVFP4` and `MUL_MAT` NVFP4 cases; repacked-weight paths remain not covered.

## 4. `ggml-cpu-op-profiler.patch`

Files: `ggml/src/ggml-cpu/ggml-cpu.c` (+95/-0). It adds an optional per-op CPU wall-time profiler, collecting graph/node totals and printing a summary at exit. It covers the CPU compute dispatcher and op/weight-type accounting. Adds `GGML_CPU_PROFILE` (unset/0 off, nonzero on). (Corrected: `GGML_CPU_PROF_SLOTS` is a compile-time `#define` of 1024 slots, not an environment variable.) Check: not covered by `test-backend-ops`; it is instrumentation and requires a profiled model/graph.

## 5. `test-backend-ops-inkling2-perf.patch`

Files: `tests/test-backend-ops.cpp` (+27/-0). It adds Inkling-shaped `MUL_MAT` and `MUL_MAT_ID` cases for NVFP4, Q8_0, Q4_K, Q6_K, Q5_K, F32/F16/BF16 and prompt-sized batches. Adds no environment variable. Check: directly covered by those added `MUL_MAT` and `MUL_MAT_ID` cases.

## 6. `ggml-superpages-macos.patch`

Files: `ggml/src/ggml.c` (+46/-1). It allocates sufficiently large Intel-macOS buffers with 2 MiB superpages when available and falls back to normal pages otherwise. It changes `ggml_aligned_malloc/free` and the Apple VM allocation path. Adds `GGML_SUPERPAGES` (unset/0 off, nonzero requests superpages; only applicable on the guarded macOS build). Check: not covered by `test-backend-ops`; allocator/page behavior is not an op-level assertion.

## 7. `llama-moe-cache-looped.patch`

Files: `src/llama-moe-cache.cpp` (+77/-6). It extends the host MoE expert-cache copy path for looped layers, including cache slot sizing, selection, and copy bookkeeping. It touches expert IDs, tensor rows, and cache hit/miss accounting. Adds no environment variable. Check: model-level only (KLD / undo check); cache scheduling is not an isolated backend op.

## 8. `llama-bench-moe-cache.patch`

Files: `tools/llama-bench/llama-bench.cpp` (+8/-0). It lets the benchmark override MoE cache size and CPU-share parameters from the environment. Adds `LLAMA_BENCH_MOE_CACHE_MIB` (unset means command-line/default value) and `LLAMA_BENCH_MOE_CACHE_CPU_SHARE` (unset means command-line/default value, otherwise clamped to [0,1]). Check: not covered by `test-backend-ops`; benchmark argument plumbing only.

## 9. `ggml-cpu-unary-avx2.patch`

Files: `ggml/src/ggml-cpu/ggml-cpu.c`, `unary-ops.cpp` (+109/-2). It adds AVX2 fast paths for F32 `TANH` and `SIGMOID` and wires them into CPU unary dispatch. Adds no switch. Check: `test-backend-ops` has unary numerical cases, but the AVX2 path is only exercised when the host dispatch selects it; no patch-specific test was added.

## 10. `ggml-cpu-nvfp4-prep.patch`

Files: `ggml/src/ggml-cpu/arch/x86/quants.c`, `quants.h`, `ggml-cpu.c` (+167/-0). It adds the AVX2 preparation stage that converts/tiles F16 inputs for NVFP4 matmul and registers the CPU capability. It affects NVFP4 `MUL_MAT_ID` preparation buffers and pair sizing. Adds no switch. Check: `MUL_MAT_ID` NVFP4 cases exercise the route, but repacked weights are never used by `test-backend-ops`.

## 11. `ggml-vulkan-offload-matmul-only.patch`

Files: `ggml/src/ggml-vulkan/ggml-vulkan-debug.cpp` (+5/-1). It changes Vulkan debug/offload reporting so the matmul-only placement is visible in diagnostics. Adds no switch. Check: not covered by `test-backend-ops`; placement/debug behavior is backend scheduling, not an op result.

## 12. `ggml-cpu-flash-attn-inkling2.patch`

Files: `ggml/src/ggml-cpu/common.h`, `ggml-cpu.c`, `ops.cpp` (+330/-5). It adds banded/sink-aware FlashAttention CPU kernels and dispatch, including GQA limits, scratch storage, and KV traversal. It touches `FLASH_ATTN_EXT` with F16 KV, relative-bias/sink inputs, and decode/prompt shapes. Adds no switch. Check: `test-backend-ops` FlashAttention cases exercise ordinary and banded/sink forms; a fast path that does not test `params->use_ref` is compared with itself, so numerical reference coverage is limited.

## 13. `ggml-cpu-op-profiler-one-token.patch`

Files: `ggml/src/ggml-cpu/ggml-cpu.c` (+34/-2). It adds a profiler filter for one-token graphs containing expert matmul or FlashAttention work. Adds `GGML_CPU_PROFILE_ONE_TOKEN` (unset/0 off, nonzero on); it only affects profiling when the main profiler is enabled. Check: not covered by `test-backend-ops`; instrumentation only.

## 14. `test-backend-ops-inkling2-fa-perf.patch`

Files: `tests/test-backend-ops.cpp` (+13/-0). It adds Inkling 2 FlashAttention prompt and decode shapes, including GQA, banding, sinks, and the cache layout permutation. Adds no environment variable. Check: directly covered by `FLASH_ATTN_EXT` and `FLASH_ATTN_EXT_BANDED_SINKS` cases.

## 15. `ggml-sched-no-gpu-expand.patch`

Files: `ggml/src/ggml-backend.cpp` (+11/-2). It adds scheduler control over upward GPU expansion when assigning graph nodes, preserving host-weight/offload placement. It changes backend scheduler assignment rather than tensor arithmetic. Adds `GGML_SCHED_NO_GPU_EXPAND` (default 0; 1 disables expansion, 2 expands only GPU-resident weight ops downward). Check: not covered by `test-backend-ops`; scheduling changes are not op-level.

## 16. `ggml-llama-prompt-timing-diagnostics.patch`

Files: `ggml/src/ggml-backend.cpp`, `ggml/src/ggml-vulkan/ggml-vulkan.cpp`, `src/llama-kv-cache.cpp`, `src/models/inkling2.cpp`, `src/llama-context.h`, `src/llama-context.cpp` (+183/-7). It adds scheduler copy timing, Vulkan upload timing, KV-position diagnostics, and MoE copy statistics. It touches backend transfers, KV layout validation, and Inkling context bookkeeping. Adds `GGML_SCHED_TIMING` (presence enables), `GGML_VK_UPLOAD_TIMING` (presence enables), `LLAMA_KV_POS_DEBUG` (nonzero enables), and `LLAMA_MOE_COPY_STATS` (presence enables); all are off when unset. Check: not covered by `test-backend-ops`; diagnostics and scheduling are model/runtime-level.

## 17. `test-backend-ops-inkling2-kv-layout.patch`

Files: `tests/test-backend-ops.cpp` (+13/-4). It extends banded FlashAttention test tensors to represent contiguous, padded, and the KV cache's permuted head-adjacent layout. Adds no environment variable. Check: directly covered by the added banded-sink FlashAttention cases with `strided=2`.

## 18. `ggml-cpu-inkling2-opt-v2.patch`

Files: `ggml/include/ggml.h`, `ggml/src/ggml.c`, `ggml-blas/ggml-blas.cpp`, `ggml-cpu.c`, `ops.h`, `ops.cpp`, `binary-ops.cpp`, `quants.h`, `arch/x86/quants.c` (+786/-79). It adds CPU/BLAS dispatch thresholds, QoS control, NVFP4 preparation integration, tiled FlashAttention, and contiguous multiply/overlap optimizations. It touches `MUL_MAT`, `MUL_MAT_ID`, `FLASH_ATTN_EXT(_BANDED)`, `CONT`, and transpose/binary helpers. Adds `GGML_BLAS_MIN_BATCH` (default 32), `GGML_BLAS_QUANT_MIN_BATCH` (default `GGML_BLAS_MIN_BATCH`), and `GGML_MACOS_QOS` (default enabled unless exactly `0`). Check: `MUL_MAT`, `MUL_MAT_ID`, and FlashAttention op cases cover shapes, but repacked weights and scheduling/fast-path choices are not fully covered.

## 19. `ggml-vulkan-hybrid-opt-v2.patch`

Files: `ggml/src/ggml-backend.cpp`, `ggml/src/ggml-vulkan/ggml-vulkan.cpp` (+62/-13). It refines hybrid buffer usage, scheduler expansion, Vulkan quantized row-multiple tuning, and DMMV workgroup selection. It touches backend buffer placement and Vulkan matmul dispatch. Adds `GGML_VK_RM_STDQ`, `GGML_VK_RM_KQ`, and `GGML_VK_RM_IQ` (unset keeps built-in defaults; positive values override row multiples), plus `GGML_VK_DMMV_WG` (unset keeps default; values >=16 override). Check: not covered by `test-backend-ops`; Vulkan placement/tuning is backend-specific.

## 20. `llama-inkling2-hybrid-opt-v2.patch`

Files: `src/llama-graph.h`, `llama-graph.cpp`, `llama-kv-cache.h`, `llama-kv-cache.cpp`, `llama-model.cpp`, `models/models.h`, `models/inkling2.cpp` (+319/-74). It adds Inkling looped-layer graph/KV handling and explicit CPU/GPU tensor placement, including output-head and layer-range overrides. It touches looped MoE/attention graphs, KV cache tensors, and model loading. Adds `LLAMA_GPU_LAYER_RANGE` (unset means normal placement; valid `a-b` selects GPU layers) and `LLAMA_GPU_OUTPUT` (unset means normal placement; nonzero/zero forces output tensor GPU/CPU). Check: model-level only (KLD / undo check); fusions and scheduling changes are not op-level.

## 21. `ggml-cpu-cont-mul-mat-overlap.patch`

Files: `ggml/src/ggml-cpu/ggml-cpu.c` (+5/-2). It adjusts CPU continuous `MUL_MAT` work partitioning so overlap/parallel work is retained for the Inkling shapes. Adds no switch. Check: `MUL_MAT` cases exercise the operation, but the overlap scheduling itself is not separately covered.

## 22. `server-replay-livelock.patch`

Files: `tools/server/server-context.cpp` (+1/-1). It changes server replay termination/progress handling to avoid a livelock. Adds no switch. Check: not covered by `test-backend-ops`; server request/replay behavior requires a server-level check.

## 23. `llama-ngram-rs-rollback.patch`

Files: `common/common.h`, `src/llama-graph.cpp` (+12/-1). It makes n-gram speculative drafts request sequence rollback snapshots unless explicitly disabled, preventing partly accepted drafts from being decoded twice. Adds `LLAMA_NGRAM_RS` (default enabled; `0` disables snapshots). Check: model-level only (KLD / undo check); speculative rollback is not a backend op.

## 24. `hunt-2026-11-26-cpu.patch`

Files: `ggml/src/ggml-cpu/arch/x86/repack.cpp`, `ggml-cpu.c`, `llamafile/sgemm.cpp`, `ops.cpp`, `ops.h`, `unary-ops.cpp`, `unary-ops.h`, `src/llama-graph.cpp`, `src/models/inkling2.cpp` (+2203/-319). It adds/rewrites broad AVX2 CPU kernels, small-N GEMM paths, unary/binary fusions, and Inkling graph support. The changed ops include `MUL_MAT`, `MUL_MAT_ID`, `ADD`, `MUL`, `CONT`, `VIEW`, `RESHAPE`, `CPY`, `CONCAT`, `RMS_NORM`, `SOFT_MAX`, `TANH`, and `SIGMOID`. Adds no environment switch. Check: matching `test-backend-ops` arithmetic, matmul, unary, and norm cases cover ordinary paths; repacked weights, fusions, and scheduling are not fully covered.

## 25. `hunt2-2026-11-26-agy.patch`

Files: `ggml/src/ggml-cpu/ggml-cpu.c`, `llamafile/sgemm.cpp`, `ops.cpp`, `ops.h`, `unary-ops.cpp`, `unary-ops.h`, `ggml-impl.h`, `src/models/inkling2.cpp` (+2171/-326). It adds further AVX2 small-N GEMM and operation-specialized kernels, including F32/F16/BF16 load paths and Inkling attention/MLP handling. It touches matmul, unary, broadcast/reshape/view/copy, repeat, scale, softmax, and related tensor paths. Adds no environment switch. Check: corresponding `test-backend-ops` arithmetic/matmul/unary cases exercise generic operations; specialized/fused paths and repacked weights are not fully covered.

## 26. `hunt3-2026-11-27-agy.patch`

Files: `ggml/src/ggml-cpu/arch/x86/repack.cpp`, `ggml-cpu.c`, `ops.cpp`, `ops.h`, `repack.cpp`, `traits.h`, `unary-ops.cpp`, `unary-ops.h`, `src/models/inkling2.cpp` (+1318/-67). It adds the latest CPU repack/trait support and more specialized AVX2 kernels for Inkling tensor shapes, including NVFP4 and unary/scale/repeat paths. It touches `GET_ROWS`, `MUL`, `MUL_MAT`, `VIEW`, `SCALE`, `REPEAT`, `UNARY`, and `ADD` dispatch. Adds no environment switch. Check: generic backend-op cases cover the underlying ops, but `test-backend-ops` never uses repacked weights, so the repack route is not covered.

## 27. `hunt4-2026-11-28-combined.patch`

Files: `ggml/src/ggml-cpu/arch/x86/quants.c`, `arch/x86/repack.cpp`, `ggml-cpu.c`, `quants.h`, `repack.cpp`, `repack.h`, `unary-ops.cpp`, `unary-ops.h` (+1282/-56). Round 4. A fused one-token NVFP4 expert block (gate+up, SITU activation, down and the weighted sum in one op, with a fixed-order sum); 3-row Q4_K/IQ4_NL/Q4_0 repack GEMVs, an 8-row Q4_K GEMM and L2-tiled repack chunks; an expert-parallel, L2-tiled multi-token NVFP4 `MUL_MAT_ID` with x6c/x5c kernels; a one-block-ahead prefetch in the one-token Q4_K GEMV.

## 28. `hunt6-2026-11-28-fa-small-q.patch`

Files: `ggml/src/ggml-cpu/ggml-cpu.c`, `ops.cpp` (+785/-1). Round 6. A CPU flash-attention path for small query batches with grouped-query attention (draft verification), used only from 64 visible KV slots.

## 29. `hunt7-2026-11-29-nvfp4-stream-prompt-fa.patch`

Files: `ggml/src/ggml-cpu/arch/x86/quants.c`, `ggml-cpu.c`, `ops.cpp`, `quants.h` (+1033/-167). Round 7. A streaming one-token NVFP4 expert kernel (byte-level dot products, a 3,888-byte T0 prefetch; bit-exact) and a prompt flash-attention path with the relative bias fused in (bit-exact).

## 30. `hunt8-2026-11-29-gemv-stream-draft-kernels.patch`

Files: `ggml/src/ggml-cpu/arch/x86/quants.c`, `arch/x86/repack.cpp`, `ggml-cpu.c`, `quants.h`, `unary-ops.cpp` (+1352/-188). Round 8. Bit-exact streaming prefetch in the one-token f16/f32/bf16 GEMVs and a two-pass loop-control kernel; bit-exact one-row Q4_K and IQ4_NL streaming GEMVs; zero-spill multi-token NVFP4 kernels (x2c..x8c) and a balanced expert-parallel path, used only for batches of 2-17 tokens (draft verification); row-parallel activation quantisation in `MUL_MAT_ID` for 2-17 tokens.

## 31. `hunt9-2026-11-30-q4k-iq4-batch-gemm.patch`

Files: `ggml/src/ggml-cpu/arch/x86/quants.c`, `arch/x86/repack.cpp`, `quants.h`, `repack.cpp` (+652/-1030). Round 9. Zero-spill batch Q4_K and IQ4_NL GEMM kernels and an LPT/L2-aware `MUL_MAT_ID` scheduler. The Q4_K GEMM is not bit-exact; it passes every KL-divergence gate.

## 32. `hunt10-2026-11-30-json-escaped-lookup.patch`

Files: `common/ngram-map.cpp`, `common/ngram-map.h`, `common/speculative.cpp`, `common/speculative.h`, `tools/server/server-context.cpp` (+186/-5). Prompt lookup (`ngram-simple`) also searches a JSON-escaped copy of the prompt without `cat -n` line numbers, so drafts work inside tool-call arguments (Claude Code's Write and Edit). Drafting only: the output is unchanged.

## 33. `hunt11-2026-11-30-prompt-disk-cache.patch`

Files: `tools/server/server-context.cpp` (+165/-0). Keeps prompt states on disk: a prompt of 2,048-12,288 tokens is saved once per shared start, and the newest files go into the RAM prompt cache at startup, so an agent's system prompt and tools survive a server restart. `run.sh` turns it on (`PROMPT_CACHE=1`).

## 34. `hunt12-2026-12-01-sparse-attention.patch`

Files: `ggml/src/ggml-cpu/CMakeLists.txt`, `ops.cpp`, `sparse-attn.cpp` (new), `sparse-attn.h` (new) (+738/-4). Round 12: a Codex prototype, finished by the orchestrator. Sparse attention for one-token writing steps in the 8 full-attention visits when the context is longer than 8,192 tokens, the KV cache is F16 and its cells are in order. Each step attends to the first 4-position block, the last 1,024 positions and the best-scoring older blocks (at least 4,096 positions or 20% of the context). Blocks are scored against 4-bit mean-key summaries, with a coarse 16-position stage first, and the choice is reused for 4 steps. Each block keeps a fingerprint of its first key row, so when a reused prompt state is overwritten at the same positions its summary is rebuilt. Everything else (prompt reading, draft batches, the 40 sliding-window visits) runs the exact kernels. Approximate by design (`docs/RESULTS.md`, Long contexts). `run.sh` turns it on (`SPARSE=1`).

## 35. `hunt13-2026-12-02-prompt-fa-draft-sparse.patch`

Files: `ggml/src/ggml-cpu/fa-prompt-avx2.h` (new, +1336), `ggml-cpu.c` (+24), `ops.cpp` (+107/-43), `sparse-attn.cpp` (+74/-52) (+1541/-95). Round 13, three changes. (1) Antigravity: an exact AVX2 prompt attention kernel for batches of more than 17 queries (6x16 packed-panel QK and PV micro-kernels, tasks per KV head and query tile with work stealing, a bitset for the sliding-window mask, vectorised relative bias), called first in the tiled GQA path; `ggml-cpu.c` enlarges the work buffer for it. Bit-exact (0 ULP on all 12 Inkling attention shapes). (2) Codex: the exact small-batch GQA path extended from 8 to 17 queries, so 9-17-token draft batches no longer fall back to the generic path (`GGML_FA_SMALL_Q_17=0` restores the fallback); KV heads are split across threads. Changes rounding for 9-17-token batches; passes the gates. (3) Codex: patch 34's sparse attention for draft batches of 8-17 queries above 8,192 tokens of context (`GGML_FA_SPARSE_BATCH`, default 1 when `GGML_FA_SPARSE=1`; `GGML_FA_SPARSE_BATCH_MIN`, default 8), with a fresh block choice per batch and reuse of a recent choice for smaller batches. Approximate by design (`docs/RESULTS.md`, Long contexts). `run.sh` turns it on (`SPARSE_BATCH=1`).

## 36. `hunt14-2026-12-03-prompt-matmuls.patch`

Files: `ggml/src/ggml-cpu/nvfp4-prompt-avx2.h` (new, +343), `arch/x86/repack.cpp` (+357/-194), `repack.cpp` (+98/-18), `ggml-cpu.c` (+99/-16), `ops.cpp` (+122), `ops.h` (+1), `unary-ops.cpp` (+141) (+1161/-228). Round 14: exact kernels for batches of more than 17 tokens (prompt reading), three changes. (1) Antigravity: an AVX2 NVFP4 MUL_MAT_ID kernel that decodes each 6-row weight tile to int8 once and keeps it in L1, with a 6x1 micro-kernel that needs no horizontal adds and activations quantized in parallel by row: 310-329 G multiply-adds per second against 190-203, bit-identical (0 ULP on 76.86M outputs). (2) Antigravity: strip kernels for the Q4_K and IQ4_NL prompt matmuls, a faster Q8_K quantization, prompt MUL_MAT_ID batching and several fused steps in the loop-control and sigmoid gating code. (3) Orchestrator: the fused loop-control prompt path sums the last T % 4 tokens of a batch in the order of the path it replaces, so batches that are not a multiple of 4 tokens stay exact. No runtime environment variable. Check: MUL_MAT and MUL_MAT_ID cases in `test-backend-ops`; logits against the previous build at prompt batches of 24, 41, 85, 88, 89, 90 and 512 tokens; a temperature-0 server replay of a Claude Code session (15/15 identical replies).

## 37. `hunt16-2026-12-05-draft-batches.patch`

Files: `ggml/src/ggml-cpu/arch/x86/quants.c` (+434), `quants.h` (+7), `arch/x86/repack.cpp` (+50/-3), `repack.cpp` (+66/-4), `ggml-cpu.c` (+85/-23), `ops.cpp` (+19/-13), `unary-ops.cpp` (+5/-5), `fa-prompt-avx2.h` (+1/-1) (+667/-49). Rounds 15 and 16: draft batches of 2-17 tokens, which check prompt-lookup drafts, four changes. (1) Codex (round 15): the 4-query small-batch GQA attention computes its QK dot products directly from the F16 cache, 12 rows at a time, in the same summation order as before (exact). (2) Antigravity: NVFP4 expert kernels for 2-17-token batches: row preparation for one column, prefetching 2-6-column kernels, and patch 36's 6x1 decode-once micro-kernel from 7 columns up. (3) Antigravity: the Q4_K and IQ4_NL strip kernels from 12 and 16 rows (previously 24), prefetching GEMM variants for 2-12 rows, block-parallel activation quantization, and the sigmoid-gating and loop-control fusions for 4-17 tokens. Parts 1-3 give bit-identical output. (4) Codex: draft batches of 2-17 queries that sparse attention does not take now run patch 35's tiled prompt attention kernel instead of the small-batch path, 1.2-1.9 times faster per full-attention visit at 16K. The tiled kernel sums in a different order, so these batches round differently (passes the gates; `GGML_FA_TILED_DRAFT=0` restores the old routing). Check: FLASH_ATTN_EXT, MUL_MAT and MUL_MAT_ID cases in `test-backend-ops`; logits against the previous build at batches of 7 and 13 tokens (parts 1-3); the KLD gates; a temperature-0 server replay of a Claude Code session.

## Summary

| # | patch | files | +/- | env vars added | coverage |
|---:|---|---:|---:|---|---|
|1|ggml-vulkan-pregen|1|+146/-127|CMake `GGML_VULKAN_PREGEN_SHADERS`|build only|
|2|test-llama-archs-inkling2-host|1|+11/-2|-|architecture test|
|3|ggml-cpu-nvfp4-avx2|3|+181/-2|-|NVFP4 matmul cases|
|4|ggml-cpu-op-profiler|1|+95/-0|GGML_CPU_PROFILE (GGML_CPU_PROF_SLOTS is a compile-time #define, not a variable; corrected)|not covered|
|5|test-backend-ops-inkling2-perf|1|+27/-0|-|MUL_MAT/MUL_MAT_ID|
|6|ggml-superpages-macos|1|+46/-1|GGML_SUPERPAGES|not covered|
|7|llama-moe-cache-looped|1|+77/-6|-|model-level|
|8|llama-bench-moe-cache|1|+8/-0|LLAMA_BENCH_MOE_CACHE_MIB, LLAMA_BENCH_MOE_CACHE_CPU_SHARE|not covered|
|9|ggml-cpu-unary-avx2|2|+109/-2|-|unary cases, dispatch-dependent|
|10|ggml-cpu-nvfp4-prep|3|+167/-0|-|NVFP4 matmul; no repack coverage|
|11|ggml-vulkan-offload-matmul-only|1|+5/-1|-|not covered|
|12|ggml-cpu-flash-attn-inkling2|3|+330/-5|-|FlashAttention cases|
|13|ggml-cpu-op-profiler-one-token|1|+34/-2|GGML_CPU_PROFILE_ONE_TOKEN|not covered|
|14|test-backend-ops-inkling2-fa-perf|1|+13/-0|-|FlashAttention cases|
|15|ggml-sched-no-gpu-expand|1|+11/-2|GGML_SCHED_NO_GPU_EXPAND|not covered|
|16|ggml-llama-prompt-timing-diagnostics|6|+183/-7|GGML_SCHED_TIMING, GGML_VK_UPLOAD_TIMING, GGML_VK_NO_TRANSFER_QUEUE (added; corrected), LLAMA_KV_POS_DEBUG, LLAMA_MOE_COPY_STATS|not covered|
|17|test-backend-ops-inkling2-kv-layout|1|+13/-4|-|banded FA KV layout|
|18|ggml-cpu-inkling2-opt-v2|9|+786/-79|GGML_BLAS_MIN_BATCH, GGML_BLAS_QUANT_MIN_BATCH, GGML_MACOS_QOS|matmul/FA; partial|
|19|ggml-vulkan-hybrid-opt-v2|2|+62/-13|GGML_VK_RM_STDQ/KQ/IQ, GGML_VK_DMMV_WG|not covered|
|20|llama-inkling2-hybrid-opt-v2|7|+319/-74|LLAMA_GPU_LAYER_RANGE, LLAMA_GPU_OUTPUT|model-level|
|21|ggml-cpu-cont-mul-mat-overlap|1|+5/-2|-|MUL_MAT; overlap not isolated|
|22|server-replay-livelock|1|+1/-1|-|server-level only|
|23|llama-ngram-rs-rollback|2|+12/-1|LLAMA_NGRAM_RS|model-level|
|24|hunt-2026-11-26-cpu|9|+2203/-319|-|generic ops; partial|
|25|hunt2-2026-11-26-agy|8|+2171/-326|-|generic ops; partial|
|26|hunt3-2026-11-27-agy|9|+1318/-67|-|generic ops; no repack coverage|
|27|hunt4-2026-11-28-combined|8|+1282/-56|-|MUL_MAT, MUL_MAT_ID; the fused block only end to end|
|28|hunt6-2026-11-28-fa-small-q|2|+785/-1|-|FLASH_ATTN_EXT|
|29|hunt7-2026-11-29-nvfp4-stream-prompt-fa|4|+1033/-167|-|MUL_MAT_ID, FLASH_ATTN_EXT; KLD|
|30|hunt8-2026-11-29-gemv-stream-draft-kernels|5|+1352/-188|-|MUL_MAT, MUL_MAT_ID; KLD|
|31|hunt9-2026-11-30-q4k-iq4-batch-gemm|4|+652/-1030|-|MUL_MAT, MUL_MAT_ID; KLD|
|32|hunt10-2026-11-30-json-escaped-lookup|5|+186/-5|LLAMA_SPEC_JSON_LOOKUP (0 = off)|server tool-call drafting test|
|33|hunt11-2026-11-30-prompt-disk-cache|1|+165/-0|LLAMA_PROMPT_DISK_CACHE (folder; unset = off)|server restart test|
|34|hunt12-2026-12-01-sparse-attention|4|+738/-4|GGML_FA_SPARSE (1 = on), GGML_FA_SPARSE_BUDGET, _BUDGET_PCT, _WINDOW, _COARSE, _MIN_CTX, _RESCORE; diagnostics _PROFILE, _DEBUG, _ORACLE, _RANK_MAX, _LAYERS, _COVER_PCT, _NO_FINGERPRINT|FLASH_ATTN_EXT cases with it off; the sparse path only end to end (one-token KLD, needles, a server prompt-cache test)|
|35|hunt13-2026-12-02-prompt-fa-draft-sparse|4|+1541/-95|GGML_FA_SPARSE_BATCH (1 = on with GGML_FA_SPARSE), GGML_FA_SPARSE_BATCH_MIN, GGML_FA_SMALL_Q_17 (0 = old path)|FLASH_ATTN_EXT and FLASH_ATTN_EXT_BANDED cases (exact parts); sparse batches only end to end (batch KLD, needles with prompt lookup, a copying test)|
|36|hunt14-2026-12-03-prompt-matmuls|7|+1161/-228|-|MUL_MAT, MUL_MAT_ID; logits at uneven prompt batches; server replay|
|37|hunt16-2026-12-05-draft-batches|8|+667/-49|GGML_FA_TILED_DRAFT (0 = old routing)|FLASH_ATTN_EXT, MUL_MAT, MUL_MAT_ID; logits at batches of 7 and 13 (exact parts); KLD gates; server replay|

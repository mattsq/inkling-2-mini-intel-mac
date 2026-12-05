# Inkling 2 Mini on an Intel Mac

Scripts and a llama.cpp patch series that run [Inkling 2 Mini](https://huggingface.co/unsloth/Inkling-2-Mini-GGUF) locally on an
old Intel Mac, about twice as fast as the stock CPU build, tuned for using it as a coding agent with Claude Code.

Developed and measured on a 2017 iMac: Intel Core i5-7500 (4 cores, AVX2), DDR4-2400 (27 GB/s), Radeon Pro 570 (4 GB), macOS 13.7.

| | Before | This repository |
|---|---|---|
| Writing, one token at a time | ~3.9 tokens/s (stock CPU runtime) | ~8.3 tokens/s; 9.0-9.6 in the 3-5 Dec runs |
| Reading a prompt (512 tokens) | 41.6 tokens/s (without patch 36) | 56.3-56.9 tokens/s |
| Long code edit with prompt lookup | | ~14.5 tokens/s |
| A long file rewritten by Claude Code's Write tool | 6.7 tokens/s (without patch 32) | 15.7 tokens/s |
| Writing with 16K / 32K tokens of context | 6.2-6.4 / 4.6-5.3 tokens/s (without patch 34) | 7.2-7.4 / 6.6-6.9 tokens/s |
| Reading a prompt (512 tokens) after 16K of context | 31.3-31.4 tokens/s (without patch 36) | 39.1-39.5 tokens/s |
| Reading prompts in a replayed Claude Code session (9-22K tokens of context) | 31.7-32.7 tokens/s (without patch 36) | 40.7-41.6 tokens/s |
| Writing in the same replayed session (prompt lookup on) | 8.59 tokens/s (without patch 37) | 9.06 tokens/s |
| Checking 4 / 8 / 16 drafted tokens | 16.2 / 23.4 / 31.2 tokens/s (without patch 37) | 17.9-18.4 / 25.7-26.2 / 34.2-34.5 tokens/s |
| A small Claude Code coding task, end to end | 45 min (an early build, 23 Nov) | 27 min |

Details, method and caveats: [docs/RESULTS.md](docs/RESULTS.md).

## What it does

- **AVX2 kernels for this model**: NVFP4 expert weights (including a fused one-token expert block with streaming prefetch),
  Q4_K/IQ4_NL GEMV and GEMM, flash attention for Inkling 2's sliding-window and full-attention layers (with a tiled prompt
  kernel, patch 35), exact prompt kernels for the NVFP4 experts and the Q4_K/IQ4_NL matmuls (patch 36), the same kinds of
  kernels for 2-17-token draft batches (patch 37), fast tanh and sigmoid, and many fused operations. Most of the gain.
- **Hybrid placement**: everything runs on the CPU except the output head, which runs on the Radeon through MoltenVK.
- **Prompt lookup drafting** for edits, fixed for JSON tool calls (patch 32), and a **prompt disk cache** that keeps Claude
  Code's system prompt across server restarts (patch 33).
- **Sparse attention for long contexts** (patch 34, on by default): above 8,192 tokens of context, the 8 full-attention layers
  read only the most relevant parts of the context when writing, about 17% faster at 16K and 30% at 32K for a small accuracy
  cost. Patch 35 does the same when checking drafted tokens (batches of 8-17): 16-20% less time per drafted token in 17-token
  batches at 16K.
- **A leaner model file**: attention and the output head re-quantised with an importance matrix, 15 GB instead of 17.6 GB, so fewer
  bytes are read per token.
- A hand-over mode that reads long documents on the GPU with a second copy of the model.

The 37 patches are described in [docs/PATCHES.md](docs/PATCHES.md); what didn't work is in [docs/LESSONS.md](docs/LESSONS.md).

## Requirements

- An Intel Mac with AVX2 on macOS 13 (tested on 13.7 only), and enough memory for the model: 32 GB or more is recommended for the default model
  (`setup.sh` picks a smaller quant automatically below 28 GB, but the patches and tuning target the default).
- About 40 GB of free disk for the original model, the lean copy and the build.
- Xcode command line tools (`xcode-select --install`) and CMake, for the patched build.
- Optional: a Radeon GPU that MoltenVK supports, for hybrid and hand-over modes. `MODE=cpu` works without one.

## Install

Clone into `~/inkling-2-mini` (some test scripts assume that path):

```bash
git clone https://github.com/mattsq/inkling-2-mini-intel-mac ~/inkling-2-mini
```

```bash
cd ~/inkling-2-mini && bash setup.sh
```

`setup.sh` profiles the Mac, downloads Unsloth's llama.cpp runtime for Intel macOS and the model (17.6 GB) from Hugging Face with
checksums, and starts the stock build on the CPU. Stop it with Ctrl-C.

```bash
bash ~/inkling-2-mini/gpu/gpu-setup.sh
```

`gpu-setup.sh` downloads the same llama.cpp source, applies the 37 patches, builds it with Vulkan, runs the GPU and correctness
tests, and benchmarks it against the stock runtime: about 70 minutes on the test Mac, 6 of them building. Its report is
`gpu/gpu-report.txt`; its benchmarks use the original model and plain settings, so they are slower than `run.sh` with the lean
model. From then on `run.sh` uses the new build.

Optional but recommended: the lean model that `run.sh` is tuned for. It needs ggml-org's importance matrix for Inkling 2 Mini
([ggml-org/Inkling-2-Mini-GGUF](https://huggingface.co/ggml-org/Inkling-2-Mini-GGUF), `imatrix.gguf`, 90,752,032 bytes, SHA-256
`553662ef0d5e3d047e5753bf8275c26bbdd4306c60ddf6dc9f46c7f49f19452a`):

```bash
curl -L -o ~/inkling-2-mini/models/imatrix.gguf https://huggingface.co/ggml-org/Inkling-2-Mini-GGUF/resolve/main/imatrix.gguf
```

```bash
shasum -a 256 ~/inkling-2-mini/models/imatrix.gguf
```

```bash
ATTN=q4_k IMATRIX=~/inkling-2-mini/models/imatrix.gguf bash ~/inkling-2-mini/lean/lean-model.sh
```

`lean-model.sh` writes the lean copy, compares it with the original and benchmarks both. Then point `run.sh` at it:

```bash
echo UD-Q4_K_XL-lean-q4_k-im > ~/inkling-2-mini/models/QUANT
```

## Run

```bash
bash ~/inkling-2-mini/run.sh
```

The chat UI and an OpenAI-compatible API are at http://127.0.0.1:8080 (API base `/v1`; Anthropic-style `/v1/messages` too). The
options are documented at the top of `run.sh`. The main ones:

- `MODE`: `hybrid` (default), `cpu`, `gpu`, or `handover` for long documents.
- `LOOKUP=1` (default): prompt-lookup drafting.
- `PROMPT_CACHE=1` (default): keep agents' shared prompt starts in `prompt-cache/` across restarts (about 1 GB per folder).
- `SPARSE=1` (default): sparse attention above 8,192 tokens of context; `SPARSE=0` computes attention exactly.
- `SPARSE_BATCH=1` (default, with `SPARSE=1`): drafted tokens are checked with sparse attention too; `SPARSE_BATCH=0` checks
  them exactly.
- `EFFORT`: default thinking effort (`low`).
- `CTX`: context length (default 32,768; use 65,536 for Claude Code).

## Using it with Claude Code

`agent-test/claude-local.sh` runs Claude Code against the local server with its own configuration
(`agent-test/claude-config/settings.json`): only the Read, Edit, Write and Bash tools, Bash in the macOS sandbox, web tools denied,
and a clean environment. Start the server with room for an agent:

```bash
CTX=65536 bash ~/inkling-2-mini/run.sh
```

Then, in another terminal, in a throwaway git repository:

```bash
WORK=~/some-scratch-repo bash ~/inkling-2-mini/agent-test/claude-local.sh
```

Expect a few minutes for the first request (Claude Code sends about 6,400 tokens), then much shorter turns.

## Repository layout

| Path | Contents |
|---|---|
| `setup.sh`, `run.sh` | install and run |
| `gpu/gpu-setup.sh`, `gpu/kit/patches/`, `gpu/inkling-vulkan-kit.tar.xz` | the patched build: 37 patches; MoltenVK 1.4.2, Vulkan and SPIR-V headers and pre-built shaders |
| `lean/` | the lean model recipe and its tensor-type lists |
| `handover/` | the two-server hand-over proxy for long documents |
| `agent-test/` | the sandboxed Claude Code launcher |
| `writing-speed/tools/` | speed and quality tests (see its README) |
| `hunt6/` | the multi-agent harness, for reference ([docs/MULTI-AGENT.md](docs/MULTI-AGENT.md)) |
| `docs/` | results, patches, lessons, method |

## Status and caveats

- Personal project, tuned and tested on one machine. The patches target Unsloth's llama.cpp tag `b12588-mix-c0c3de8` only and are
  not intended for upstream llama.cpp.
- Some kernels are not bit-exact with the stock build (patch 31's batch Q4_K GEMM); every change passed KL-divergence gates against
  the original model ([docs/RESULTS.md](docs/RESULTS.md#quality)).
- The lean model is a lower-precision copy of the original (mean KLD 0.0122 against it).
- Sparse attention (patch 34) is approximate by design: at 32K tokens of context the next-token distribution differs from exact
  attention by a mean KLD of 0.0025 and the top token matches 98.0% of the time; `SPARSE=0` turns it off
  ([docs/RESULTS.md](docs/RESULTS.md#long-contexts)). Patch 35 uses it for drafted tokens too (17-token batches at 16K: mean KLD
  0.0023, same top token 99.2%); `SPARSE_BATCH=0` keeps those exact.
- One of the two picture tests (a zebra) returns an empty answer with both the stock and the patched build.

## How it was written

Most of the code in the patches and scripts was written by AI coding agents (Anthropic's Claude Code as orchestrator, OpenAI's
Codex and Google's Antigravity as workers) under the owner's direction and review, with every change benchmarked and checked
against the original model's outputs. See [docs/MULTI-AGENT.md](docs/MULTI-AGENT.md).

## Credits and licences

- The scripts and documentation in this repository: MIT ([LICENSE](LICENSE)).
- The patches modify [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT, the ggml authors) as forked by
  [Unsloth](https://github.com/unslothai/llama.cpp); they are offered under the same MIT terms. `lean/kld-text.txt` is llama.cpp's
  README, and `writing-speed/tools/long_edit_src.py` is from llama.cpp's scripts (both MIT).
- `gpu/inkling-vulkan-kit.tar.xz` contains [MoltenVK](https://github.com/KhronosGroup/MoltenVK) 1.4.2 (Apache-2.0, licence
  included), the Khronos Vulkan headers (Apache-2.0 OR MIT) and SPIR-V headers (MIT), whose notices are in the header files, Vulkan
  shaders generated from llama.cpp's sources (MIT), and a small memory-bandwidth probe of ours.
- Model weights are not included; they are downloaded from Unsloth's Hugging Face repository and are subject to the model's own
  licence (Apache-2.0, for both [the original model](https://huggingface.co/thinkingmachines/Inkling-2-Mini) and Unsloth's GGUF
  files). The importance matrix is ggml-org's.
- Not affiliated with the model's authors, Unsloth, or the llama.cpp project.

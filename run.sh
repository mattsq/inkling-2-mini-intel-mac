#!/bin/bash
# Start Inkling 2 Mini on this Mac (run setup.sh once first).
#
#   bash ~/inkling-2-mini/run.sh
#
# Chat UI and OpenAI-compatible API: http://127.0.0.1:8080   (API base: http://127.0.0.1:8080/v1)
# Press Ctrl-C in this window to stop the model.
#
# Optional settings, for example:  MODE=gpu bash ~/inkling-2-mini/run.sh
#   MODE       hybrid (default with the new build): only the output head runs on the Radeon (~250 MiB VRAM);
#                   everything else stays on CPU with the fast AVX2 NVFP4 and banded FA kernels (~6.9 tokens/s
#                   writing, ~26 tokens/s reading, zero GPU stalls with GGML_SCHED_NO_GPU_EXPAND=2).
#              cpu: everything on the CPU (~6.6 tokens/s writing, ~25.5 tokens/s reading); zero VRAM used,
#                   and the only mode for RUNTIME=original.
#              gpu: looped layers 6-9 plus the output head on the Radeon (~2.55 GiB VRAM); reads long prompts
#                   fastest (~27.8 tokens/s at 512 tokens) at a modest writing cost (~5.4 tokens/s). Good for
#                   long documents (use CTX=16384 if VRAM is tight).
#              handover: two copies of the model. One reads long prompts (1,500+ new tokens) on the Radeon at
#                   34-44 tokens/s, the other writes on the CPU as in MODE=cpu. Short messages go straight to the
#                   CPU. Needs about 30 GB of free memory, loads for up to 10 minutes, text only (no images).
#                   Also uses ports 8091 and 8092 (READER_PORT, WRITER_PORT). Needs the new build. A server that
#                   stops making progress is cut off (STALL_WRITE=120 and STALL_READ=600 seconds).
#   RUNTIME    new (default when gpu/build exists): the build made by gpu/gpu-setup.sh, with the faster
#                   NVFP4 AVX2, banded flash-attention, BLAS threshold, and hybrid/GPU placement fixes.
#                   original: the downloaded runtime, CPU only.
#   SUPERPAGES 1 (default): keep the weights in 2 MiB pages that macOS cannot compress or swap (new build).
#              0: normal 4 KiB pages.
#   EFFORT     default thinking effort: none, minimal, low (default), medium, high, xhigh, max
#   CTX        context length in tokens (default 32768; with MODE=gpu try 16384 if loading fails)
#   PORT       port (default 8080)
#   THREADS    CPU threads while writing (default: physical cores minus one, so 3 here; 3 writes about
#                   15% faster than 4 on this 4-core Mac)
#   THREADS_BATCH  CPU threads while reading prompts (default: number of physical cores)
#   LOOKUP     1 (default): prompt lookup. Matches the last 8 tokens earlier in the conversation and drafts
#                   up to 16 that followed (~8.2-8.5 tokens/s on code edits, negligible cost on prose). 0: off.
#   PROMPT_CACHE  1 (default; new build, not MODE=handover): keep the shared start of agent prompts (for example Claude
#                   Code's system prompt and tools) on disk in prompt-cache/, so the first session after a restart in a known
#                   folder reads about 2,400 tokens instead of 6,400 (about 2 minutes saved). About 1 GB per folder, 4 kept;
#                   startup loads the 2 newest (about 40 s). 0: off.
#   SPARSE     1 (default; new build): above 8,192 tokens of context, the 8 full-attention layers read the first block, the
#                   last 1,024 positions and the best-matching older blocks (at least 20% of the context) instead of every
#                   position: writing about 17% faster at 16K and 30% at 32K, a small accuracy cost (docs/RESULTS.md). 0: off.
#   SPARSE_BATCH  1 (default; with SPARSE=1): drafted tokens are checked the same way (batches of 8-17 tokens above
#                   8,192 tokens of context): checking drafts about 18% faster at 16K, a similar small accuracy cost
#                   (docs/RESULTS.md). 0: drafts are checked exactly.
#   NO_VISION  set to 1 to skip the image encoder and save about 0.6 GB of RAM
#   OPEN_BROWSER  1 (default): open the chat page once the model is loaded. 0: don't.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

QUANT="${QUANT:-$(cat models/QUANT 2>/dev/null || echo UD-Q4_K_XL)}"
MODEL="models/Inkling-2-Mini-${QUANT}.gguf"
MMPROJ="models/mmproj-F16.gguf"
PORT="${PORT:-8080}"
CTX="${CTX:-32768}"
EFFORT="${EFFORT:-low}"
CORES="$(sysctl -n hw.physicalcpu)"
THREADS="${THREADS:-$(( CORES > 1 ? CORES - 1 : 1 ))}"
THREADS_BATCH="${THREADS_BATCH:-$CORES}"
MODE="${MODE:-}"
LOOKUP="${LOOKUP:-1}"
SUPERPAGES="${SUPERPAGES:-1}"
PROMPT_CACHE="${PROMPT_CACHE:-1}"
SPARSE="${SPARSE:-1}"
SPARSE_BATCH="${SPARSE_BATCH:-1}"
URL="http://127.0.0.1:${PORT}"

NEW_SERVER="gpu/build/bin/llama-server"
if [ -z "${RUNTIME:-}" ]; then
  if [ -x "$NEW_SERVER" ]; then RUNTIME=new; else RUNTIME=original; fi
fi

case "$RUNTIME" in
  new)
    SERVER="$NEW_SERVER"
    [ -x "$SERVER" ] || { echo "The new build is missing ($SERVER). Run: bash $DIR/gpu/gpu-setup.sh, or use RUNTIME=original"; exit 1; }
    EXTRA_ARGS="--poll 100"
    export GGML_BLAS_MIN_BATCH="${GGML_BLAS_MIN_BATCH:-1000000}"
    export GGML_MACOS_QOS="${GGML_MACOS_QOS:-1}"
    ;;
  original)
    SERVER="runtime/llama-server"
    [ -z "$MODE" ] || [ "$MODE" = "cpu" ] || { echo "MODE=$MODE needs the new build (RUNTIME=new)."; exit 1; }
    EXTRA_ARGS=""
    ;;
  *) echo "RUNTIME must be new or original"; exit 1 ;;
esac

if [ -z "$MODE" ]; then
  if [ "$RUNTIME" = "new" ]; then MODE=hybrid; else MODE=cpu; fi
fi

case "$MODE" in
  hybrid)
    # 4B placement: output.weight on Vulkan0 (~250 MiB VRAM), everything else on fast CPU kernels
    DEVICE_ARGS="--device Vulkan0 --n-gpu-layers 0 --no-host"
    export LLAMA_GPU_OUTPUT="${LLAMA_GPU_OUTPUT:-1}"
    export GGML_OP_OFFLOAD_MIN_BATCH="${GGML_OP_OFFLOAD_MIN_BATCH:-1000000}"
    export GGML_SCHED_NO_GPU_EXPAND="${GGML_SCHED_NO_GPU_EXPAND:-2}"
    export GGML_VK_MAX_NODES_PER_SUBMIT="${GGML_VK_MAX_NODES_PER_SUBMIT:-1000}"
    ;;
  cpu)
    if [ "$RUNTIME" = "new" ]; then
      DEVICE_ARGS="--device none --n-gpu-layers 0"
    else
      DEVICE_ARGS="--n-gpu-layers 0"
    fi
    ;;
  gpu)
    # Looped core layers 6-9 + output head on Vulkan0 (~2.55 GiB VRAM); fastest long-prompt reading
    DEVICE_ARGS="--device Vulkan0 --n-gpu-layers 0 --no-host"
    export LLAMA_GPU_LAYER_RANGE="${LLAMA_GPU_LAYER_RANGE:-6-9}"
    export LLAMA_GPU_OUTPUT="${LLAMA_GPU_OUTPUT:-1}"
    export GGML_OP_OFFLOAD_MIN_BATCH="${GGML_OP_OFFLOAD_MIN_BATCH:-512}"
    export GGML_SCHED_NO_GPU_EXPAND="${GGML_SCHED_NO_GPU_EXPAND:-2}"
    export GGML_VK_MAX_NODES_PER_SUBMIT="${GGML_VK_MAX_NODES_PER_SUBMIT:-1000}"
    ;;
  handover)
    # two servers and a proxy, started by handover/run-handover.sh below
    DEVICE_ARGS=""
    [ -f handover/run-handover.sh ] && [ -f handover/proxy.py ] || { echo "MODE=handover needs the handover folder."; exit 1; }
    ;;
  *)   echo "MODE must be hybrid, cpu, gpu or handover"; exit 1 ;;
esac

SPEC_ARGS=""
if [ "$LOOKUP" = "1" ]; then
  # prompt lookup: match the last 8 tokens earlier in the conversation and draft up to 16 that followed
  SPEC_ARGS="--spec-type ngram-simple --spec-ngram-simple-size-n 8 --spec-ngram-simple-size-m 16 --spec-draft-n-max 16"
fi

if [ ! -x "$SERVER" ] || [ ! -f "$MODEL" ]; then
  echo "The runtime or the model is missing. Run: bash $DIR/setup.sh"
  exit 1
fi
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Port $PORT is already in use. Try: PORT=8081 bash $DIR/run.sh"
  exit 1
fi

VISION_ARGS=""
if [ "${NO_VISION:-0}" != "1" ] && [ -f "$MMPROJ" ]; then
  VISION_ARGS="--mmproj $MMPROJ"
  if [ "$MODE" = "hybrid" ] || [ "$MODE" = "gpu" ]; then
    VISION_ARGS="$VISION_ARGS --no-mmproj-offload"
  fi
fi

if [ "$RUNTIME" = "new" ] && [ "$SUPERPAGES" = "1" ]; then
  export GGML_SUPERPAGES=1
else
  unset GGML_SUPERPAGES
fi

if [ "$RUNTIME" = "new" ] && [ "$PROMPT_CACHE" = "1" ] && [ "$MODE" != "handover" ]; then
  export LLAMA_PROMPT_DISK_CACHE="${LLAMA_PROMPT_DISK_CACHE:-$DIR/prompt-cache}"
else
  unset LLAMA_PROMPT_DISK_CACHE
fi

if [ "$RUNTIME" = "new" ] && [ "$SPARSE" = "1" ]; then
  export GGML_FA_SPARSE=1
  export GGML_FA_SPARSE_BATCH="$SPARSE_BATCH"
else
  unset GGML_FA_SPARSE GGML_FA_SPARSE_BATCH
fi

if [ "$MODE" = "handover" ]; then
  QUANT="$QUANT" PROXY_PORT="$PORT" CTX="$CTX" EFFORT="$EFFORT" LOOKUP="$LOOKUP" SUPERPAGES="$SUPERPAGES" \
    THREADS="$THREADS" THREADS_BATCH="$THREADS_BATCH" bash handover/run-handover.sh > server.log 2>&1 &
else
# shellcheck disable=SC2086  # VISION_ARGS, DEVICE_ARGS, EXTRA_ARGS and SPEC_ARGS are intentionally split into words
"$SERVER" \
  --model "$MODEL" $VISION_ARGS \
  --alias inkling-2-mini \
  --jinja --ctx-size "$CTX" --parallel 1 \
  $DEVICE_ARGS $EXTRA_ARGS --threads "$THREADS" --threads-batch "$THREADS_BATCH" --load-mode none \
  $SPEC_ARGS \
  --temp 1.0 --top-p 1.0 --top-k 0 --min-p 0.0 \
  --chat-template-kwargs "{\"reasoning_effort\":\"${EFFORT}\"}" \
  --host 127.0.0.1 --port "$PORT" \
  > server.log 2>&1 &
fi
PID=$!

cleanup() {
  if kill -0 "$PID" 2>/dev/null; then
    kill "$PID" 2>/dev/null || true
    wait "$PID" 2>/dev/null || true
    echo
    echo "Inkling 2 Mini stopped."
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

echo "Loading Inkling 2 Mini (${QUANT}, ${RUNTIME} runtime, MODE=${MODE}, ${THREADS} writing / ${THREADS_BATCH} prompt threads, lookup ${LOOKUP}, ${CTX}-token context)."
if [ "$MODE" = "handover" ]; then
  echo "Loading two copies, about $(( $(stat -f%z "$MODEL") / 1000000000 )) GB each, takes up to 10 minutes. Logs: $DIR/handover/logs"
else
  echo "Reading about $(( $(stat -f%z "$MODEL") / 1000000000 )) GB from disk takes a minute or two. Log: $DIR/server.log"
fi
until curl -sf "$URL/health" >/dev/null 2>&1; do
  if ! kill -0 "$PID" 2>/dev/null; then
    echo
    echo "The server stopped while loading. Last lines of server.log:"
    tail -n 30 server.log
    exit 1
  fi
  sleep 2
done
if [ "$MODE" = "handover" ]; then
  grep -a -E '^(Note|Warning):' server.log || true
elif grep -a -q 'superpages not available' server.log; then
  echo "Note: 2 MiB superpages were not available for some buffers, so normal pages are used there (see server.log)."
fi

echo "Model loaded. Running a short test prompt..."
RESP="$(curl -s --max-time 600 "$URL/v1/chat/completions" -H 'Content-Type: application/json' -d '{
  "model": "inkling-2-mini",
  "messages": [{"role": "user", "content": "In one sentence, what is a looped transformer?"}],
  "max_tokens": 96,
  "chat_template_kwargs": {"reasoning_effort": "none"}
}' || true)"
GEN_TPS="$(printf '%s' "$RESP" | grep -o '"predicted_per_second": *[0-9.]*' | head -1 | sed 's/.*: *//' || true)"
PROMPT_TPS="$(printf '%s' "$RESP" | grep -o '"prompt_per_second": *[0-9.]*' | head -1 | sed 's/.*: *//' || true)"
ANSWER="$(osascript -l JavaScript -e 'function run(a){try{var m=JSON.parse(a[0]).choices[0].message;return m.content||("[thinking only] "+(m.reasoning_content||""))}catch(e){return "(could not read the reply)"}}' "$RESP" 2>/dev/null || true)"
{
  echo "Smoke test - $(date)"
  echo "quant=${QUANT} runtime=${RUNTIME} mode=${MODE} superpages=${SUPERPAGES} threads=${THREADS}/${THREADS_BATCH} lookup=${LOOKUP} ctx=${CTX} effort=${EFFORT}"
  echo "generation: ${GEN_TPS:-?} tokens/s   prompt processing: ${PROMPT_TPS:-?} tokens/s"
  echo "answer: ${ANSWER}"
  echo
  echo "raw response:"
  echo "$RESP"
} > smoke-test.txt
printf '\n  Answer: %s\n  Speed: %s tokens/s generating, %s tokens/s reading the prompt (details in smoke-test.txt)\n' \
  "${ANSWER:-?}" "${GEN_TPS:-unknown}" "${PROMPT_TPS:-unknown}"

if [ "${OPEN_BROWSER:-1}" = "1" ]; then
  open "$URL" 2>/dev/null || true
fi
cat <<EOF

Inkling 2 Mini is running (${RUNTIME} runtime, MODE=${MODE}).
  Chat in your browser:  $URL
  OpenAI-compatible API: $URL/v1   (model name: inkling-2-mini)
  Default thinking effort: ${EFFORT}. Per request, send "chat_template_kwargs": {"reasoning_effort": "high"}.
Press Ctrl-C in this window to stop it.
EOF
if [ "$MODE" = "handover" ]; then
  echo "Images are not supported in this mode."
  wait "$PID" || { tail -n 10 server.log; exit 1; }
else
  wait "$PID"
fi

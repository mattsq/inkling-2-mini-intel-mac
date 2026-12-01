#!/bin/bash
# Writing speed against context depth (256 to 65,536 tokens) on the live build: run.sh's hybrid settings and model, without
# prompt lookup, the prompt disk cache or the image encoder, on its own port and log. Results: writing-speed/logs/longctx/.
# Options: BIN (server folder), KV (or KTYPE/VTYPE) cache type, SPARSE (1 default, as run.sh; 0 off), DEPTHS, LOGDIR, PORT, CTX.
# Run through the machine lock:
#   AGENT=coord ~/inkling-2-mini/hunt6/shared/run-locked.sh 6000 bash ~/inkling-2-mini/writing-speed/tools/longctx_bench.sh
set -o pipefail
P="$HOME/inkling-2-mini"
L="${LOGDIR:-$P/writing-speed/logs/longctx}"
BIN="${BIN:-$P/gpu/build/bin}"
KV="${KV:-f16}"          # K and V cache type, or KTYPE/VTYPE separately
KTYPE="${KTYPE:-$KV}"; VTYPE="${VTYPE:-$KV}"
DEPTHS="${DEPTHS:-256,4096,8192,16384,24576,32768,49152,65536}"
PORT="${PORT:-8093}"
CTX="${CTX:-69632}"
mkdir -p "$L"
cd "$P" || exit 1
QUANT="$(cat models/QUANT)"
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then echo "port $PORT is busy"; exit 1; fi

# as run.sh MODE=hybrid, RUNTIME=new, SUPERPAGES=1, SPARSE=1
export GGML_BLAS_MIN_BATCH=1000000 GGML_MACOS_QOS=1 GGML_SUPERPAGES=1
export LLAMA_GPU_OUTPUT=1 GGML_OP_OFFLOAD_MIN_BATCH=1000000 GGML_SCHED_NO_GPU_EXPAND=2 GGML_VK_MAX_NODES_PER_SUBMIT=1000
unset LLAMA_PROMPT_DISK_CACHE
SPARSE="${SPARSE:-1}"
if [ "$SPARSE" = 1 ]; then export GGML_FA_SPARSE=1; else unset GGML_FA_SPARSE; fi
echo "$(date +%H:%M:%S) starting server: $QUANT, ctx $CTX, port $PORT, cache K $KTYPE V $VTYPE, sparse $SPARSE, $BIN"
"$BIN/llama-server" --model "models/Inkling-2-Mini-${QUANT}.gguf" --alias inkling-2-mini \
  --jinja --ctx-size "$CTX" --parallel 1 --device Vulkan0 --n-gpu-layers 0 --no-host --poll 100 \
  --threads 3 --threads-batch 4 --load-mode none -ctk "$KTYPE" -ctv "$VTYPE" --temp 1.0 --top-p 1.0 --top-k 0 --min-p 0.0 \
  --host 127.0.0.1 --port "$PORT" > "$L/server.log" 2>&1 &
SPID=$!
trap 'kill $SPID 2>/dev/null; wait $SPID 2>/dev/null' EXIT

t0=$(date +%s)
until curl -sf "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; do
  kill -0 $SPID 2>/dev/null || { echo "server stopped while loading"; tail -n 30 "$L/server.log"; exit 1; }
  [ $(( $(date +%s) - t0 )) -lt 900 ] || { echo "server not ready after 900 s"; exit 1; }
  sleep 3
done
echo "$(date +%H:%M:%S) server ready after $(( $(date +%s) - t0 )) s; superpages warnings: $(grep -a -c 'superpages not available' "$L/server.log")"
python3 -I -u "$P/writing-speed/tools/longctx_bench.py" "http://127.0.0.1:$PORT" "$L/results.jsonl" --depths "$DEPTHS"
rc=$?
echo "$(date +%H:%M:%S) client exit code $rc"
exit $rc

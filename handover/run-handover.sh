#!/bin/bash
# Read long prompts on the Radeon, write on the CPU (hand-off §24.2 and §24.4). Usually started by run.sh:
#
#   MODE=handover bash ~/inkling-2-mini/run.sh            chat page and API on port 8080
#   bash ~/inkling-2-mini/handover/run-handover.sh        on its own, port 8090
#
# Starts two model servers and a small proxy, all on 127.0.0.1, and stops all three on Ctrl-C:
#   PROXY_PORT   8090   use this one, e.g. PORT=8090 bash agent-test/claude-local.sh
#   READER_PORT  8091   GPU placement, reads prompts of MIN_NEW or more new tokens
#   WRITER_PORT  8092   CPU placement, run.sh's MODE=cpu settings
#
# The writer's weights are locked in memory (WRITER_LM=mlock): with two copies loaded, macOS otherwise swaps some of
# them out while the reader works (3.3 GB in the test), and writing was about 23% slower (2.58 against 3.34 tokens/s).
#
# A server that stops making progress is cut off: after STALL_WRITE seconds (120) without a new token, or STALL_READ
# seconds (600) without progress in reading. If the reader exits, the
# writer reads everything itself; if the writer or the proxy exits, everything is stopped.
#
# Options: THREADS, THREADS_BATCH, SUPERPAGES (as in run.sh),
#          CTX (writer, default 32768), WRITER_LM (mlock), READER_CTX (16384), READER_UB (512), MIN_NEW (1500), LOOKUP (1),
#          QUANT (models/QUANT), FORCE=1 to skip the memory check, WRITER_BIN (a different llama-server for the writer).
# Text only: images and audio need --mmproj on both servers, which this prototype doesn't load.
# The saved conversation state sits in handover/slots (private to you) for a few seconds, then is deleted.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; DIR="$(cd "$HERE/.." && pwd)"; cd "$DIR"
QUANT="${QUANT:-$(cat models/QUANT)}"; MODEL="models/Inkling-2-Mini-${QUANT}.gguf"
PROXY_PORT="${PROXY_PORT:-8090}"; READER_PORT="${READER_PORT:-8091}"; WRITER_PORT="${WRITER_PORT:-8092}"
CTX="${CTX:-32768}"; READER_CTX="${READER_CTX:-16384}"; READER_UB="${READER_UB:-512}"
READER_LM="${READER_LM:-none}"; WRITER_LM="${WRITER_LM:-mlock}"; WRITER_BIN="${WRITER_BIN:-gpu/build/bin/llama-server}"; MIN_NEW="${MIN_NEW:-1500}"; LOOKUP="${LOOKUP:-1}"
CORES="$(sysctl -n hw.physicalcpu)"; THREADS="${THREADS:-$((CORES > 1 ? CORES - 1 : 1))}"; THREADS_BATCH="${THREADS_BATCH:-$CORES}"
STALL_WRITE="${STALL_WRITE:-120}"; STALL_READ="${STALL_READ:-600}"; SUPERPAGES="${SUPERPAGES:-1}"
SLOTS="$HERE/slots"; LOGS="$HERE/logs"; mkdir -p "$SLOTS" "$LOGS"; chmod 700 "$SLOTS" "$LOGS"; rm -f "$SLOTS"/handover.bin

[ -f "$MODEL" ] || { echo "Model not found: $MODEL"; exit 1; }
for p in "$PROXY_PORT" "$READER_PORT" "$WRITER_PORT"; do
  if lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then echo "Port $p is already in use."; exit 1; fi
done
if pgrep -f 'llama-server .*--model' >/dev/null 2>&1 && [ "${FORCE:-0}" != 1 ]; then
  echo "Another model server is already running; a third copy won't fit in memory. Stop it first (FORCE=1 to ignore)."; exit 1
fi
# two copies of the model need about 30 GB
avail=$(vm_stat | awk '/Pages (free|inactive|speculative|purgeable)/ {gsub(/\./,"",$NF); n+=$NF} END {print int(n*4096/1073741824)}')
if [ "$avail" -lt 30 ] && [ "${FORCE:-0}" != 1 ]; then
  echo "Only about ${avail} GB of memory is available; two copies of the model need about 30. FORCE=1 starts anyway."; exit 1
fi

unset GGML_OP_OFFLOAD_MIN_BATCH GGML_SCHED_NO_GPU_EXPAND LLAMA_GPU_OUTPUT LLAMA_GPU_LAYER_RANGE GGML_VK_MAX_NODES_PER_SUBMIT
export GGML_BLAS_MIN_BATCH=1000000 GGML_MACOS_QOS=1
if [ "$SUPERPAGES" = 1 ]; then export GGML_SUPERPAGES=1; else unset GGML_SUPERPAGES; fi
COMMON=(--model "$MODEL" --alias inkling-2-mini --jinja --parallel 1 --poll 100 -fa on --fit off --host 127.0.0.1
        --slot-save-path "$SLOTS/" --temp 1.0 --top-p 1.0 --top-k 0 --min-p 0.0
        --chat-template-kwargs "{\"reasoning_effort\":\"${EFFORT:-low}\"}")
SPEC=(); [ "$LOOKUP" = 1 ] && SPEC=(--spec-type ngram-simple --spec-ngram-simple-size-n 8 --spec-ngram-simple-size-m 16 --spec-draft-n-max 16)

PIDS=()
cleanup() { for p in ${PIDS[@]+"${PIDS[@]}"}; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; rm -f "$SLOTS"/handover.bin; echo "Stopped."; }
trap cleanup EXIT; trap 'exit 130' INT TERM
wait_for() { # name pid port
  until curl -sf "http://127.0.0.1:$3/health" >/dev/null 2>&1; do
    kill -0 "$2" 2>/dev/null || { echo "The $1 stopped while loading:"; tail -n 15 "$LOGS/$1.log"; exit 1; }
    sleep 2
  done; echo "The $1 is ready."
}
echo "Loading the writer (CPU), then the reader (GPU). Each reads 14 GB from disk; up to 5 minutes each."
"$WRITER_BIN" "${COMMON[@]}" --load-mode "$WRITER_LM" --ctx-size "$CTX" --device none --n-gpu-layers 0 \
  --threads "$THREADS" --threads-batch "$THREADS_BATCH" --cache-ram 4096 ${SPEC[@]+"${SPEC[@]}"} --port "$WRITER_PORT" > "$LOGS/writer.log" 2>&1 &
PIDS+=($!); wait_for writer $! "$WRITER_PORT"
if grep -aq 'superpages not available' "$LOGS/writer.log"; then echo "Note: no 2 MiB pages for the writer this time (memory is fragmented); it writes a little slower."; fi
if grep -aqi 'failed to mlock' "$LOGS/writer.log"; then echo "Warning: the writer's memory could not be locked; macOS may swap it out while the reader works, which makes writing much slower."; fi
gpu/build/bin/llama-server "${COMMON[@]}" --load-mode "$READER_LM" --ctx-size "$READER_CTX" -ngl 99 -ncmoe 99 -ub "$READER_UB" \
  --threads "$CORES" --threads-batch "$CORES" --cache-ram 0 --ctx-checkpoints 3 --port "$READER_PORT" > "$LOGS/reader.log" 2>&1 &
PIDS+=($!); wait_for reader $! "$READER_PORT"
python3 -I "$HERE/proxy.py" --listen "$PROXY_PORT" --reader "$READER_PORT" --writer "$WRITER_PORT" --slots "$SLOTS" \
  --min-new "$MIN_NEW" --reader-ctx "$READER_CTX" --stall-write "$STALL_WRITE" --stall-read "$STALL_READ" >> "$LOGS/proxy.log" 2>&1 &
PIDS+=($!); sleep 1
kill -0 "${PIDS[2]}" 2>/dev/null || { echo "The proxy stopped:"; tail -n 5 "$LOGS/proxy.log"; exit 1; }
echo "Ready on http://127.0.0.1:$PROXY_PORT (prompts of $MIN_NEW+ new tokens are read on the GPU). Log: $LOGS/proxy.log. Ctrl-C stops everything."
READER_GONE=0
while :; do
  for i in 0 1 2; do
    if ! kill -0 "${PIDS[$i]}" 2>/dev/null; then
      if [ "$i" = 1 ]; then
        [ "$READER_GONE" = 1 ] || echo "Warning: the reader stopped; the writer now reads long prompts itself (slower). See $LOGS/reader.log"
        READER_GONE=1; continue
      fi
      n=(writer reader proxy); echo "The ${n[$i]} stopped unexpectedly. Last lines of $LOGS/${n[$i]}.log:"; tail -n 8 "$LOGS/${n[$i]}.log"
      exit 1
    fi
  done
  sleep 5 & wait $! || true
done

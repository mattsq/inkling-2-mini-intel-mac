#!/bin/bash
# Does prompt lookup still pay when an edit comes back as a JSON tool call (llama.cpp issue #33299)? The live build gpu/build in the
# live hybrid settings and drafting flags, on port 8097, temperature 0, reasoning none, Claude Code's /v1/messages format.
# Small file (edit_src.py): plain reply, Write with a raw Read result, Write with a numbered (cat -n) Read result, Edit.
# Long file (long_edit_src.py): Write with a numbered Read result; compare it with the plain long edit (4416/5259 drafts accepted,
# 14.28 t/s, 29 Nov 23:05, same code). Nothing in gpu/ is changed. B=bin dir (default gpu/build/bin), TAG=log folder, LONG_PLAIN=1 adds the
# plain long edit, SMALL=0 skips the small file, EFFORT=reasoning effort (default none), TEMP=temperature (default 0); the server
# inherits LLAMA_SPEC_JSON_LOOKUP.
cd ~/inkling-2-mini
L=$PWD/writing-speed/logs/${TAG:-toolcall-draft}; mkdir -p $L; B=${B:-$PWD/gpu/build/bin}
M=models/Inkling-2-Mini-UD-Q4_K_XL-lean-q4_k-im.gguf; LK=$PWD/hunt6/shared/run-locked.sh; export AGENT=coord
hyb() { export GGML_BLAS_MIN_BATCH=1000000 GGML_MACOS_QOS=1 GGML_SUPERPAGES=1 LLAMA_GPU_OUTPUT=1 GGML_OP_OFFLOAD_MIN_BATCH=1000000 \
  GGML_SCHED_NO_GPU_EXPAND=2 GGML_VK_MAX_NODES_PER_SUBMIT=1000; unset LLAMA_GPU_LAYER_RANGE; }
free8097() { for i in 1 2 3 4 5 6 7 8 9 10; do p=$(lsof -nP -t -iTCP:8097 -sTCP:LISTEN 2>/dev/null); [ -z "$p" ] && return 0; [ $i -gt 5 ] && kill -9 $p 2>/dev/null || kill $p 2>/dev/null; sleep 2; done; echo "port 8097 still busy"; exit 1; }
run() { local secs=$1 name=$2; shift 2
  hyb; free8097
  $LK $secs perl gpu/fa-ref/run.pl $B $((secs - 10)) $B/llama-server --model $M --alias inkling-2-mini --jinja --ctx-size 32768 --parallel 1 \
    --device Vulkan0 --n-gpu-layers 0 --no-host --poll 100 --threads 3 --threads-batch 4 --load-mode none \
    --spec-type ngram-simple --spec-ngram-simple-size-n 8 --spec-ngram-simple-size-m 16 --spec-draft-n-max 16 \
    --chat-template-kwargs "{\"reasoning_effort\":\"${EFFORT:-none}\"}" \
    --temp 1.0 --top-p 1.0 --top-k 0 --min-p 0.0 --host 127.0.0.1 --port 8097 > $L/server-$name.log 2>&1 &
  local S=$! up=0
  for i in $(seq 1 200); do curl -s -m 2 http://127.0.0.1:8097/health 2>/dev/null | grep -q ok && { up=1; break; }; sleep 2; done
  if [ $up = 1 ]; then echo "== $name $(date +%H:%M:%S)"; perl gpu/fa-ref/run.pl - $((secs - 60)) python3 writing-speed/tools/toolcall_draft.py $L/server-$name.log "$@"
  else echo "$name: server did not come up"; tail -5 $L/server-$name.log; fi
  kill $(lsof -nP -t -iTCP:8097 -sTCP:LISTEN 2>/dev/null) 2>/dev/null; wait $S 2>/dev/null; free8097; }
[ "${SMALL:-1}" = 1 ] && run 1500 small plain-S write-raw-S write-num-S edit-num-S
run 2400 long write-num-L
[ "${LONG_PLAIN:-0}" = 1 ] && run 1500 longplain plain-L
echo "done $(date +%H:%M:%S)"

#!/bin/bash
# Optional experiment: a "lean" copy of Inkling 2 Mini that reads about 14% fewer bytes per token.
#
#   bash ~/inkling-2-mini/lean/lean-model.sh              attention and output head in Q6_K (default)
#   ATTN=q5_k bash ~/inkling-2-mini/lean/lean-model.sh    smaller still, a little less accurate
#   ATTN=q4_k IMATRIX=path/to/imatrix.gguf bash ~/inkling-2-mini/lean/lean-model.sh
#        the model run.sh uses by default (README, "The model"): Q4_K attention and head with an importance matrix,
#        and the layer 20-23 experts in Q4_K (gate+up) and IQ4_NL (down); writes ...-lean-q4_k-im.gguf (about 15 GB)
#
# What changes: the attention projections and the output head go from Q8_0 to $ATTN, and the loop
# gate matrices from F32 to F16. The NVFP4 experts and everything else are copied unchanged.
# Writes models/Inkling-2-Mini-UD-Q4_K_XL-lean-$ATTN.gguf (about 16.5 GB), then compares its outputs
# with the original model (KL divergence) and benchmarks both. Your current model is not touched.
set -euo pipefail

LEAN_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$LEAN_DIR/.." && pwd)"
cd "$LEAN_DIR"

ATTN="${ATTN:-q6_k}"
IMATRIX="${IMATRIX:-}"
case "$ATTN" in q6_k|q5_k|q4_k) ;; *) echo "ATTN must be q6_k, q5_k or q4_k"; exit 1 ;; esac
THREADS="$(sysctl -n hw.physicalcpu)"
SRC="$ROOT/models/Inkling-2-Mini-UD-Q4_K_XL.gguf"
TAG="$ATTN"
if [ -n "$IMATRIX" ]; then
  [ "$ATTN" = "q4_k" ] || { echo "IMATRIX is set up for ATTN=q4_k only"; exit 1; }
  [ -f "$IMATRIX" ] || { echo "IMATRIX file not found: $IMATRIX"; exit 1; }
  TAG="q4_k-im"
fi
OUT="$ROOT/models/Inkling-2-Mini-UD-Q4_K_XL-lean-$TAG.gguf"
REPORT="$LEAN_DIR/lean-report-$TAG.txt"
RT="$ROOT/runtime"
BENCH="$RT/llama-bench"
[ -x "$ROOT/gpu/build/bin/llama-bench" ] && BENCH="$ROOT/gpu/build/bin/llama-bench"

: > "$REPORT"
say()  { printf '\n==> %s\n' "$*" | tee -a "$REPORT"; }
note() { printf '%s\n' "$*" | tee -a "$REPORT"; }
die()  { printf '\nERROR: %s\n' "$*" | tee -a "$REPORT" >&2; exit 1; }
server_running() {
  lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1 || pgrep -f 'llama-server --model' >/dev/null 2>&1
}

note "Lean model experiment ($TAG) - $(date)"
[ -f "$SRC" ] || die "original model not found at $SRC"
[ -x "$RT/llama-quantize" ] && [ -x "$RT/llama-perplexity" ] || die "runtime tools missing in $RT (run ../setup.sh first)"
if server_running; then
  say "The model is running. Stop it now: press Ctrl-C in its Terminal window. Waiting..."
  while server_running; do sleep 3; done
fi

# ---------------------------------------------------------------- 1. make the lean copy
say "Writing the lean copy (a few minutes; most of it is copying the experts)"
if [ ! -s "$OUT" ]; then
  avail=$(( $(df -k "$ROOT/models" | awk 'NR==2 {print $4}') * 1024 ))
  [ "$avail" -ge 19000000000 ] || die "need about 19 GB free in $ROOT/models"
  QARGS=()
  if [ -n "$IMATRIX" ]; then
    QARGS=(--imatrix "$IMATRIX")
  else
    sed "s/=q6_k\$/=$ATTN/" lean-types.txt > "lean-types-$ATTN.txt"
  fi
  "$RT/llama-quantize" --allow-requantize ${QARGS[@]+"${QARGS[@]}"} --tensor-type-file "lean-types-$TAG.txt" \
      --output-tensor-type "$ATTN" --token-embedding-type q8_0 \
      "$SRC" "$OUT.part" Q8_0 "$THREADS" > "quantize-$TAG.log" 2>&1 \
    || { tail -n 20 "quantize-$TAG.log" | tee -a "$REPORT"; rm -f "$OUT.part"; die "quantize failed (see quantize-$TAG.log)"; }
  mv "$OUT.part" "$OUT"
fi
grep -a -E 'model size|quant size' "quantize-$TAG.log" 2>/dev/null | sed 's/^/  /' | tee -a "$REPORT" || true
note "  file: $OUT ($(( $(stat -f%z "$OUT") / 1000000 )) MB)"

# ---------------------------------------------------------------- 2. accuracy against the original
say "Comparing the lean copy with the original model (KL divergence over 1,024 tokens, original CPU runtime)"
PPL_ARGS="-f $LEAN_DIR/kld-text.txt -c 512 --chunks 2 -t $THREADS --fit off"
BASE="$ROOT/gpu/kld-base.bin"
if [ ! -s "$BASE" ] || ! cmp -s "$LEAN_DIR/kld-text.txt" "$ROOT/gpu/src/README.md" 2>/dev/null; then
  BASE="$LEAN_DIR/kld-base.bin"
  if [ ! -s "$BASE" ]; then
    note "  reference run with the original model (3-8 minutes)"
    # shellcheck disable=SC2086
    "$RT/llama-perplexity" -m "$SRC" $PPL_ARGS --kl-divergence-base "$BASE" > ppl-reference.log 2>&1 \
      || { tail -n 20 ppl-reference.log | tee -a "$REPORT"; die "reference run failed (see ppl-reference.log)"; }
  fi
fi
# shellcheck disable=SC2086
"$RT/llama-perplexity" -m "$OUT" $PPL_ARGS --kl-divergence-base "$BASE" --kl-divergence > "ppl-lean-$TAG.log" 2>&1 \
  || { tail -n 20 "ppl-lean-$TAG.log" | tee -a "$REPORT"; die "lean run failed (see ppl-lean-$TAG.log)"; }
grep -a -E 'Mean +KLD|Same top p|99\.0% +KLD|Maximum KLD' "ppl-lean-$TAG.log" | sed 's/^/    /' | tee -a "$REPORT" || true
note "  (for scale: Unsloth reports mean KLD 0.0107 for the original UD-Q4_K_XL against its 8-bit reference)"

# ---------------------------------------------------------------- 3. speed
say "Benchmark on the CPU with $BENCH (tg = writing 32 tokens, pp = reading 256; tokens per second)"
for m in "$SRC" "$OUT"; do
  note "  $(basename "$m"):"
  "$BENCH" -m "$m" -t "$THREADS" -r 2 -p 256 -n 32 -dev none -ngl 0 2>/dev/null | grep '^|' | tee -a "$REPORT" \
    || "$BENCH" -m "$m" -t "$THREADS" -r 2 -p 256 -n 32 2>/dev/null | grep '^|' | tee -a "$REPORT" || note "    failed"
done

say "Finished. Report: $REPORT"
note "The lean copy is not used until run.sh is pointed at it: echo UD-Q4_K_XL-lean-$TAG > $ROOT/models/QUANT"

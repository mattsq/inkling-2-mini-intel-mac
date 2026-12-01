#!/bin/bash
# usage: bash $HOME/inkling-2-mini/hunt6/shared/repeat-check.sh [BATCH THREADS]     (from your folder; default 1 token, 3 threads)
# Is your build repeatable run to run? One token at a time over 512 tokens, twice; the second run is compared with the first.
# Pass: mean KLD <= 0.000001 and 100% same top token (identical runs give 0.000000, max about 0.00005 from rounding in the tool).
# Round 4's first fused block failed this (0.0017) because threads added experts in a timing-dependent order.
. $HOME/inkling-2-mini/hunt6/shared/common.sh; cpu
BT=${1:-1}; TH=${2:-3}; P=(-m $M -f $S/kld-text.txt -c 512 -b $BT -ub $BT --chunks 1 -t $TH -lm none -dev none -ngl 0)
$LK 600 $F/build/bin/llama-perplexity "${P[@]}" --kl-divergence-base $F/logs/repeat-base-b$BT.bin > $F/logs/repeat-a-b$BT.log 2>&1 || { echo "repeat: first run failed (logs/repeat-a-b$BT.log)"; exit 1; }
$LK 600 $F/build/bin/llama-perplexity "${P[@]}" --kl-divergence-base $F/logs/repeat-base-b$BT.bin --kl-divergence > $F/logs/repeat-b-b$BT.log 2>&1
rc=$?; kld=$(grep -aE "Mean +KLD:" $F/logs/repeat-b-b$BT.log | head -1 | awk '{print $3}'); top=$(grep -aE "Same top p:" $F/logs/repeat-b-b$BT.log | head -1 | awk '{print $4}'); rm -f $F/logs/repeat-base-b$BT.bin
ok=FAIL; [ $rc = 0 ] && [ -n "$kld" ] && awk -v k="$kld" -v t="$top" 'BEGIN { exit !(k <= 0.000001 && t >= 100) }' && ok=pass
echo "repeat (batch $BT, $TH threads): mean KLD $kld, same top token $top % -> $ok"; [ $ok = pass ]

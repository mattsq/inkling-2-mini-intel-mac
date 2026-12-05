#!/bin/bash
# usage: bash $HOME/inkling-2-mini/hunt6/shared/exact-check.sh batch|prompt|all [CONTROL_BIN]     (from your folder; CPU, 4 threads)
# Does your build/bin give the same output as the control (default: integration/bin) at batch sizes that are not a multiple of 4?
#   batch:  llama-perplexity -b 7 -ub 7 and -b 13 -ub 13 (the 2-17-token draft paths)
#   prompt: -b 512 -ub 89 (prompt batches of 89 tokens, the last one 67)
# Base from the control, then yours against it (-c 512, 1 chunk, kld-text.txt). Same output: |mean KLD| <= 0.000005 and maximum
# KLD <= 0.0001. The base file stores logits in 16 bits, so identical builds still show a maximum of about 0.00002-0.00004; round
# 14's tail-order bug (fixed) gave mean 0.0001-0.0002 and maximum 0.003-0.018 at -ub 41/85/89/90 while every other gate passed.
. $HOME/inkling-2-mini/hunt6/shared/common.sh; cpu; mode=${1:-}; CB=${2:-$I/bin}
fail=0
one() { local ub=$1 b=$2 rc mean mx ok
  local P=(-m $M -f $S/kld-text.txt -c 512 -b $b -ub $ub --chunks 1 -t 4 -lm none -dev none -ngl 0) base=$F/logs/exact-base-$ub.bin
  rm -f $base
  $LK 600 perl $S/run.pl $CB 590 $CB/llama-perplexity "${P[@]}" --kl-divergence-base $base > $F/logs/exact-base-$ub.log 2>&1
  $LK 600 $F/build/bin/llama-perplexity "${P[@]}" --kl-divergence-base $base --kl-divergence > $F/logs/exact-$ub.log 2>&1; rc=$?
  mean=$(grep -aE "Mean +KLD:" $F/logs/exact-$ub.log | head -1 | awk '{print $3}')
  mx=$(grep -aE "Maximum KLD:" $F/logs/exact-$ub.log | head -1 | awk '{print $3}')
  rm -f $base; ok=FAIL
  [ $rc = 0 ] && [ -n "$mean" ] && [ -n "$mx" ] && awk -v k="$mean" -v x="$mx" 'BEGIN { exit !(k <= 0.000005 && k >= -0.000005 && x <= 0.0001) }' && ok=pass
  [ $ok = pass ] || fail=1
  echo "exact ub $ub (same as control): exit $rc, mean KLD $mean, max KLD $mx -> $ok"; }
case $mode in batch|all) one 7 7; one 13 13 ;; esac
case $mode in prompt|all) one 89 512 ;; esac
case $mode in batch|prompt|all) ;; *) echo "usage: exact-check.sh batch|prompt|all [CONTROL_BIN]"; exit 2 ;; esac
exit $fail

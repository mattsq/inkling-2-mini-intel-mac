#!/bin/bash
# usage: bash $HOME/inkling-2-mini/hunt6/shared/kld-check.sh one|small|batch|all     (from your folder; your build/bin, forced onto the CPU)
# Against the shared reference bases. Pass: mean KLD <= 0.003 and same top token >= 98.5%.
# The live build: b1 0.001144 / 99.511%, b4 0.001203 / 99.413%, b16 0.001664 / 99.218%, b512 0.000613 / 99.020%.
. $HOME/inkling-2-mini/hunt6/shared/common.sh; cpu; mode=${1:-}
fail=0
check() { local name=$1 secs=$2; shift 2
  $LK $secs $F/build/bin/llama-perplexity -m $M -f $S/kld-text.txt -lm none -dev none -ngl 0 "$@" --kl-divergence-base $S/kld-base-$name.bin --kl-divergence > $F/logs/kld-$name.log 2>&1
  local rc=$? kld top; kld=$(grep -aE "Mean +KLD:" $F/logs/kld-$name.log | head -1 | awk '{print $3}'); top=$(grep -aE "Same top p:" $F/logs/kld-$name.log | head -1 | awk '{print $4}')
  local ok=FAIL; [ $rc = 0 ] && [ -n "$kld" ] && [ -n "$top" ] && awk -v k="$kld" -v t="$top" 'BEGIN { exit !(k <= 0.003 && t >= 98.5) }' && ok=pass
  [ $ok = pass ] || fail=1; echo "kld $name: exit $rc, mean KLD $kld, same top token $top % -> $ok"; }
case $mode in one|all) check b1 900 -c 2048 -b 1 -ub 1 --chunks 1 -t 3 ;; esac
case $mode in small|all) check b4 600 -c 2048 -b 4 -ub 4 --chunks 1 -t 4; check b16 600 -c 2048 -b 16 -ub 16 --chunks 1 -t 4 ;; esac
case $mode in batch|all) check b512 600 -c 512 --chunks 2 -t 4 ;; esac
case $mode in one|small|batch|all) ;; *) echo "usage: kld-check.sh one|small|batch|all"; exit 2 ;; esac
exit $fail

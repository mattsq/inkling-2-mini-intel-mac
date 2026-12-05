#!/bin/bash
# usage: bash $HOME/inkling-2-mini/hunt6/shared/judge.sh NAME OPS [--batch] [--depth N]     (from your folder)
#   NAME   a label (logs/judge-NAME.txt)
#   OPS    comma list for test-backend-ops on the CPU backend (MUL_MAT, MUL_MAT_ID, FLASH_ATTN_EXT, ...), or none
#   --batch     the change can reach batches of 2-17 tokens (drafts) or prompts: adds kld small, the undo check, the repeat check at
#               batch 4 (4 threads), kld batch (prompts share these paths), exact-check batch (same output as the control at
#               batches of 7 and 13) and 6 rounds of pp2/pp4/pp8/pp16 -r 15 at 4 threads
#   --depth N   also pp2/pp4/pp7 at context depth N (-r 3, 2 rounds; slow: each repetition first reads N tokens)
#   --prompt    the change can reach prompt batches: adds kld batch, exact-check prompt and 4 rounds of pp512 -r 2 at 4 threads
#   --ppdepth N prompt reading at context depth N (implies --prompt): 2 alternating rounds of pp512 -r 5 at 4 threads after N tokens
#               (each run reads the N tokens once, then restores them for each repetition: about 6 minutes at N=8192, 11 at N=16384)
#   --tgdepth N one-token writing at context depth N: 2 alternating rounds of tg32 -r 5 at 3 threads at depth N (llama-bench reads the
#               N tokens once per run, then restores them for each repetition; about 10 minutes per run at N=16384)
# Every step goes through the fair machine lock. Steps: scope and base checks, build, op tests, 4 alternating rounds of tg64 -r 5
# with everything on the CPU for agents, hybrid for coord (3 threads; control = the integration binaries), kld one, the repeat check, then the batch steps.
# The verdict line is also posted to the board as a RESULT. Keep a change only if: every gate passes, and the candidate is faster
# in every round (or by more than the round-to-round spread) on the path it targets, and not slower elsewhere.
. $HOME/inkling-2-mini/hunt6/shared/common.sh
N=${1:?name}; OPS=${2:?ops or none}; shift 2; BATCH=0; DEPTH=0; PROMPT=0; TGDEPTH=0; PPDEPTH=0
while [ $# -gt 0 ]; do case $1 in --batch) BATCH=1 ;; --prompt) PROMPT=1 ;; --depth) DEPTH=$2; shift ;; --tgdepth) TGDEPTH=$2; shift ;; --ppdepth) PPDEPTH=$2; PROMPT=1; shift ;; *) echo "unknown option $1"; exit 2 ;; esac; shift; done
LOG=$F/logs/judge-$N.txt; exec > >(tee $LOG) 2>&1
echo "judge $N, $(date +%H:%M), agent $AGENT, base $(git -C $I/src rev-parse --short HEAD), head $(git -C $F/src rev-parse --short HEAD), uncommitted: $(git -C $F/src diff --stat HEAD | tail -1)"
check_scope || exit 2; check_base || exit 2
CB=$F/control-bin; rm -rf $CB; cp -a $I/bin $CB   # a private copy, so a baseline refresh can't change the control mid-run
$LK 1200 bash $S/build.sh $F || { post RESULT "$N: build failed"; exit 1; }
gates=pass
if [ "$OPS" != none ]; then for o in ${OPS//,/ }; do cpu
  $LK 1200 $F/build/bin/test-backend-ops test -b CPU -o $o > $F/logs/judge-$N-test-$o.log 2>&1; rc=$?
  r=$(grep -aE 'tests passed' $F/logs/judge-$N-test-$o.log | tail -1 | sed 's/^ *//'); echo "test $o exit $rc: $r"; [ $rc = 0 ] || gates=FAIL; done; fi
runenv; W=(-m $M -fa 1 --poll 100 -lm none "${RUNDEV[@]}" -t 3 -p 0 -n 64 -r 5 -o json)
wins=0; tot=0; chs=""
for r in 1 2 3 4; do o="base new"; [ $((r % 2)) = 0 ] && o="new base"; for w in $o; do
  if [ $w = base ]; then $LK 600 perl $S/run.pl $CB 590 $CB/llama-bench "${W[@]}" > $F/logs/judge-$N-tg-base-$r.json 2>/dev/null
  else $LK 600 $F/build/bin/llama-bench "${W[@]}" > $F/logs/judge-$N-tg-new-$r.json 2>/dev/null; fi; done
  b=$(med $F/logs/judge-$N-tg-base-$r.json); n=$(med $F/logs/judge-$N-tg-new-$r.json)
  ch=$(python3 -c "import sys; b=float(sys.argv[1]); n=float(sys.argv[2]); print('%+.2f' % (100*(n/b-1)))" "$(echo $b | awk '{print $2}')" "$(echo $n | awk '{print $2}')" 2>/dev/null || echo nan)
  echo "writing round $r: control $b | yours $n | $ch%"; chs="$chs $ch"; case $ch in +*) [ "$ch" != "+0.00" ] && wins=$((wins + 1)) ;; esac; done
mean=$(echo $chs | awk '{s=0; for (i=1;i<=NF;i++) s+=$i; printf "%+.2f", s/NF}')
echo "writing: faster in $wins of 4 rounds, mean $mean% (rounds:$chs)"
k=$(bash $S/kld-check.sh one); echo "$k"; case "$k" in *"-> pass"*) ;; *) gates=FAIL ;; esac
rp=$(bash $S/repeat-check.sh); echo "$rp"; case "$rp" in *"-> pass"*) ;; *) gates=FAIL ;; esac
bsum=""
if [ $BATCH = 1 ]; then
  ks=$(bash $S/kld-check.sh small); echo "$ks"; case "$ks" in *FAIL*) gates=FAIL ;; esac
  [ $PROMPT = 1 ] || { kb=$(bash $S/kld-check.sh batch); echo "$kb"; case "$kb" in *FAIL*) gates=FAIL ;; esac; }   # prompts share the multi-token paths (round 7)
  u=$(bash $S/undo-check.sh); echo "$u"; case "$u" in *"-> pass"*) ;; *) gates=FAIL ;; esac
  r4=$(bash $S/repeat-check.sh 4 4); echo "$r4"; case "$r4" in *"-> pass"*) ;; *) gates=FAIL ;; esac
  ex=$(bash $S/exact-check.sh batch $CB); echo "$ex"; case "$ex" in *FAIL*) gates=FAIL ;; esac   # uneven batches (round 15)
  runenv; B=(-m $M -fa 1 --poll 100 -lm none "${RUNDEV[@]}" -t 4 -p 2,4,8,16 -n 0 -r 15 -o json)
  for r in 1 2 3 4 5 6; do o="base new"; [ $((r % 2)) = 0 ] && o="new base"; for w in $o; do
    if [ $w = base ]; then $LK 900 perl $S/run.pl $CB 890 $CB/llama-bench "${B[@]}" > $F/logs/judge-$N-pp-base-$r.json 2>/dev/null
    else $LK 900 $F/build/bin/llama-bench "${B[@]}" > $F/logs/judge-$N-pp-new-$r.json 2>/dev/null; fi; done
    echo "drafts round $r: control $(med $F/logs/judge-$N-pp-base-$r.json) | yours $(med $F/logs/judge-$N-pp-new-$r.json)"; done
  bsum=$(python3 - "$F/logs/judge-$N-pp" <<'PY'
import json, sys
p = sys.argv[1]; res = {}
def m(f):
    try: return {('pp%d' % t['n_prompt']): sorted(t['samples_ts'])[len(t['samples_ts']) // 2] for t in json.load(open(f))}
    except Exception: return {}
for r in range(1, 7):
    b, n = m(f"{p}-base-{r}.json"), m(f"{p}-new-{r}.json")
    for k in b:
        if k in n: res.setdefault(k, []).append(100 * (n[k] / b[k] - 1))
print("drafts: " + ", ".join(f"{k} {sum(c > 0 for c in v)}/{len(v)} mean {sum(v) / len(v):+.1f}%" for k, v in res.items()))
PY
); echo "$bsum"
  if [ "$DEPTH" -gt 0 ]; then D=(-m $M -fa 1 --poll 100 -lm none "${RUNDEV[@]}" -t 4 -p 2,4,7 -n 0 -d $DEPTH -r 3 -o json)
    for r in 1 2; do o="base new"; [ $r = 2 ] && o="new base"; for w in $o; do
      if [ $w = base ]; then $LK 1200 perl $S/run.pl $CB 1190 $CB/llama-bench "${D[@]}" > $F/logs/judge-$N-d-base-$r.json 2>/dev/null
      else $LK 1200 $F/build/bin/llama-bench "${D[@]}" > $F/logs/judge-$N-d-new-$r.json 2>/dev/null; fi; done
      echo "depth $DEPTH round $r: control $(med $F/logs/judge-$N-d-base-$r.json) | yours $(med $F/logs/judge-$N-d-new-$r.json)"; done; fi
fi
tdsum=""
if [ "$TGDEPTH" -gt 0 ]; then
  runenv; TD=(-m $M -fa 1 --poll 100 -lm none "${RUNDEV[@]}" -t 3 -p 0 -n 32 -d $TGDEPTH -r 5 -o json); tch=""
  for r in 1 2; do o="base new"; [ $r = 2 ] && o="new base"; for w in $o; do
    if [ $w = base ]; then $LK 1200 perl $S/run.pl $CB 1190 $CB/llama-bench "${TD[@]}" > $F/logs/judge-$N-td-base-$r.json 2>/dev/null
    else $LK 1200 $F/build/bin/llama-bench "${TD[@]}" > $F/logs/judge-$N-td-new-$r.json 2>/dev/null; fi; done
    b=$(med $F/logs/judge-$N-td-base-$r.json); n=$(med $F/logs/judge-$N-td-new-$r.json)
    ch=$(python3 -c "import sys; print('%+.2f' % (100*(float(sys.argv[2])/float(sys.argv[1])-1)))" "$(echo $b | awk '{print $2}')" "$(echo $n | awk '{print $2}')" 2>/dev/null || echo nan)
    echo "writing at depth $TGDEPTH round $r: control $b | yours $n | $ch%"; tch="$tch $ch"; done
  tdsum="tg32@d$TGDEPTH $(echo $tch | awk '{w=0; s=0; for (i=1;i<=NF;i++) {s+=$i; if ($i+0 > 0) w++} printf "%d/%d mean %+.1f%%", w, NF, s/NF}')"; echo "writing at depth: $tdsum"
fi
psum=""
if [ $PROMPT = 1 ]; then
  kb=$(bash $S/kld-check.sh batch); echo "$kb"; case "$kb" in *FAIL*) gates=FAIL ;; esac
  ex=$(bash $S/exact-check.sh prompt $CB); echo "$ex"; case "$ex" in *FAIL*) gates=FAIL ;; esac   # uneven prompt batches (round 15)
  runenv; Q=(-m $M -fa 1 --poll 100 -lm none "${RUNDEV[@]}" -t 4 -p 512 -n 0 -r 2 -o json); pch=""
  for r in 1 2 3 4; do o="base new"; [ $((r % 2)) = 0 ] && o="new base"; for w in $o; do
    if [ $w = base ]; then $LK 900 perl $S/run.pl $CB 890 $CB/llama-bench "${Q[@]}" > $F/logs/judge-$N-p512-base-$r.json 2>/dev/null
    else $LK 900 $F/build/bin/llama-bench "${Q[@]}" > $F/logs/judge-$N-p512-new-$r.json 2>/dev/null; fi; done
    b=$(med $F/logs/judge-$N-p512-base-$r.json); n=$(med $F/logs/judge-$N-p512-new-$r.json)
    ch=$(python3 -c "import sys; print('%+.2f' % (100*(float(sys.argv[2])/float(sys.argv[1])-1)))" "$(echo $b | awk '{print $2}')" "$(echo $n | awk '{print $2}')" 2>/dev/null || echo nan)
    echo "prompt round $r: control $b | yours $n | $ch%"; pch="$pch $ch"; done
  psum="pp512 $(echo $pch | awk '{w=0; s=0; for (i=1;i<=NF;i++) {s+=$i; if ($i+0 > 0) w++} printf "%d/%d mean %+.1f%%", w, NF, s/NF}')"; echo "prompts: $psum"
fi
qsum=""
if [ "$PPDEPTH" -gt 0 ]; then
  runenv; PD=(-m $M -fa 1 --poll 100 -lm none "${RUNDEV[@]}" -t 4 -p 512 -n 0 -d $PPDEPTH -r 5 -o json); qch=""
  for r in 1 2; do o="base new"; [ $r = 2 ] && o="new base"; for w in $o; do
    if [ $w = base ]; then $LK 1700 perl $S/run.pl $CB 1690 $CB/llama-bench "${PD[@]}" > $F/logs/judge-$N-pd-base-$r.json 2>/dev/null
    else $LK 1700 $F/build/bin/llama-bench "${PD[@]}" > $F/logs/judge-$N-pd-new-$r.json 2>/dev/null; fi; done
    b=$(med $F/logs/judge-$N-pd-base-$r.json); n=$(med $F/logs/judge-$N-pd-new-$r.json)
    ch=$(python3 -c "import sys; print('%+.2f' % (100*(float(sys.argv[2])/float(sys.argv[1])-1)))" "$(echo $b | awk '{print $2}')" "$(echo $n | awk '{print $2}')" 2>/dev/null || echo nan)
    echo "prompt at depth $PPDEPTH round $r: control $b | yours $n | $ch%"; qch="$qch $ch"; done
  qsum="pp512@d$PPDEPTH $(echo $qch | awk '{w=0; s=0; for (i=1;i<=NF;i++) {s+=$i; if ($i+0 > 0) w++} printf "%d/%d mean %+.1f%%", w, NF, s/NF}')"; echo "prompts at depth: $qsum"
fi
v="$N: gates $gates; writing $wins/4 mean $mean%"; [ -n "$tdsum" ] && v="$v; $tdsum"; [ -n "$psum" ] && v="$v; $psum"; [ -n "$qsum" ] && v="$v; $qsum"; [ -n "$bsum" ] && v="$v; $bsum"; v="$v (log hunt6/$AGENT/logs/judge-$N.txt)"
echo "verdict: $v"; post RESULT "$v"

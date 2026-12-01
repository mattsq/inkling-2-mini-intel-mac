#!/bin/bash
# usage: bash $HOME/inkling-2-mini/hunt6/shared/screen.sh [--batch]     (from your folder; about 4 min, 6 with --batch)
# A quick first look before spending a judge: build, then one round of control (the integration binaries) and candidate.
# Writing tg32 -r 3, everything on the CPU for agents (3 threads); with --batch also pp4 and pp8 -r 5 (4 threads). Noisy: a screen
# only says "worth judging" (better than about +1%) or "not"; it is never a result.
. $HOME/inkling-2-mini/hunt6/shared/common.sh; BATCH=0; [ "${1:-}" = --batch ] && BATCH=1
check_scope || exit 2; check_base || exit 2
CB=$F/control-bin; rm -rf $CB; cp -a $I/bin $CB   # a private copy, so a baseline refresh can't change the control mid-run
$LK 1200 bash $S/build.sh $F || exit 1
runenv; W=(-m $M -fa 1 --poll 100 -lm none "${RUNDEV[@]}" -t 3 -p 0 -n 32 -r 3 -o json)
$LK 300 perl $S/run.pl $CB 290 $CB/llama-bench "${W[@]}" > $F/logs/screen-base.json 2>/dev/null
$LK 300 $F/build/bin/llama-bench "${W[@]}" > $F/logs/screen-new.json 2>/dev/null
b=$(med $F/logs/screen-base.json); n=$(med $F/logs/screen-new.json); echo "screen control: $b"; echo "screen yours:   $n"
if [ $BATCH = 1 ]; then B=(-m $M -fa 1 --poll 100 -lm none "${RUNDEV[@]}" -t 4 -p 4,8 -n 0 -r 5 -o json)
  $LK 300 perl $S/run.pl $CB 290 $CB/llama-bench "${B[@]}" > $F/logs/screen-base-b.json 2>/dev/null
  $LK 300 $F/build/bin/llama-bench "${B[@]}" > $F/logs/screen-new-b.json 2>/dev/null
  echo "screen control: $(med $F/logs/screen-base-b.json)"; echo "screen yours:   $(med $F/logs/screen-new-b.json)"; fi

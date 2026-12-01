#!/bin/bash
# usage: coord-merge.sh [--hold] AGENT COMMIT...      (--hold: check, but don't refresh bin or post BASELINE)      (the orchestrator's merge of judged wins into integration)
# Cherry-picks the commits from the agent's branch onto integration, rebuilds integration through the lock, checks the result
# (kld one, the repeat check, and 2 alternating tg64 rounds against the previous control binaries), then refreshes integration/bin
# and posts a BASELINE. Stops before refreshing if anything fails; the previous control stays.
set -u; HOLD=0; [ "${1:-}" = --hold ] && { HOLD=1; shift; }; A=${1:?agent}; shift; R=$HOME/inkling-2-mini/hunt6; cd $R/integration || exit 1
export AGENT=coord; . $R/shared/common.sh   # common.sh sets H to the project root, so this script uses R for hunt6
git -C src fetch -q $R/$A/src $A || exit 1
old=$(git -C src rev-parse HEAD)
for c in "$@"; do git -C src cherry-pick -x "$c" > /dev/null || { git -C src cherry-pick --abort; echo "cherry-pick of $c failed; integration unchanged"; exit 1; }; done
new=$(git -C src rev-parse HEAD); echo "integration ${old:0:7} -> ${new:0:7}"
$LK 1200 bash $S/build.sh $R/integration || { git -C src reset -q --hard $old; echo "build failed; integration reset to ${old:0:7}"; exit 1; }
k=$(bash $S/kld-check.sh one); echo "$k"; r=$(bash $S/repeat-check.sh); echo "$r"; r4=$(bash $S/repeat-check.sh 4 4); echo "$r4"; r="$r $r4"
hyb; W=(-m $M -fa 1 --poll 100 -lm none "${HYBDEV[@]}" -t 3 -p 0 -n 64 -r 5 -o json)
for i in 1 2; do o="bin build"; [ $i = 2 ] && o="build bin"; for w in $o; do
  if [ $w = bin ]; then $LK 600 perl $S/run.pl $R/integration/bin 590 $R/integration/bin/llama-bench "${W[@]}" > logs/merge-tg-old-$i.json 2>/dev/null
  else $LK 600 build/bin/llama-bench "${W[@]}" > logs/merge-tg-new-$i.json 2>/dev/null; fi; done
  echo "merge check round $i: previous $(med logs/merge-tg-old-$i.json) | merged $(med logs/merge-tg-new-$i.json)"; done
case "$k$r" in *FAIL*) git -C src reset -q --hard $old; echo "a gate failed; integration reset to ${old:0:7}, control unchanged"; exit 1 ;; esac
if [ $HOLD = 1 ]; then echo "held: integration is at ${new:0:7}, built and checked; the control bin is still ${old:0:7}. Promote with coord-promote.sh, or reset with: git -C $R/integration/src reset --hard $old"; exit 0; fi
rm -rf bin && cp -a build/bin bin && git -C src rev-parse HEAD > bin/COMMIT
post BASELINE "${new:0:7} = ${old:0:7} + $A $* ($(git -C src log -1 --format=%s | cut -c1-80)). Rebase before your next screen or judge."
tail -1 $S/BOARD.md

#!/bin/bash
# usage: launch-agy.sh FOLDER MINUTES      (round 9, 29 Nov: an Antigravity agent on Gemini 4 Neon in hunt6/FOLDER, beside Codex;
# the user asked "time to go back into speed mines for everyone"). Stops by start + MINUTES; killed at + MINUTES + 15.
# Nothing is deployed. agy ignores SIGALRM, so a watchdog sends TERM, then KILL.
A=${1:?folder}; MIN=${2:?minutes}; cd ~/inkling-2-mini/hunt6/$A || exit 1
STOP=$(date -v+${MIN}M +%H:%M); sed -i '' "s/STOP_TIME/$STOP/" TASK.md
PA='You are working autonomously; nobody will answer questions in person, so make reasonable decisions yourself, and use the shared board to reach the orchestrator. Read $HOME/inkling-2-mini/hunt6/shared/COMMON9.md and TASK.md in this folder, then carry out the task within their rules and time budget (stop cleanly by '"$STOP"' local time; use the whole time). Use AGENT='"$A"' for every locked command. Commit each judged win in src/ on branch '"$A"' and post a MERGE-REQUEST; keep REPORT.md in this folder up to date as you go. When finished, reply with a short summary of the results.'
echo $$ > ../$A.pid
echo "$(date +%H:%M:%S) $A start (stop $STOP, killed after $((MIN + 15)) min)"
AGENT=$A agy --sandbox --dangerously-skip-permissions --model gemini-4-neon-xhigh --effort xhigh --add-dir $HOME/inkling-2-mini/hunt6/shared \
  --print-timeout $((MIN + 12))m -p "$PA" > run.log 2>&1 < /dev/null &
P=$!
( sleep $(( (MIN + 15) * 60 )); kill -TERM $P 2>/dev/null; sleep 30; kill -KILL $P 2>/dev/null ) &
WD=$!
wait $P; rc=$?
kill $WD 2>/dev/null
echo "$(date +%H:%M:%S) $A exit $rc"; rm -f ../$A.pid

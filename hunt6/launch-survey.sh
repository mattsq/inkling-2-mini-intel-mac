#!/bin/bash
# usage: launch-survey.sh MINUTES      (round 10, 30 Nov: an Antigravity agent on Gemini 4 Neon hunts online for useful work, research
# only, in hunt6/survey, beside Codex; the user asked "send ... antigravity to hunt for new useful work online"). No builds, benchmarks
# or downloads. Stops by start + MINUTES; killed at + MINUTES + 15. GitHub credentials are hidden from it (empty GH_CONFIG_DIR).
# agy ignores SIGALRM, so a watchdog sends TERM, then KILL. The pid file is agy.pid, so coord-watch.sh sees it stop.
MIN=${1:?minutes}; cd ~/inkling-2-mini/hunt6/survey || exit 1
STOP=$(date -v+${MIN}M +%H:%M); sed -i '' "s/STOP_TIME/$STOP/" TASK.md
PA='You are working autonomously; nobody will answer questions, so make reasonable decisions yourself. Read TASK.md in this folder and carry out the research task in it within its rules and time budget (stop cleanly by '"$STOP"' local time; use the whole time). Be as thorough as you can. Keep REPORT.md in this folder up to date as you go. When finished, reply with a short summary of the results.'
export GH_CONFIG_DIR="$(mktemp -d)"   # an empty GitHub CLI config, so the agent has no GitHub login
echo $$ > ../agy.pid
echo "$(date +%H:%M:%S) agy survey start (stop $STOP, killed after $((MIN + 15)) min)"
agy --sandbox --dangerously-skip-permissions --model gemini-4-neon-xhigh --effort xhigh --print-timeout $((MIN + 12))m -p "$PA" > run.log 2>&1 < /dev/null &
P=$!
( sleep $(( (MIN + 15) * 60 )); kill -TERM $P 2>/dev/null; sleep 30; kill -KILL $P 2>/dev/null ) &
WD=$!
wait $P; rc=$?
kill $WD 2>/dev/null
echo "$(date +%H:%M:%S) agy survey exit $rc"; rm -f ../agy.pid

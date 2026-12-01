#!/bin/bash
# usage: coord-watch.sh MAXSEC      (the orchestrator's event wait: run in the background; it exits when there is something to act on)
# Exits when the board gets a new MERGE-REQUEST, QUESTION or REVIEW line, when an agent launcher stops (its pid file goes or the
# process ends), or after MAXSEC as a heartbeat. Prints what happened and the new board lines.
B=$HOME/inkling-2-mini/hunt6/shared/BOARD.md; MAX=${1:-1800}; n0=$(wc -l < $B); t0=$(date +%s)
alive() { [ -f $HOME/inkling-2-mini/hunt6/$1.pid ] && kill -0 $(cat $HOME/inkling-2-mini/hunt6/$1.pid) 2>/dev/null; }
a0=$(alive agy && echo 1 || echo 0); c0=$(alive codex && echo 1 || echo 0); g0=$(alive agy2 && echo 1 || echo 0)
while :; do
  sleep 20; n=$(wc -l < $B); why=""
  [ $n -gt $n0 ] && tail -n +$((n0 + 1)) $B | grep -qE " (MERGE-REQUEST|QUESTION|REVIEW|PLAN): " && why="board"
  [ $a0 = 1 ] && ! alive agy && why="$why agy-stopped"; [ $c0 = 1 ] && ! alive codex && why="$why codex-stopped"; [ $g0 = 1 ] && ! alive agy2 && why="$why agy2-stopped"
  [ $(( $(date +%s) - t0 )) -ge $MAX ] && why="$why heartbeat"
  if [ -n "$why" ]; then echo "$(date +%H:%M:%S) event:$why"; echo "new board lines:"; tail -n +$((n0 + 1)) $B; exit 0; fi
done

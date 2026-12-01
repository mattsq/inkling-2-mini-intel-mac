#!/bin/bash
# usage: launch-codex.sh MISSION MINUTES      (for example M1 40)
# A Codex mission on GPT-5.6-Sol (round 6 trial; rounds 8-9, 29 Nov: the drafts lane, beside Antigravity on Neon; round 9 at high effort; round 10, 30 Nov: original work, beside the survey): a usage probe first; starts only if it completes normally. The task file is
# hunt6/codex/TASK-<MISSION>.md; stop at start + MINUTES, killed 8 minutes later.
MI=${1:?mission}; MIN=${2:?minutes}; cd ~/inkling-2-mini/hunt6/codex || exit 1
MODEL=gpt-5.6-sol; EFFORT=${EFFORT:-high}
D=$(mktemp -d); echo "$(date +%H:%M:%S) codex $MI ($MODEL) usage probe"
perl -e 'alarm 120; exec @ARGV' codex exec --skip-git-repo-check -m $MODEL -s read-only -C $D --json "Reply with exactly the word OK and nothing else. Do not use any tools." > probe-$MI.jsonl 2>&1 < /dev/null
echo "probe exit $?"; rmdir $D 2>/dev/null
if grep -qi "usage limit" probe-$MI.jsonl; then echo "codex: usage limit reached, $MI not started"; exit 0; fi
if ! { grep -q 'OK' probe-$MI.jsonl && grep -q "turn.completed" probe-$MI.jsonl; }; then echo "codex: probe gave no clear answer, $MI not started"; tail -3 probe-$MI.jsonl | cut -c1-300; exit 0; fi
STOP=$(date -v+${MIN}M +%H:%M); sed -i '' "s/STOP_TIME/$STOP/" TASK-$MI.md
PC='You are working autonomously; nobody will answer questions in person, so make reasonable decisions yourself, and use the shared board to reach the orchestrator. Read $HOME/inkling-2-mini/hunt6/shared/COMMON10.md and TASK-'"$MI"'.md in this folder, then carry out that task within their rules and time budget (stop cleanly by '"$STOP"' local time; use the whole time). Commit each judged win in src/ on branch codex (or save a patch if the sandbox blocks commits) and post a MERGE-REQUEST; keep REPORT-'"$MI"'.md in this folder up to date as you go. Use AGENT=codex for every locked command. When finished, reply with a short summary of the results.'
echo $$ > ../codex.pid; t0=$(date +%s); echo "$(date +%H:%M:%S) codex $MI start (stop $STOP, killed after $((MIN + 8)) min)"
AGENT=codex perl -e 'alarm shift; exec @ARGV' $(( (MIN + 8) * 60 )) codex exec --skip-git-repo-check -m $MODEL -c model_reasoning_effort=$EFFORT -s workspace-write --add-dir $HOME/inkling-2-mini/hunt6/shared \
  -C $HOME/inkling-2-mini/hunt6/codex --json -o LAST-$MI.md "$PC" > run-$MI.jsonl 2> run-$MI.err < /dev/null
echo "$(date +%H:%M:%S) codex $MI exit $?"; rm -f ../codex.pid
grep -qiE "hit your usage limit|usage_limit_reached|usage limit (reached|exceeded)" run-$MI.err && echo "usage limit reported after $(( ($(date +%s) - t0) / 60 )) min"

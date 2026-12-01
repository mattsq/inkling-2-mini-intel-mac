#!/bin/bash
# A real Claude Code session on the live build after the hunt10 deploy (hand-off 48): the ledger coding task (agent-test/code-task.sh,
# hand-off 23.4) once with the escape-aware lookup and once without (LLAMA_SPEC_JSON_LOOKUP=0). Each run gets a fresh run.sh server
# (CTX=65536 and the live defaults: hybrid, lookup on, EFFORT=low) and the workspace ~/agent-code at its HEAD; whatever is in the
# workspace before a run, and each run's edits after it, are kept as git stashes (git -C ~/agent-code stash list).
cd ~/inkling-2-mini
L=$PWD/writing-speed/logs/claude-code-ab; mkdir -p $L; W=$HOME/agent-code
PROMPT='The test suite in this repository fails. Read README.md and CLAUDE.md first. Then fix the reported bugs and finish the "budget" command described in README.md, so that all the tests pass. Run the tests with `python3 -m unittest -v`. Do not change the tests. When you are done, summarize what you changed and why.'
stop8080() { for i in 1 2 3 4 5 6; do p=$(lsof -nP -t -iTCP:8080 -sTCP:LISTEN 2>/dev/null); [ -z "$p" ] && return 0; kill $p 2>/dev/null; sleep 5; done; echo "port 8080 still busy"; }
wait_line() { for i in $(seq 1 $2); do grep -q "$1" $3 2>/dev/null && return 0; sleep 2; done; return 1; }
save() { [ -n "$(git -C $W status --porcelain)" ] && git -C $W stash push -q -u -m "$1" && echo "  stashed: $1"; }
one() { local tag=$1
  if [ $tag = off ]; then export LLAMA_SPEC_JSON_LOOKUP=0; else unset LLAMA_SPEC_JSON_LOOKUP; fi
  echo "== $tag $(date +%H:%M:%S) (LLAMA_SPEC_JSON_LOOKUP=${LLAMA_SPEC_JSON_LOOKUP:-unset})"
  save "workspace before the code-task $tag run, $(date '+%d %b %H:%M')"
  echo "  workspace at $(git -C $W rev-parse --short HEAD), $(git -C $W status --porcelain | wc -l | tr -d ' ') changed files"
  stop8080
  CTX=65536 OPEN_BROWSER=0 perl -e 'alarm 6600; exec @ARGV' bash run.sh > $L/runsh-$tag.out 2>&1 &
  local R=$!
  if ! wait_line "is running" 300 $L/runsh-$tag.out; then echo "  run.sh did not come up"; tail -5 $L/runsh-$tag.out; stop8080; wait $R 2>/dev/null; return; fi
  local t0=$(date +%s)
  WORK=$W perl -e 'alarm(shift); exec(@ARGV)' 5400 bash agent-test/claude-local.sh -p "$PROMPT" \
    --permission-mode acceptEdits \
    --allowedTools "Bash(python3 -m unittest:*)" "Bash(python3 -m ledger:*)" "Bash(git status:*)" "Bash(git diff:*)" \
    --max-turns 60 --output-format stream-json --verbose > $L/run-$tag.jsonl 2> $L/run-$tag.err
  echo "  claude exit $? after $(( ($(date +%s) - t0) / 60 )) min"
  cp -p server.log $L/server-$tag.log
  stop8080; wait $R 2>/dev/null
  echo "  workspace changes: $(git -C $W diff --stat | tail -1); new files: $(git -C $W ls-files --others --exclude-standard | grep -v __pycache__ | tr "\n" " ")"; git -C $W diff > $L/diff-$tag.patch
  python3 -I writing-speed/tools/claude_code_summary.py $L/run-$tag.jsonl $L/server-$tag.log
  save "code-task $tag result, $(date '+%d %b %H:%M')"
}
one on
one off
unset LLAMA_SPEC_JSON_LOOKUP
echo "done $(date +%H:%M:%S)"; lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1 && echo "8080 still listening" || echo "nothing listening on 8080"

#!/bin/bash
# How much of Claude Code's first request (its ~6,400-token system prompt and tool definitions) a new session reuses on a running
# server today (hand-off 50). TAG names the log folder. One locked run: run.sh (CTX=65536, live defaults) on 8080, capture_proxy.py on 8098 saving every
# request, then three one-shot Claude Code sessions through the proxy: ~/agent-code, ~/agent-test, and ~/agent-code again with
# another prompt. Prints, per session, the server's prompt-processing lines and its cache and checkpoint lines.
cd ~/inkling-2-mini
L=$PWD/writing-speed/logs/${TAG:-session-start}; mkdir -p $L/captured; LK=$PWD/hunt6/shared/run-locked.sh; export AGENT=coord
cat > $L/inner.sh <<'EOF'
cd ~/inkling-2-mini; L=$1
stop() { for p in "$@"; do for i in 1 2 3 4 5 6; do q=$(lsof -nP -t -iTCP:$p -sTCP:LISTEN 2>/dev/null); [ -z "$q" ] && break; kill $q 2>/dev/null; sleep 3; done; done; }
stop 8080 8098
CTX=65536 OPEN_BROWSER=0 perl -e 'alarm 2700; exec @ARGV' bash run.sh > $L/runsh.out 2>&1 &
R=$!
for i in $(seq 1 150); do grep -q "is running" $L/runsh.out 2>/dev/null && break; sleep 2; done
grep -q "is running" $L/runsh.out || { echo "run.sh did not come up"; tail -5 $L/runsh.out; stop 8080; exit 1; }
python3 -I writing-speed/tools/capture_proxy.py 8098 8080 $L/captured > $L/proxy.log 2>&1 &
P=$!; SP=8098
for i in $(seq 1 15); do c=$(curl -s -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8098/health); [ "$c" = 200 ] && break; sleep 2; done
echo "proxy health: $c"; if [ "$c" != 200 ]; then curl -sv -m 5 http://127.0.0.1:8098/health 2>&1 | tail -8; tail -5 $L/proxy.log; echo "running the sessions on 8080 without the proxy"; SP=8080; fi
one() { local tag=$1 work=$2 prompt=$3
  local m=$(wc -l < server.log); local t0=$(date +%s)
  WORK=$work PORT=$SP perl -e 'alarm(shift); exec(@ARGV)' 900 bash agent-test/claude-local.sh -p "$prompt" --max-turns 3 \
    --output-format stream-json --verbose > $L/run-$tag.jsonl 2> $L/run-$tag.err
  echo "== $tag ($work): claude exit $? after $(( $(date +%s) - t0 )) s; answer: $(grep -o '"result":"[^"]*"' $L/run-$tag.jsonl | tail -1 | cut -c1-80)"
  sed -n "$((m + 1)),\$p" server.log > $L/server-$tag.log
  grep -a -E "prompt eval time|launch_slot|prompt cache|cache state|restor|checkpoint|n_past|common part|reusing|similarity|lcs" $L/server-$tag.log | cut -c1-230 | head -40
}
one s1-agent-code $HOME/agent-code "Reply with the single word OK. Do not use any tools."
one s2-agent-test $HOME/agent-test "Reply with the single word OK. Do not use any tools."
one s3-agent-code $HOME/agent-code "Reply with the single word YES. Do not use any tools."
kill $P 2>/dev/null; stop 8098 8080; wait $R 2>/dev/null
cp -p server.log $L/server-all.log; ls $L/captured
EOF
$LK 3000 bash $L/inner.sh $L
echo "done $(date +%H:%M:%S)"

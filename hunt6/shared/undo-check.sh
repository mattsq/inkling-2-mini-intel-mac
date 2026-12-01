#!/bin/bash
# usage: bash $HOME/inkling-2-mini/hunt6/shared/undo-check.sh     (from your folder; your build/bin libraries)
# The live server drafts with prompt lookup: up to 17 tokens in one batch with per-token recurrent-state snapshots, then rolls back
# to the last accepted token. This decodes W = 4 and 16 tokens, rolls back to k, decodes the next token, and compares with never
# having decoded the rest (18 cases). Pass: 18/18 the same top token and largest KLD <= 0.1 (the live build: largest about 0.006-0.01).
. $HOME/inkling-2-mini/hunt6/shared/common.sh; cpu; export RC_WIDTHS=4,16
$LK 900 perl $S/run.pl "$F/build/bin" 880 $S/rollback_check_live -m $M -f $S/vw_text.txt -c 1024 --load-mode none -dev none -ngl 0 -t 3 -tb 4 > $F/logs/undo-check.md 2> $F/logs/undo-check.log
rc=$?
awk -F'|' -v rc=$rc 'NR>2 {n++; if ($6 ~ /yes/) y++; if ($4+0 > m) m = $4+0}
  END {ok = (rc == 0 && n == 18 && y == 18 && m <= 0.1) ? "pass" : "FAIL"; print "undo: exit " rc ", cases " n ", same top token " y ", largest KLD " m " -> " ok; exit ok != "pass"}' $F/logs/undo-check.md

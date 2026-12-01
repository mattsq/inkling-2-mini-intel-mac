#!/bin/bash
# usage: bash $HOME/inkling-2-mini/hunt6/shared/post.sh TYPE "text"     (from your folder; AGENT defaults to the folder name)
# TYPE: PLAN, FINDING, DEADEND, CANDIDATE, MERGE-REQUEST, REVIEW, QUESTION (coord uses NOTE and BASELINE)
. $HOME/inkling-2-mini/hunt6/shared/common.sh; [ $# -ge 2 ] || { echo "usage: post.sh TYPE text"; exit 2; }
post "$@"; tail -1 $S/BOARD.md

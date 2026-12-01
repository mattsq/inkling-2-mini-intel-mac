#!/bin/bash
# usage: coord-promote.sh "text"      (after coord-merge.sh --hold and any extra checks: refresh integration/bin from the build and post BASELINE)
R=$HOME/inkling-2-mini/hunt6; cd $R/integration || exit 1; export AGENT=coord; . $R/shared/common.sh
rm -rf bin && cp -a build/bin bin && git -C src rev-parse HEAD > bin/COMMIT && post BASELINE "$(git -C src rev-parse --short HEAD): ${1:-promoted}. Rebase before your next screen or judge." && tail -1 $S/BOARD.md

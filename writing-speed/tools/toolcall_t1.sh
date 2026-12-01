#!/bin/bash
# The untested tool-call cases after the hunt10 deploy (hand-off 48), on the live build: temperature 1 without thinking (long Write,
# lookup on), then temperature 1 with thinking at the live EFFORT=low, lookup on and off (LLAMA_SPEC_JSON_LOOKUP=0), small and long.
cd ~/inkling-2-mini; T=writing-speed/tools/toolcall_draft_test.sh
echo "### temperature 1, reasoning none, lookup on"; TAG=tc-t1-none-on TEMP=1 EFFORT=none SMALL=0 bash $T
echo "### temperature 1, reasoning low, lookup on"; TAG=tc-t1-low-on TEMP=1 EFFORT=low bash $T
echo "### temperature 1, reasoning low, lookup off"; TAG=tc-t1-low-off TEMP=1 EFFORT=low LLAMA_SPEC_JSON_LOOKUP=0 bash $T

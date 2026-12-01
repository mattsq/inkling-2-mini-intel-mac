#!/bin/bash
# usage: $HOME/inkling-2-mini/hunt6/shared/run-locked.sh SECONDS command [args...]
# One build or timing run at a time on this Mac, with a fair queue between agents (see run-locked.pl). Always call it by this
# absolute path. Set AGENT to your name.
exec perl "$HOME/inkling-2-mini/hunt6/shared/run-locked.pl" "$@"

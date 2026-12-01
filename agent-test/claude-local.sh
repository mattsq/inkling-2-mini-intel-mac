#!/bin/bash
# Claude Code driven by the local Inkling 2 Mini server, kept apart from your normal Claude Code set-up.
#
#   bash ~/inkling-2-mini/agent-test/claude-local.sh            interactive session in ~/agent-test
#   bash ~/inkling-2-mini/agent-test/claude-local.sh -p "..."   one-shot prompt
#
# Start the model server first, with room for an agent's context:
#   CTX=65536 QUANT=UD-Q4_K_XL-lean-q4_k-im OPEN_BROWSER=0 bash ~/inkling-2-mini/run.sh
#
# What keeps it contained:
#   - its own config (claude-config/ here): none of your connectors, plugins, memory or logins
#   - only the Bash, Read, Edit and Write tools; web tools are denied as well
#   - it asks before every command and edit (default permissions; Bash is never auto-approved)
#   - Bash runs in Claude Code's macOS sandbox: writes only inside the workspace, network blocked,
#     and the model can't ask to run outside the sandbox
#   - reads of ~/.ssh, ~/.aws, ~/.config, ~/.claude, ~/Library and this folder are denied
#   - a clean environment: only HOME, PATH and terminal settings are passed through, no keys or tokens
#   - the model server listens on 127.0.0.1 only, so nothing it sees leaves this Mac
#
# Options (environment variables):
#   WORK    workspace folder (default ~/agent-test; refuses your home folder and ~/inkling-2-mini)
#   PORT    model server port (default 8080)
#   CONFIG  Claude Code config folder (default claude-config here; play-bitd.sh uses claude-config-bitd)
#   TOOLS   built-in tools to offer (default Bash,Read,Edit,Write; empty for none)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${WORK:-$HOME/agent-test}"
PORT="${PORT:-8080}"
CONFIG="${CONFIG:-$HERE/claude-config}"
TOOLS="${TOOLS-Bash,Read,Edit,Write}"

[ -d "$WORK" ] || { echo "Workspace $WORK does not exist."; exit 1; }
WORK="$(cd "$WORK" && pwd)"
case "$WORK" in
  "$HOME" | "$HOME/inkling-2-mini" | "$HOME/inkling-2-mini/"* | / )
    echo "Refusing to run the agent in $WORK. Use a throwaway folder."; exit 1 ;;
esac
if ! curl -sf "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
  echo "The model server isn't answering on port ${PORT}. Start it with:"
  echo "  CTX=65536 QUANT=UD-Q4_K_XL-lean-q4_k-im OPEN_BROWSER=0 bash ~/inkling-2-mini/run.sh"
  exit 1
fi

cd "$WORK"
exec env -i \
  HOME="$HOME" USER="${USER:-}" PATH="$PATH" SHELL="${SHELL:-/bin/zsh}" \
  TERM="${TERM:-xterm-256color}" COLORTERM="${COLORTERM:-}" LANG="${LANG:-en_US.UTF-8}" \
  TMPDIR="${TMPDIR:-/tmp}" \
  CLAUDE_CONFIG_DIR="$CONFIG" \
  ANTHROPIC_BASE_URL="http://127.0.0.1:${PORT}" \
  ANTHROPIC_AUTH_TOKEN="local-inkling" \
  ANTHROPIC_DEFAULT_HAIKU_MODEL="inkling-2-mini" \
  ANTHROPIC_SMALL_FAST_MODEL="inkling-2-mini" \
  CLAUDE_CODE_SUBAGENT_MODEL="inkling-2-mini" \
  CLAUDE_CODE_MAX_CONTEXT_TOKENS="65536" \
  CLAUDE_CODE_MAX_OUTPUT_TOKENS="8192" \
  CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1" \
  ENABLE_TOOL_SEARCH="false" \
  DISABLE_AUTOUPDATER="1" DISABLE_TELEMETRY="1" DISABLE_ERROR_REPORTING="1" \
  claude --model inkling-2-mini --tools "$TOOLS" "$@"

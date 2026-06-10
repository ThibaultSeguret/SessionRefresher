#!/usr/bin/env bash
#
# SessionRefresher — anchor ping.
#
# Fires one minimal Haiku prompt to open/refresh Claude's rolling usage window,
# keeping the window boundaries pinned to a predictable wall-clock schedule.
# Designed to be invoked by a launchd agent (see scripts/install.sh) but is
# safe to run by hand to test:  bash scripts/refresh.sh
#
# Cost is negligible: cheapest model, single turn, no tools, no project context,
# no session file written.
#
# Overridable via env: SR_MODEL, SR_PROMPT, SR_LOG, SR_TIMEOUT
set -uo pipefail

MODEL="${1:-${SR_MODEL:-haiku}}"
PROMPT="${SR_PROMPT:-Reply with the single word: ok}"
LOG="${SR_LOG:-$HOME/Library/Logs/session-refresher.log}"
TIMEOUT="${SR_TIMEOUT:-120}"

# Resolve the claude binary — launchd runs with a minimal PATH, so probe directly.
CLAUDE=""
for c in "$HOME/.local/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude "$(command -v claude 2>/dev/null || true)"; do
  if [ -n "${c:-}" ] && [ -x "$c" ]; then CLAUDE="$c"; break; fi
done

mkdir -p "$(dirname "$LOG")"
ts="$(date '+%Y-%m-%dT%H:%M:%S%z')"

if [ -z "$CLAUDE" ]; then
  printf '%s  model=%s  exit=127  note=claude-not-found\n' "$ts" "$MODEL" >> "$LOG"
  exit 127
fi

# Flag choices below are load-bearing for running headless under launchd. Each
# was verified against the actual failure it prevents:
#
#  --setting-sources ''   Load NO settings layers (user/project/local). This is
#                         the critical one: the user settings.json registers
#                         SessionStart hooks (e.g. a memory-sync hook that runs
#                         `git`), which block on the keychain credential helper
#                         in a background context and hang the whole call.
#                         Skipping settings skips hooks — and auth is separate,
#                         so the call still authenticates.
#  --strict-mcp-config    Load ZERO MCP servers. Interactively-authenticated
#                         connectors (e.g. claude.ai) cannot refresh OAuth in a
#                         background context and would otherwise hang.
#  (NOT --bare)           --bare would skip hooks too, but it also skips
#                         keychain/credential reads, so the call fails auth
#                         ("Not logged in") and never counts against the window.
#
# Output goes to a temp FILE (not a `$(...)` capture pipe) with stdin from
# /dev/null and the prompt as an argument: a captured pipe can be held open by a
# detached claude helper, making bash block on EOF; a file makes bash wait only
# on the direct child.
#
# Portable timeout via perl (GNU `timeout` is not on stock macOS): perl arms an
# alarm, then exec's claude; the alarm timer survives exec and terminates a hung call.
tmp="$(mktemp -t sessionrefresher.XXXXXX 2>/dev/null || echo "$LOG.tmp.$$")"
perl -e 'alarm shift @ARGV; exec @ARGV or exit 127' \
  "$TIMEOUT" "$CLAUDE" \
    -p "$PROMPT" \
    --model "$MODEL" \
    --setting-sources '' \
    --strict-mcp-config \
    --disallowed-tools Bash,Edit,Read,Write,WebSearch,WebFetch \
    --no-session-persistence \
    --output-format text \
    </dev/null >"$tmp" 2>&1
rc=$?

# Collapse the reply to a short single-line note for the log (it is just "ok").
resp="$(tr '\n' ' ' < "$tmp" 2>/dev/null | cut -c1-80)"
rm -f "$tmp"
printf '%s  model=%s  exit=%s  resp="%s"\n' "$ts" "$MODEL" "$rc" "$resp" >> "$LOG"
exit "$rc"

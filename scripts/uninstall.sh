#!/usr/bin/env bash
#
# SessionRefresher — remove the launchd anchor agent (stops the pings).
# The activity log is left in place.
set -euo pipefail

LABEL="com.sessionrefresher.anchor"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/session-refresher.log"
RUNTIME_DIR="$HOME/Library/Application Support/SessionRefresher"

if [ -f "$PLIST" ] || [ -d "$RUNTIME_DIR" ]; then
  launchctl unload "$PLIST" 2>/dev/null || true
  rm -f "$PLIST"
  rm -rf "$RUNTIME_DIR"
  echo "SessionRefresher uninstalled — anchor pings stopped."
  echo "  removed agent  : $PLIST"
  echo "  removed runtime: $RUNTIME_DIR"
  echo "  log left intact: $LOG"
else
  echo "Nothing to uninstall — no agent found at $PLIST"
fi

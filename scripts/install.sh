#!/usr/bin/env bash
#
# SessionRefresher — install (or re-install) the launchd anchor agent.
#
# Usage:
#   bash scripts/install.sh <FIRST_RESET_HH:MM> [SESSION_HOURS=5] [MODEL=haiku]
#
# Example:
#   bash scripts/install.sh 10:00            # first reset at 10:00, 5h windows, Haiku
#
# It computes the daily anchor-launch times, renders the launchd plist from
# templates/, and loads the agent so pings start firing on schedule.
set -euo pipefail

R="${1:-}"
D="${2:-5}"
MODEL="${3:-haiku}"

if [ -z "$R" ]; then
  echo "Usage: bash scripts/install.sh <HH:MM first reset> [session_hours=5] [model=haiku]" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
SRC_REFRESH="$SCRIPT_DIR/refresh.sh"
TEMPLATE="$REPO_DIR/templates/com.sessionrefresher.anchor.plist.tmpl"
LABEL="com.sessionrefresher.anchor"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/session-refresher.log"
# launchd cannot execute scripts inside TCC-protected folders (~/Documents,
# ~/Desktop, ~/Downloads) — it gets "Operation not permitted". So the runtime
# copy of the ping lives under ~/Library, which launchd is allowed to run.
RUNTIME_DIR="$HOME/Library/Application Support/SessionRefresher"
REFRESH_SH="$RUNTIME_DIR/refresh.sh"

# --- validate inputs -------------------------------------------------------
if [[ ! "$R" =~ ^([0-9]{1,2}):([0-9]{2})$ ]]; then
  echo "error: first reset must be HH:MM (got '$R')" >&2; exit 2
fi
RH=$((10#${BASH_REMATCH[1]})); RM=$((10#${BASH_REMATCH[2]}))
if (( RH > 23 || RM > 59 )); then
  echo "error: '$R' is not a valid 24-hour time" >&2; exit 2
fi
if [[ ! "$D" =~ ^[0-9]+$ ]] || (( D < 1 || D > 23 )); then
  echo "error: session hours must be an integer 1..23 (got '$D')" >&2; exit 2
fi
if [ ! -f "$TEMPLATE" ]; then
  echo "error: template not found at $TEMPLATE" >&2; exit 1
fi
if [ ! -f "$SRC_REFRESH" ]; then
  echo "error: refresh.sh not found at $SRC_REFRESH" >&2; exit 1
fi

Rmin=$(( RH*60 + RM ))
Dmin=$(( D*60 ))
# First anchor launch = first reset minus one session length (wrapped into [0,1440)).
first=$(( ( (Rmin - Dmin) % 1440 + 1440 ) % 1440 ))

# --- daily launch times: first, first+D, ... while still inside the same day -
# Deliberately stop before midnight wrap so the overnight quiet gap (> D) lets
# the chain re-anchor cleanly to the same wall-clock time the next morning.
times=()
t=$first
while (( t < 1440 )); do
  times+=("$t")
  t=$(( t + Dmin ))
done

last=${times[$(( ${#times[@]} - 1 ))]}
gap=$(( (1440 - last) + first ))   # minutes from last launch to next day's first launch

fmt() { printf '%02d:%02d' $(( $1 / 60 )) $(( $1 % 60 )); }

# --- build the StartCalendarInterval entries + human-readable summary --------
entries=""
human=""
for m in "${times[@]}"; do
  h=$(( m / 60 )); mm=$(( m % 60 ))
  entries+="        <dict><key>Hour</key><integer>$h</integer><key>Minute</key><integer>$mm</integer></dict>"$'\n'
  human+=" $(fmt "$m")"
done

# --- stage the runtime ping outside TCC-protected folders -------------------
# launchd refuses to exec scripts under ~/Documents et al. ("Operation not
# permitted"), so run from a copy under ~/Library/Application Support.
mkdir -p "$RUNTIME_DIR"
cp "$SRC_REFRESH" "$REFRESH_SH"
chmod +x "$REFRESH_SH"

# --- render plist from template ---------------------------------------------
# Values are passed via the environment and inserted literally (no re-parsing),
# so arbitrary characters and the multi-line entries block are safe. (Stock
# macOS awk rejects newlines in a -v assignment, so we use perl here.)
mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
SR_REFRESH="$REFRESH_SH" SR_MODEL_V="$MODEL" SR_LOG_V="$LOG" SR_LABEL="$LABEL" SR_ENTRIES="$entries" \
perl -pe '
  s/__REFRESH_SH__/$ENV{SR_REFRESH}/g;
  s/__MODEL__/$ENV{SR_MODEL_V}/g;
  s/__LOG__/$ENV{SR_LOG_V}/g;
  s/__LABEL__/$ENV{SR_LABEL}/g;
  s/__CALENDAR_ENTRIES__/$ENV{SR_ENTRIES}/g;
' "$TEMPLATE" > "$PLIST"

# --- (re)load the agent ------------------------------------------------------
launchctl unload "$PLIST" 2>/dev/null || true
launchctl load -w "$PLIST"

# --- report ------------------------------------------------------------------
resets=""
for m in "${times[@]}"; do resets+=" $(fmt $(( (m + Dmin) % 1440 )))"; done
gaph=$(( gap / 60 )); gapm=$(( gap % 60 ))

echo "SessionRefresher installed and loaded."
echo "  first reset target : $R    session length : ${D}h    model : $MODEL"
echo "  anchor pings fire  :$human   (every ${D}h)"
echo "  → limit resets at  :$resets"
echo "  launchd agent      : $PLIST"
echo "  runtime ping       : $REFRESH_SH"
echo "  activity log       : $LOG"
if (( gap < Dmin )); then
  echo "  ! overnight gap is ${gaph}h${gapm}m (< ${D}h): the first reset after the quiet"
  echo "    period may land late that one night. Pick a slightly later first-reset time"
  echo "    (so the overnight gap exceeds ${D}h) for a perfectly clean daily anchor."
else
  echo "  overnight quiet gap: ${gaph}h${gapm}m (> ${D}h) — re-anchors cleanly each day."
fi
if (( ${#times[@]} < 2 )); then
  echo "  ! only ${#times[@]} ping/day with these settings — consider a different first-reset time."
fi
echo
echo "Stop it any time with:  bash $SCRIPT_DIR/uninstall.sh"

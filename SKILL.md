---
name: session-refresher
description: >-
  Anchor Claude's rolling 5-hour usage window to a consistent wall-clock time so you always
  know when your limit resets. Use when the user wants to schedule / refresh / anchor / pin
  their Claude session reset times, keep session limits "consistently timed", stop their reset
  times from drifting, or runs /session-refresher. Asks for the desired first daily reset time,
  then installs a macOS launchd agent that fires a tiny Haiku ping every session-length to keep
  the window boundaries fixed. macOS only; assumes a Claude subscription (Pro/Max).
user_invocable: true
---

# SessionRefresher

Pin Claude's rolling **5-hour usage window** to predictable wall-clock times by firing a cheap
Haiku "anchor" ping on a schedule. See `README.md` for the full theory.

## When invoked, do this

1. **Ask the user for their desired first daily reset time** `R` (24-hour `HH:MM`, e.g. `10:00`).
   Confirm the two defaults unless they say otherwise:
   - session length `D` = **5 hours** (Claude's standard window),
   - model = **haiku** (cheapest; the prompt is trivial).

2. **Install the schedule** by running the bundled script (absolute path is stable via the
   skill symlink):

   ```bash
   bash ~/.claude/skills/session-refresher/scripts/install.sh <R> <D> <model>
   # e.g.  bash ~/.claude/skills/session-refresher/scripts/install.sh 10:00 5 haiku
   ```

   The script computes the anchor launches (`R−D, R, R+D, …` across the day), renders the
   launchd plist, and loads the agent. It prints the exact ping times, the resulting reset
   times, and warns if the chosen `R`/`D` leaves an overnight gap shorter than `D` (one fuzzy
   night — suggest a slightly later `R` to fix it).

3. **Report back** to the user, relaying the script's summary:
   - the ping times and the wall-clock reset times they now get,
   - the activity log: `~/Library/Logs/session-refresher.log`,
   - how to stop it: `bash ~/.claude/skills/session-refresher/scripts/uninstall.sh`.

4. **State the caveats** briefly: this only helps on a **subscription** (Pro/Max) where usage is
   windowed — on pay-per-token API billing the pings just cost tokens; and it governs the 5-hour
   window only, not any weekly cap.

## Optional checks

- Verify a ping actually works end-to-end: `bash ~/.claude/skills/session-refresher/scripts/refresh.sh`
  then look for a fresh `exit=0` line in the log.
- Confirm the agent is registered: `launchctl list | grep sessionrefresher`.

## Notes

- **macOS only** (uses `launchd`). The pings run in the background even when Claude Code is closed.
- Re-running `install.sh` with a new time just re-renders and reloads the agent (idempotent).
- Do **not** add `--bare` to the ping — it skips keychain reads and the call fails auth, so it
  would never count against the usage window.

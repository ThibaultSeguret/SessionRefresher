# SessionRefresher

**Pin Claude's rolling usage window to a consistent time of day — so you always know exactly
when your limit resets.**

SessionRefresher is a tiny macOS [`launchd`](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html)
agent (and a one-command Claude Code skill) that fires a cheap **Haiku** "anchor" ping on a
fixed schedule, keeping your 5-hour session boundaries locked to the wall clock.

---

## Why

Claude subscriptions (Pro / Max) meter usage in **rolling 5-hour windows**. A window opens on
your *first* message and resets exactly 5 hours later. The catch: the clock starts whenever you
*happen* to send that first message, so your reset times drift unpredictably from day to day.
You never quite know when your limit refreshes — which makes it hard to plan heavy work.

**The fix:** send a negligible message at controlled times. Each anchor ping that lands right
when the previous window expires opens a fresh window at a *known* wall-clock time. Do that on a
schedule and your resets become boringly predictable — e.g. **10:00, 15:00, 20:00** every day.

The ping is as cheap as it gets: the **Haiku** model, a single turn, a one-word prompt, no tools,
no project context, no saved session. Fractions of a cent.

---

## How it works

You pick your **first daily reset time** `R` (e.g. `10:00`) and your **session length** `D`
(default `5h`). SessionRefresher then:

- sets the first anchor ping at `R − D` (e.g. `05:00`) — that ping opens a window that resets at `R`;
- repeats every `D` through the day: pings at `R−D, R, R+D, …` → resets at `R, R+D, R+2D, …`.

For `R = 10:00`, `D = 5h`:

| Anchor ping | Opens window that resets at |
|-------------|-----------------------------|
| 05:00       | **10:00**                   |
| 10:00       | **15:00**                   |
| 15:00       | **20:00**                   |
| 20:00       | 01:00 (overnight)           |

Then it goes quiet overnight and re-anchors at 05:00 the next morning.

### The 24 ÷ 5 subtlety (worth understanding)

A window only **re-anchors** if a ping arrives *at or after* the previous window has expired. A
ping sent *inside* a live window does nothing (it just consumes from that window). Because 24h
isn't a multiple of 5h, you can't have it both ways forever:

- A **purely periodic** "every 5h, no matter what" loop keeps perfect 5h spacing but its
  wall-clock times **drift ~+1h/day** — your reset time wouldn't be consistent.
- A **fixed daily-clock** schedule keeps the reset time constant, but needs the **overnight gap**
  between the last ping of one day and the first of the next to **exceed `D`** — otherwise that
  one nightly hand-off lands inside a live window and doesn't re-anchor.

SessionRefresher takes the fixed-daily-clock approach (that's the whole point — a consistent
*time of day*) and deliberately **stops pinging before midnight** so the long quiet gap
re-anchors the chain cleanly each morning. `install.sh` **warns** if your chosen `R`/`D` would
leave an overnight gap shorter than `D` (one fuzzy reset that night); nudging `R` later fixes it.
`R = 10:00` is clean (9h overnight gap).

> Prefer perfect spacing and don't care about a fixed clock time? Swap the plist's
> `StartCalendarInterval` for `StartInterval` = `D × 3600` seconds. The periodic-vs-anchored
> trade-off above is why that's not the default.

---

## Requirements

- **macOS** (uses `launchd`).
- A **Claude subscription** (Pro / Max). On pay-per-token API billing there are no windows to
  anchor — the pings would just cost tokens. SessionRefresher governs the **5-hour window only**,
  not any weekly cap.
- The [`claude` CLI](https://docs.claude.com/en/docs/claude-code) installed and logged in
  (`claude` on your `PATH`, or at `~/.local/bin/claude`).

---

## Install

### As a Claude Code skill (recommended)

Symlink the repo into your skills directory, then just ask Claude:

```bash
ln -s "$(pwd)" ~/.claude/skills/session-refresher
```

Then in Claude Code: **`/session-refresher`** — it asks for your first reset time and sets
everything up.

### Manually

```bash
bash scripts/install.sh 10:00          # first reset 10:00, 5h windows, Haiku
bash scripts/install.sh 12:00 5 haiku  # explicit form: <first-reset> <hours> <model>
```

`install.sh` prints the ping times, the resulting reset times, the agent path, and the log path.
Re-run it any time with a new time — it's idempotent (re-renders and reloads).

---

## Verify

```bash
# 1. Does a real ping work end-to-end? (returns "ok", exit 0)
bash scripts/refresh.sh
tail -n 3 ~/Library/Logs/session-refresher.log

# 2. Is the agent registered with launchd?
launchctl list | grep sessionrefresher

# 3. Do the scheduled times look right?
plutil -p ~/Library/LaunchAgents/com.sessionrefresher.anchor.plist
```

Each scheduled ping appends a line to the log:

```
2026-06-10T15:00:01+0200  model=haiku  exit=0  resp="ok"
```

---

## Uninstall

```bash
bash scripts/uninstall.sh
```

Removes the launchd agent and stops the pings. The log is left intact.

---

## Files

| Path | Purpose |
|------|---------|
| `SKILL.md` | The Claude Code skill (`/session-refresher`). |
| `scripts/refresh.sh` | The anchor ping — one minimal Haiku call, logs the result. |
| `scripts/install.sh` | Computes the schedule, renders the plist, loads the agent. |
| `scripts/uninstall.sh` | Unloads and removes the agent. |
| `templates/com.sessionrefresher.anchor.plist.tmpl` | launchd plist template. |

---

## Notes & gotchas

Running `claude` headless from a background `launchd` agent is fussier than it looks. The exact
flags in `refresh.sh` were each chosen to prevent a specific failure, all verified on real runs:

- **`--setting-sources ''`** — loads no settings layers, so your `SessionStart` hooks don't run.
  A hook that touches the network or keychain (e.g. a `git`-based memory sync) blocks forever in a
  background context and hangs the whole ping until it times out.
- **`--strict-mcp-config`** — loads zero MCP servers. Interactively-authenticated connectors
  (e.g. the claude.ai ones) can't refresh OAuth headlessly and would otherwise hang.
- **No `--bare`** — it *would* skip hooks, but it also skips keychain/credential reads, so the
  call fails auth (`Not logged in`) and never counts against your window — defeating the purpose.
- **Runtime script lives under `~/Library`** — `launchd` refuses to execute scripts inside
  `~/Documents`/`~/Desktop`/`~/Downloads` (macOS TCC: `Operation not permitted`). `install.sh`
  copies the ping to `~/Library/Application Support/SessionRefresher/` and points the agent there.
- Output is written to a temp file, not captured via `$(...)`, because a detached `claude` helper
  can hold a capture pipe open and make the shell block on EOF.

Other notes:

- The pings run in the background even when Claude Code is closed (that's `launchd`'s job).
- Manually running `refresh.sh` once opens a window *now* (off your anchor); the next scheduled
  ping re-aligns you, and the daily calendar keeps you anchored regardless.
- Each ping appends to the log; if a run ever hangs it is killed after `SR_TIMEOUT` (120s) and
  logged with a non-zero exit so you can spot it.

## License

MIT — see [LICENSE](LICENSE).

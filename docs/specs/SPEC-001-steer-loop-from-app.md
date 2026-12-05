# SPEC-001: Steer a loop from the app

Status: draft
Lane: normal
Depends on: none

## Problem

Foreman watches a loop but cannot start or stop one, and it cannot show what an agent is doing. The owner leaves the app for a terminal to do both. The main session (roadmap group 4) needs a loop it can start and stop first.

## Source of truth

- `apps/foreman/ROADMAP.md`: group 3 "Start and stop a project's loop", group 2 "The loop reads your copy without a line typed by hand", group 1 "Open an agent to watch it". Its goal section: agents are watched, never typed to.
- The owner's scope decision on PR #14 (smaller scope, this redraft).
- `apps/foreman/src/` and `README.md`: the screens as built. `docs/design/` has no file for this app (Owner decisions, 1).
- `.agents/skills/run-tickets/`: `orchestrator.sh`; `agent.sh` (handles `rex:`, `tmux:`, `plain:`; a plain agent's log is `$TMPDIR/run-tickets/<key>.log`; a tab does not inherit the starter's environment, see #15); `SKILL.md` ("The driver ends when your session ends").
- TK-7 (#16, open): codex and opencode agents get a tab.

## Pinned contract

Start (Overview, `S`):

- Opens a tab `<project> orchestrator` in the repo running `env <vars> bash <skill dir>/orchestrator.sh "/run-tickets"`: `rex window new --json` when a Rex session is known (`REX_SESSION`, else the session of `$REX_BLOCK`), `tmux new-window -P -F '#{pane_id} #{pane_pid}'` under tmux.
- `<vars>` is exactly: `REX_SESSION` (under Rex), `RUN_TICKETS_STATE_DIR=<the project's loop folder>`, `RUN_TICKETS_CONFIG=<the owner's copy>` when it exists, and `RUN_TICKETS_FLAGS` when the app has it. No `BOARD_*`: the repo's own `board.sh` names its board (Owner decisions, 3).
- Refused with a one-line reason, nothing opened: a driver runs for the repo; the orchestrator started in this run is still open; Config has unsaved changes; no repo or no `orchestrator.sh`; no Rex session and no tmux.
- The app keeps in memory, for this run only: the tab handle (and the pane pid under tmux), the config passed (copy path, the repo's `agents.toml`, or the built-in defaults when neither exists).

Stop (Overview, `X`):

- Only for an orchestrator started in this run that the app can still identify: the Rex block still exists, or the tmux pane still exists with the same pane pid. Otherwise `the app did not start this loop, or cannot find its tab: nothing stopped`, and nothing is signalled or closed.
- Asks `stop the loop of <project>? y/n`, checks the tab again on `y`, and closes it. The driver ends with its session. Agents keep running.
- Driver still running 10 s later: `driver pid <n> still runs: stop it from a terminal`. Nothing else is killed.

Overview driver line adds, for the loop started in this run: `orchestrator open, driver pid <n>` and `orchestrator open, no driver yet`. The three lines shown today stay.

Config view: while the orchestrator started in this run is open, `The running loop reads: <copy path | the repo's agents.toml | the loop's built-in defaults>`. A driver the app did not start: `started outside the app: which file it reads is not known`.

Watch an agent (Tickets view and Overview "In flight"):

- `w` watches the selected ticket's implementer, `W` its reviewer, from the `loop-handles.json` entry whose `tid` is the ticket's id. No handle: `no <role> for <id>`.
- The Watch view shows, refreshed every second: `rex capture -s <block> -b <block> --trim` for `rex:`, `tmux capture-pane -p -t <pane>` for `tmux:`, the last screen of lines of the log for `plain:`. Gone: `<id> <role> is gone`.
- Esc goes back to the view it came from. Every other key is ignored. Nothing typed reaches the agent.
- Any harness: today a codex or opencode agent has a `plain:` handle and shows its log. Once TK-7 gives it a `rex:` or `tmux:` handle it shows by capture. TK-3 needs nothing from TK-7.

Open (Overview "Needs you", `o`): `open https://github.com/<slug>/pull/<n>`, or `/issues/<issue>` with no PR. No slug: `no GitHub repo known for <project>`.

Out of scope: typing to any agent, merging or sending back from the app, and any change to the kit's scripts. Passing a line down belongs to the main session spec.

## Owner decisions

1. **No design file.** Take the keys (`S`, `X`, `w`, `W`, `o`, Esc) and the copy above as the UI contract, checked by test screens and PR shots? Recommended: yes. Alternative: a design file first.
2. **First prompt.** Start the orchestrator with `/run-tickets` so the driver starts untouched? Recommended: yes. Alternative: no prompt.
3. **Board.** Pass no `BOARD_*`, so each repo's `board.sh` default names its board? Recommended: yes; this repo's still says `your-login` and must be set before TK-5. Alternative: pass the app's `BOARD_*`, one board for every project.

## Open questions

- Does closing the orchestrator tab end the driver? `SKILL.md` says so. TK-5 settles it; if not, Stop reports the pid and does nothing more.
- Does a driver started this way read `RUN_TICKETS_CONFIG`? TK-5 settles it by the model the agents run.
- `rex capture` with a block id as the session works on this Mac (checked by hand on the drafter's own tab); a tab in another Rex session is checked in TK-5.

## Must not change

No earlier spec. What the app does today stays: no repo file written, the owner's copy as the only file the app writes, the current views, keys, `--status` output and driver lines.

## Verification

- Unit (`cargo test`, in `scripts/test.sh`): fake `rex` and `tmux` on `PATH` that run the pane command and record every call; a fake claude (`RUN_TICKETS_CLAUDE`) that records its `--model` and environment. Tests: the exact `<vars>` with and without a copy and with `BOARD_*` in the app's environment; each refusal; stop of a live tab, a gone tab, a tmux pane with another pid, and an app restart; a driver still running after stop; each Config line; Watch for each handle kind, a gone agent, and that the fakes saw only capture calls while keys were pressed; the two `open` URLs.
- UI: `TestBackend` screens for the new driver lines, the stop prompt and messages, and Watch with content, empty and gone.
- Live (TK-5): this repo in Rex, board set. Start from the app with a copy that names a non-default model, see the agents run it and Config name the copy; watch an implementer and a reviewer; open a row; stop, see the driver gone and the agents still answer `agent.sh busy`.
- Negative control: the start drops `RUN_TICKETS_CONFIG` while a copy exists; the fake claude receives the repo file's model and the start test goes red.

## Tickets

- TK-1 start, stop, driver lines. Done when the start, refusal and stop tests pass, with the negative control.
- TK-2 Config line. Done when the Config tests pass.
- TK-3 Watch view. Done when the Watch tests pass.
- TK-4 open a row in the browser. Done when the `open` tests pass.
- TK-5 live run, README and roadmap updated. Done when its proof file records each live step and answers the open questions.

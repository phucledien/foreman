# SPEC-001: Steer a loop from the app

Status: draft
Lane: normal
Depends on: none

## Problem

Foreman watches a loop but cannot start or stop one. The main session (roadmap group 4) needs both.

## Source of truth

`apps/foreman/ROADMAP.md` (group 3 "Start and stop a project's loop", group 2 "The loop reads your copy"); the owner's decisions on PR #14; `apps/foreman/src/` as built; the kit's `orchestrator.sh` (execs claude), `agents.py` `load`, `loop.py` `add_to_board` and `scripts/board.sh`. Checked on this Mac: a Claude Code background task's parent is the session's `claude`.

## Pinned contract

**Bind.** The app's environment names one board (`BOARD_OWNER`, `BOARD_OWNER_KIND`, `BOARD_NUMBER`) and the one repo it serves (`FOREMAN_BOARD_REPO=<owner>/<repo>`). The operator keeps that board to that repo's issues and sets `BOARD_OWNER_KIND=orgs` for an organization: `loop.py` puts it verbatim in `/<kind>/<owner>/projectsV2/<n>/items`, default `users`. A project's GitHub slug counts only for an `origin` at `github.com` (`https://github.com/<o>/<r>` or `git@github.com:<o>/<r>`, `.git` optional).

**Start** (Overview, `S`) opens one tab `<project> orchestrator` in Rex or tmux running `orchestrator.sh "/run-tickets"`.

- Refused, one line, nothing opened: the project is starting or open in this run; a driver runs for the repo; unsaved Config; no repo or no `orchestrator.sh`; no Rex and no tmux; board unset or `your-login`; slug not `FOREMAN_BOARD_REPO`.
- The child has no inherited `RUN_TICKETS_*` or `BOARD_*`. It gets `RUN_TICKETS_STATE_DIR` (the loop folder), `RUN_TICKETS_CONFIG` (only when the owner's copy exists), the app's `RUN_TICKETS_FLAGS` and `BOARD_*`, and `REX_SESSION` under Rex.
- `S` reserves the project: driver line `orchestrator starting`. The tab writes its pid (kept through `exec`) to `$TMPDIR/foreman/<token>.pid`, a token per start, read once and deleted. With it within 10 s (Owner decisions, 5) the project is *open*. Else `start failed: <reason>`, and the next `S` is allowed only when one of two conditions holds: (a) the terminal confirmed that no pane was created, or (b) the identified pane is confirmed gone (closed by the app). When either is uncertain, including a pane id that arrives after the timeout, the reservation stays held for this run: `start failed: cannot confirm the tab is gone`.
- The app keeps, for this run: terminal (Rex server or tmux socket), block or pane id, pid and start time, and the config source: the copy's path, else `the kit's agents.toml` when the skill folder has one, else `built-in defaults`. A later save does not change it.

**Ours.** A driver is ours when its parent chain reaches the recorded pid and that pid still has its start time. The launch is still in its pane when: Rex, the block exists (opened without `--keep-open`, ids never reused); tmux, the pane's `pane_pid` is the pid; both, the pid is alive with its start time.

**Stop** (Overview, `X`). No launch record in this run (also after an app restart): `cannot confirm the tab this app started: nothing stopped`, with no close or signal call. Otherwise it asks `stop the loop of <project>? y/n`. On `y`: confirm the launch is still in its pane, note the ours driver's pid and start time, close that one block or pane (never its window or siblings).

- Not confirmed: `cannot confirm the tab this app started: nothing stopped`. Close fails: `could not close the tab: <reason>`.
- The noted driver, same pid and start time, alive 10 s later: `driver pid <n> still runs: stop it from a terminal`. No driver was ours: `tab closed; no driver of ours was seen`. Agents keep running.

**Driver line and Config**, first match wins. A driver that is ours: `orchestrator open, driver pid <n>`, Config `The running loop reads: <source>`. Any other live driver: today's `driver running (pid <n>)`, Config `which file this driver reads is not known`. Open, no driver: `orchestrator open, no driver yet` (Config `starting: no driver yet`), or `orchestrator open, driver ended` once ours has ended (Config `the loop started here has ended`). Else today's lines.

**Open** (Overview, `o`, a selected waiting row only): its PR, else its issue, on `github.com/<slug>`. No number: `no PR or issue known for <id>`. No slug: `no GitHub repo known for <project>`, no browser call. Failure: `could not open <url>`.

Out of scope: typing to agents, merging, sending back, checking what the board holds, kit script changes. Watching an agent is a follow-up spec; it must take Rex liveness from evidence the process runs and show unknown without it, since the kit opens agent tabs with `--keep-open`.

## Owner decisions

Decided on PR #14, as recommended: (1) keys `S`, `X`, `o`, this copy and the 10 s stop wait are the UI contract, no design file; (2) first prompt `/run-tickets`; (3) one board bound to one repo by `FOREMAN_BOARD_REPO`; (4) Watch moves to its own spec.

Open:

5. **Start timeout.** Wait 10 s for the tab's pid? Recommended: yes. Alternative: 30 s, for a slow Rex start.
6. **Length.** About 1,200 words (124 lines at 100 columns): accepted by the owner on PR #14, no further cuts. Alternative not taken: move Open (TK-3) to the Watch spec.

## Open questions

Both settled by TK-4's record. Is the started driver ours? If not, the group 2 box "The loop reads your copy" stays open. Does closing the tab end the driver? If not, the group 3 box "Start and stop a project's loop" stays open.

## Must not change

No earlier spec. No repo file written; outside its temp handoff file the app writes only the owner's copy; views, keys, `--status`, the four driver lines and the slug used elsewhere stay.

## Verification

- `cargo test` with fake `rex`, `tmux` and claude, one test per bullet of the contract, plus: stale `BOARD_JSON`, `RUN_TICKETS_CONFIG` and a model override in the tab's environment; two repos with the same issue number; a non-GitHub origin with the bound path (no Start, no Open); a second `S` before handoff; when the next `S` is allowed: after (a), after (b), and refused after a failed cleanup and after a late pane id; `X` with no record and after restart (no close or signal call); an open orchestrator with another live driver; `BOARD_OWNER_KIND=orgs` giving `orgs/<owner>/projectsV2/<n>/items`; stop with a sibling pane left open, a replaced pane, an old token file, a reused driver pid during the 10 s wait; the three Config sources; an in-flight row on `o`.
- `TestBackend` screens and PR shots of each new line, Config and the stop prompt.
- Negative control: copy model `copy-model`, kit file `repo-model`; start drops `RUN_TICKETS_CONFIG`; the fake claude under the real `orchestrator.sh` records `repo-model` and the test fails.

## Tickets

- TK-1 Bind, Start, Stop, driver line. TK-2 Config line. TK-3 Open. Each done when its tests pass, TK-1 with the negative control.
- TK-4 Live run on the bound repo with claude agents, started with `S`, one ticket waiting on the owner (a PR touching an owner path) and another in flight through Stop. Done when the proof file shows: `S` starting it; the agents run the copy's model; Config naming that copy's exact path, or the not-known line; `o` brings the browser to that PR; the driver pid before Stop and after; the same agent pids alive after Stop; README and roadmap updated. "Not known" or a surviving driver passes if recorded, with its box left open. "Proven beside a real loop" stays open.

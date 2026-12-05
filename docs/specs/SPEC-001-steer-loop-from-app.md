# SPEC-001: Steer a loop from the app

Status: draft
Lane: normal
Depends on: none

## Problem

Foreman watches a loop but cannot start or stop one, or show what an agent is doing. The main session (roadmap group 4) needs a loop it can start and stop first.

## Source of truth

- `apps/foreman/ROADMAP.md`: group 3 "Start and stop a project's loop", group 2 "The loop reads your copy", group 1 "Open an agent to watch it". Agents are watched, never typed to.
- The owner's scope decision on PR #14.
- `apps/foreman/src/` as built: four driver lines (`ui.rs` `driver_line`), `driver_for`, the Overview rows (waiting, then in flight).
- `.agents/skills/run-tickets/`: `orchestrator.sh`, `agent.sh` (handles, `busy` exits 0, 1 or 3, panes kept open after exit), `agents.py`, `loop.py` (`add_to_board` reads `BOARD_*` itself); `scripts/board.sh`. Both board readers default to `your-login`.
- TK-7 (#16, open): codex and opencode agents get a tab.

## Pinned contract

**Start** (Overview, `S`) opens a tab `<project> orchestrator` in the repo, in Rex or tmux, running the kit's `orchestrator.sh "/run-tickets"`.

- The child has no inherited `RUN_TICKETS_*` or `BOARD_*` name. It gets only: `RUN_TICKETS_STATE_DIR` (the project's loop folder), `RUN_TICKETS_CONFIG` (the owner's copy, only when it exists), the app's `RUN_TICKETS_FLAGS` when set, `BOARD_OWNER`, `BOARD_OWNER_KIND`, `BOARD_NUMBER` (Owner decisions, 3), and `REX_SESSION` under Rex.
- Refused with a one-line reason, nothing opened: a driver runs for the repo; this run's orchestrator is open; Config has unsaved changes; no repo or no `orchestrator.sh`; no Rex and no tmux; `BOARD_OWNER` unset or `your-login`.
- Each start has its own token. The tab writes the pid it execs into a file named by that token; the app keeps, in memory for this run: the terminal (Rex server or tmux socket), the tab id, that pid and its start time.

**Stop** (Overview, `X`) asks `stop the loop of <project>? y/n`.

- On `y` the app checks again that the same terminal still has the same tab and that the recorded pid is alive with the same start time; then it closes the tab. Any check fails: `cannot confirm the tab this app started: nothing stopped`, nothing closed or signalled. No start in this run: the same line.
- Agents keep running. The driver still running 10 s later: `driver pid <n> still runs: stop it from a terminal`.

**Driver line.** The four lines today stay. While this run's tab is open the line reads `orchestrator open, driver pid <n>` when the driver is *ours* (its parent chain reaches the recorded pid), `orchestrator open, no driver yet`, or `orchestrator open, driver ended`.

**Config view** names a file only on a positive match: `The running loop reads: <copy path | the repo's agents.toml | built-in defaults>` while the driver is ours. Otherwise: `starting: no driver yet`, `the loop started here has ended`, or, for any other driver, `started outside the app: which file it reads is not known`.

**Watch** (Tickets view and Overview "In flight"): `w` the selected ticket's implementer, `W` its reviewer, by `tid` in `loop-handles.json`.

- Shows the last lines of the agent's screen that fit the view (`rex:` and `tmux:` by capture, `plain:` from its log), trailing blank lines dropped, refreshed every second.
- Header: `<id> <role> working | waiting | ended` from `agent.sh busy`. Ended keeps the last screen. Empty: `nothing on screen yet`. A capture that fails or takes over 2 s: `cannot read the screen: <reason>`, last screen kept.
- Capture never blocks keys. Esc returns to the view it came from at once; other keys do nothing; nothing typed reaches the agent.
- No handle: `no <role> for <id>`.

**Open** (Overview, `o`) acts on the selected row only if it is a waiting row: its PR, else its issue, in the browser. Neither known: `no PR or issue known for <id>`. Open fails: `could not open <url>`.

Out of scope: typing to agents, merging and sending back, checking what the board holds, changing kit scripts.

## Owner decisions

1. **UI contract.** Keys `S X w W o` Esc, the copy above, and the timings (1 s refresh, 2 s capture limit, 10 s stop wait) as the contract, checked by test screens and PR shots? Recommended: yes. Alternative: a design file first.
2. **First prompt** `/run-tickets`? Recommended: yes. Alternative: none.
3. **Board.** Start passes the app's own `BOARD_*` to both board readers and refuses without them? Recommended: yes, one board for all projects for now. Alternative: a board per project saved beside the owner's copy.
4. **Length.** This is about 1,100 words, past one to two screens. Move Watch (TK-3, roadmap group 1, independent of start and stop) to its own spec? Recommended: yes, which halves this one. Alternative: keep it here at this length, or defer only TK-4.

## Open questions

- Is a Claude background task a descendant of its session's process? Without it no driver is ever ours: Config says not known. TK-5.
- Does closing the tab end the driver? If not, Stop reports the pid. TK-5.
- Watch through a block id from another Rex session (the Rex guide says a block id works where a session goes). TK-5.

## Must not change

No earlier spec. The app writes no repo file; the owner's copy stays the only file it writes; views, keys, `--status` and the four driver lines stay.

## Verification

- `cargo test` with fake `rex`, `tmux` and claude: the child's exact `RUN_TICKETS_*` and `BOARD_*` with stale `BOARD_JSON`, `RUN_TICKETS_CONFIG` and a model override in the tab's environment, with and without a copy; each refusal; stop of a live tab, a closed tab, a replaced tab, a relaunch with an old token file, a restarted app; each driver and Config line, with an outside driver started after ours ended; Watch for each handle kind, empty, ended, failing and slow capture with Esc; open for PR, issue, neither, failure, and an in-flight row selected.
- UI: `TestBackend` screens of each new line, Config, the stop prompt and Watch; PR shots of the same.
- Negative control: the copy names model `copy-model`, the repo file `repo-model`; start drops `RUN_TICKETS_CONFIG`; the fake claude run by the real `orchestrator.sh` records `repo-model` and the test fails.
- Live (TK-5): see Tickets.

## Tickets

- TK-1 Start, Stop, driver line. Done when its tests and the negative control pass.
- TK-2 Config line. Done when its tests pass.
- TK-3 Watch. Done when its tests pass.
- TK-4 Open. Done when its tests pass.
- TK-5 Live run. Done when its proof file shows, on one Ready ticket with a review open and a waiting row: start from the app with a copy model, the agents run that model and Config names the copy; Watch on a Claude, a codex and an opencode agent and on one from another Rex session; open; the driver pid before Stop gone after it while the agent handles still answer `busy`; the open questions answered. README and roadmap boxes ticked for what it showed. The "Proven beside a real loop" box stays open.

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
- Checked on this Mac: a Claude Code background task's process has the session's `claude` process as its parent, and `claude`'s parent is the Rex server.

## Pinned contract

**Start** (Overview, `S`) opens a tab `<project> orchestrator` in the repo, in Rex or tmux, running the kit's `orchestrator.sh "/run-tickets"`.

- The child has no inherited `RUN_TICKETS_*` or `BOARD_*` name. It gets only: `RUN_TICKETS_STATE_DIR` (the project's loop folder), `RUN_TICKETS_CONFIG` (the owner's copy, only when it exists), the app's `RUN_TICKETS_FLAGS` when set, `BOARD_OWNER`, `BOARD_OWNER_KIND`, `BOARD_NUMBER` (Owner decisions, 3), and `REX_SESSION` under Rex.
- The board serves one repo: `FOREMAN_BOARD_REPO=<owner>/<repo>` in the app's environment. Start runs only for the project whose GitHub slug is that repo, because the driver reads a Ready row's issue number in its own repo.
- Refused with a one-line reason, nothing opened: a driver runs for the repo; this run's orchestrator is open; Config has unsaved changes; no repo or no `orchestrator.sh`; no Rex and no tmux; `BOARD_OWNER` unset or `your-login`; `FOREMAN_BOARD_REPO` unset or not this project's slug.
- Each start has its own token. The tab writes its pid (kept through `exec` to claude) into `$TMPDIR/foreman/<token>.pid`, which the app reads once and deletes. The app keeps, in memory for this run: the terminal (Rex server or tmux socket), the tab id, that pid and its start time, and the config source passed at Start (a later save does not change it).
- The tab still hosts this launch when: under Rex, the block id still exists (the tab is opened without `--keep-open`, so it closes when its program exits, and block ids are never reused); under tmux, the pane exists and its `pane_pid` is the recorded pid; and in both, the pid is alive with the recorded start time.

**Stop** (Overview, `X`) asks `stop the loop of <project>? y/n`.

- On `y` the app checks again that the tab still hosts this launch, then closes it. Any check fails: `cannot confirm the tab this app started: nothing stopped`, nothing closed or signalled. No start in this run: the same line.
- Agents keep running. The driver still running 10 s later: `driver pid <n> still runs: stop it from a terminal`.

**Driver line.** The four lines today stay. While this run's tab is open the line reads `orchestrator open, driver pid <n>` when the driver is *ours* (its parent chain reaches the recorded pid, checked with its start time), `orchestrator open, no driver yet`, or `orchestrator open, driver ended`.

**Config view** names a file only on a positive match: `The running loop reads: <the source kept at Start>` while the driver is ours. Otherwise: `starting: no driver yet`, `the loop started here has ended`, or, for any other driver, `started outside the app: which file it reads is not known`.

**Watch** (Tickets view and Overview "In flight"): `w` the selected ticket's implementer, `W` its reviewer, by `tid` in `loop-handles.json`.

- Shows the last lines of the agent's screen that fit the view (`rex:` and `tmux:` by capture, `plain:` from its log), trailing blank lines dropped, refreshed every second.
- Alive or ended, per handle, apart from reading: `rex:` the block exists in the target session; `tmux:` the pane exists and `#{pane_dead}` is 0; `plain:` the pid file's pid is alive with its start time. Ended: header `<id> <role> ended`, last screen kept.
- While alive, the header adds `working` or `waiting` from the screen, as `agent.sh` reads it. Empty: `nothing on screen yet`. A read that fails or takes over 2 s: `cannot read the screen: <reason>`, last screen kept, liveness unchanged.
- Rex calls name the target block's own session (`-s <block id>`), for liveness and capture.
- Capture never blocks keys. Esc returns to the view it came from at once; other keys do nothing; nothing typed reaches the agent.
- No handle: `no <role> for <id>`.

**Open** (Overview, `o`) acts on the selected row only if it is a waiting row: its PR, else its issue, in the browser. Neither known: `no PR or issue known for <id>`. No slug: `no GitHub repo known for <project>`, and no browser call. Open fails: `could not open <url>`.

Out of scope: typing to agents, merging and sending back, checking what the board holds, changing kit scripts.

## Owner decisions

1. **UI contract.** Keys `S X w W o` Esc, the copy above, and the timings (1 s refresh, 2 s capture limit, 10 s stop wait) as the contract, checked by test screens and PR shots? Recommended: yes. Alternative: a design file first.
2. **First prompt** `/run-tickets`? Recommended: yes. Alternative: none.
3. **Board.** Start passes the app's own `BOARD_*` to both board readers, bound to one repo by `FOREMAN_BOARD_REPO`, and refuses otherwise? Recommended: yes, one board and one repo for now. Alternative: a board per project saved beside the owner's copy.
4. **Length.** This is about 1,500 words, past one to two screens. Move Watch (TK-3, roadmap group 1, independent of start and stop) to its own spec? Recommended: yes, which halves this one. Alternative: keep it here at this length, or defer only TK-4.

## Open questions

- Does the driver started by this orchestrator match as ours live? The parent chain was checked on a Claude Code background task, not yet on the driver. If not, TK-2 ships the not-known line and the roadmap box stays open. TK-5.
- Does closing the tab end the driver? If not, Stop reports the pid. TK-5.
- Watch through a block id from another Rex session (the Rex guide says a block id works where a session goes). TK-5.

## Must not change

No earlier spec. The app writes no repo file; outside its own temp handoff file, the owner's copy stays the only file it writes; views, keys, `--status` and the four driver lines stay.

## Verification

- `cargo test` with fake `rex`, `tmux` and claude: the child's exact `RUN_TICKETS_*` and `BOARD_*` with stale `BOARD_JSON`, `RUN_TICKETS_CONFIG` and a model override in the tab's environment, with and without a copy; each refusal; two repos with the same Ready issue number (only the bound one starts); stop of a live tab, a closed tab, a replaced tmux pane while the recorded pid lives, a relaunch with an old token file, a restarted app; each driver and Config line, a save after Start, an outside driver started after ours ended, a reused pid with another start time; Watch for each handle kind: alive, ended with its last prompt still on screen, a dead plain pid, a failing and a slow read with Esc, a block in another session; open for PR, issue, neither, no slug (no browser call), failure, and an in-flight row selected.
- UI: `TestBackend` screens of each new line, Config, the stop prompt and Watch; PR shots of the same.
- Negative control: the copy names model `copy-model`, the repo file `repo-model`; start drops `RUN_TICKETS_CONFIG`; the fake claude run by the real `orchestrator.sh` records `repo-model` and the test fails.
- Live (TK-5): see Tickets.

## Tickets

- TK-1 Start, Stop, driver line. Done when its tests and the negative control pass.
- TK-2 Config line. Done when its tests pass.
- TK-3 Watch. Done when its tests pass.
- TK-4 Open. Done when its tests pass.
- TK-5 Live run. Done when its proof file shows each case, and README and roadmap boxes are ticked for what it showed ("Proven beside a real loop" stays open):
  - A, claude: the bound repo, the copy naming a model, Start from the app; the agents run that model and Config names the copy. One ticket's reviewer is working when Stop is pressed; one ticket waits on the owner (a PR touching an owner path) and `o` opens it. Watch both agents of the reviewed ticket. After Stop the driver pid recorded before is gone, and the same agent pids live and their handles read alive.
  - B, codex and C, opencode (after TK-7): one run each with the copy putting that harness on both roles; Watch its implementer and reviewer.
  - D: a driver started by hand in another Rex session; select one of its tickets and Watch it; Config says it is not known.

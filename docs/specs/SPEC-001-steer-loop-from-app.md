# SPEC-001: Steer a loop from the app

Status: draft
Lane: normal
Depends on: none

## Problem

Foreman watches a loop but cannot start or stop one. The main session (roadmap group 4) needs a loop it can start and stop first.

## Source of truth

- `apps/foreman/ROADMAP.md`: group 3 "Start and stop a project's loop", group 2 "The loop reads your copy".
- The owner's decisions on PR #14 (smaller scope; the escalation).
- `apps/foreman/src/` as built: the four driver lines, `driver_for`, the Overview rows.
- `.agents/skills/run-tickets/`: `orchestrator.sh` (execs claude), `agents.py`, `loop.py` (`add_to_board` reads `BOARD_*` itself); `scripts/board.sh`. Both board readers default to `your-login`.
- Checked on this Mac: a Claude Code background task's process has the session's `claude` as its parent.

## Pinned contract

**Start** (Overview, `S`) opens a tab `<project> orchestrator` in the repo, in Rex or tmux, running the kit's `orchestrator.sh "/run-tickets"`.

- The child has no inherited `RUN_TICKETS_*` or `BOARD_*` name. It gets only: `RUN_TICKETS_STATE_DIR` (the project's loop folder), `RUN_TICKETS_CONFIG` (the owner's copy, only when it exists), the app's `RUN_TICKETS_FLAGS` when set, the app's `BOARD_OWNER`, `BOARD_OWNER_KIND`, `BOARD_NUMBER`, and `REX_SESSION` under Rex.
- The board serves one repo, `FOREMAN_BOARD_REPO=<owner>/<repo>` in the app's environment: the driver reads a Ready row's issue number in its own repo.
- Refused with a one-line reason, nothing opened: a driver runs for the repo; this run's orchestrator is open; Config has unsaved changes; no repo or no `orchestrator.sh`; no Rex and no tmux; `BOARD_OWNER` unset or `your-login`; `FOREMAN_BOARD_REPO` unset or not this project's slug.
- Each start has its own token. The tab writes its pid (kept through `exec` to claude) to `$TMPDIR/foreman/<token>.pid`, which the app reads once and deletes. The app keeps, for this run only: the terminal (Rex server or tmux socket), the tab id, that pid and its start time, and the config source passed (a later save does not change it).
- The tab still hosts this launch when: under Rex, the block still exists (opened without `--keep-open`, so it closes when its program exits; block ids are never reused); under tmux, the pane exists and its `pane_pid` is the recorded pid; in both, the pid is alive with the recorded start time.

**Stop** (Overview, `X`) asks `stop the loop of <project>? y/n`.

- On `y` the app checks again that the tab still hosts this launch, then closes it. A check fails, or no start in this run: `cannot confirm the tab this app started: nothing stopped`, nothing closed or signalled.
- Agents keep running. The driver still running 10 s later: `driver pid <n> still runs: stop it from a terminal`.

**Driver line.** The four lines today stay. While this run's tab is open: `orchestrator open, driver pid <n>` when the driver is *ours* (its parent chain reaches the recorded pid, with its start time), `orchestrator open, no driver yet`, or `orchestrator open, driver ended`.

**Config view** names a file only while the driver is ours: `The running loop reads: <the source kept at Start>`. Otherwise: `starting: no driver yet`, `the loop started here has ended`, or, for any other driver, `started outside the app: which file it reads is not known`.

**Open** (Overview, `o`) acts only on a selected waiting row: its PR, else its issue, in the browser. Neither known: `no PR or issue known for <id>`. No slug: `no GitHub repo known for <project>`, and no browser call. Open fails: `could not open <url>`.

Out of scope: typing to agents; merging and sending back; checking what the board holds; changing kit scripts. Watching an agent (roadmap group 1) is a follow-up spec; it must take Rex liveness from evidence that the process runs, and show unknown without it, because the kit opens agent tabs with `--keep-open`.

## Owner decisions

Decided by the owner on PR #14, as recommended:

1. **UI contract.** Keys `S`, `X`, `o`, the copy above and the 10 s stop wait, checked by test screens and PR shots, with no design file. Alternative not taken: a design file first.
2. **First prompt** `/run-tickets`. Alternative not taken: none.
3. **Board.** The app's `BOARD_*` go to both board readers, bound to one repo by `FOREMAN_BOARD_REPO`. Alternative not taken: a board per project beside the owner's copy.
4. **Length.** Watch moves to its own spec, later.

## Open questions

- Does the driver this orchestrator starts match as ours? TK-5. If not, Config shows the not-known line.
- Does closing the tab end the driver? TK-5. If not, Stop reports the pid.

## Must not change

No earlier spec. The app writes no repo file; outside its temp handoff file the owner's copy stays the only file it writes; views, keys, `--status` and the four driver lines stay.

## Verification

- `cargo test` with fake `rex`, `tmux` and claude: the child's exact environment with stale `BOARD_JSON`, `RUN_TICKETS_CONFIG` and a model override, with and without a copy; each refusal; two repos with the same Ready issue number; stop of a closed tab, a replaced tmux pane while the pid lives, an old token file, a restarted app; each driver and Config line, a save after Start, an outside driver, a reused pid; open for PR, issue, neither, no slug (no browser call), failure, an in-flight row.
- UI: `TestBackend` screens of each new line, Config and the stop prompt; PR shots of the same.
- Negative control: the copy names model `copy-model`, the repo file `repo-model`; start drops `RUN_TICKETS_CONFIG`; the fake claude run by the real `orchestrator.sh` records `repo-model` and the test fails.

## Tickets

- TK-1 Start, Stop, driver line. Done when its tests and the negative control pass.
- TK-2 Config line. Done when its tests pass.
- TK-3 Open. Done when its tests pass.
- TK-4 Live run on the bound repo, claude agents. Done when its proof file records: Start from the app with the copy naming a model, and the model the agents run; what Config says; `o` on a waiting row (a PR touching an owner path); the driver pid before Stop and whether it ends after; the agents still alive after Stop; README and roadmap updated. Config saying not known, or the driver outliving Stop, still passes if recorded, and the matching roadmap box stays open.

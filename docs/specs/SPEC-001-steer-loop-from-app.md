# SPEC-001: Steer a loop from the app

Status: draft
Lane: normal
Depends on: none

## Problem

Foreman watches a loop and edits who runs each role, and nothing else. To start or stop a loop, send a line to an agent, or act on a "Needs you" item, the owner leaves the app for another terminal or the browser. The main session planned next (roadmap group 4) needs these actions to exist first.

## Source of truth

- `apps/foreman/ROADMAP.md`, group 3, and the two open boxes of group 2 about the loop reading the saved config.
- `apps/foreman/README.md` (views, keys, limits) and `apps/foreman/src/`: the screens as built are the only design reference. `docs/design/` has no file for this app (Owner decisions, 1).
- `.agents/skills/run-tickets/orchestrator.sh`, `agent.sh` (`tell`, exit codes, the rex, tmux and plain tools), `SKILL.md` (the driver, its state dir, its environment), `scripts/pr-merge.sh` (`--wait`, `--allow-ci-change=<sha>`, exit 4).

No material outside `main` is relied on.

## Pinned contract

Start and stop (Overview view):

- `S` starts the selected project's orchestrator: `bash <skill dir>/orchestrator.sh "/run-tickets"` with the repo as working directory, in a new tab labelled `<project> orchestrator`, opened the way `agent.sh` opens a tab: `rex window new` when a Rex session is known, `tmux new-window` under tmux.
- The Rex session is `REX_SESSION`, else the one `rex block inspect "$REX_BLOCK"` names. Its environment adds `REX_SESSION`, `RUN_TICKETS_STATE_DIR=<the project's loop folder>`, and `RUN_TICKETS_CONFIG=<own copy>` when the owner's copy exists. With no copy, `RUN_TICKETS_CONFIG` is removed from it. Everything else, `BOARD_OWNER`, `BOARD_NUMBER` and `RUN_TICKETS_FLAGS` included, comes from the app's own environment unchanged.
- `S` refuses, with a one-line message and nothing started, when: a driver already runs for the repo; an orchestrator the app started is still open; the Config view has unsaved changes; the repo has no `orchestrator.sh`; or no Rex session and no tmux is found (plain mode has no tab to open).
- On start the app writes `<loop folder>/foreman-orchestrator.json`: the tab handle (`rex:<block>` or `tmux:<pane>`), the config file passed (or `repo`), and the start time. This is the second file the app writes.
- The Overview header shows one of: `orchestrator open, driver pid <n>`, `orchestrator open, no driver yet`, `driver pid <n>` (started outside the app), `no driver`.
- `X` asks `stop the loop of <project>? y/n`. On `y`: SIGTERM to the driver pid, then close the tab the app recorded, then delete the record. Agents keep running, as `SKILL.md` says of a stopped driver. Any key but `y` cancels.

Config view (group 2):

- When the record exists it says `The running loop reads: <path>` or `The running loop reads: the repo's agents.toml`. With a driver and no record it says `started outside the app: which file it reads is not known`.

Send a line (Overview "In flight" and Tickets view):

- `t` opens a line for the selected ticket's implementer, `T` for its reviewer, handles read from `loop-handles.json`. Enter runs `bash <skill dir>/agent.sh tell <handle> <line>` in the repo with the same `REX_SESSION`. Esc or an empty line sends nothing.
- Exit 0: `sent to <id> <role>`. Exit 1: `not sent: the agent is busy or shows a dialog`. Exit 3: `not sent: the agent is gone`. No handle for that role: `no <role> for <id>`. Any other exit: `not sent:` and the first line of its output.
- A sent line appends `HH:MM:SS foreman told <id> <role> (<n> chars)` to `loop.log`, one write, append mode. The text itself is not logged. The parser skips a line whose first word is `foreman` for a ticket's phase and for the loop's done state.

Answer from "Needs you" (Overview rows):

- `m` (a row with a PR) reads the PR's head sha from GitHub over REST and asks `merge PR #<n> at <sha7>? y/n`. On `y` it runs `bash scripts/pr-merge.sh --wait --allow-ci-change=<that sha> <n>` in the repo, off the UI thread, one merge at a time; the row shows `merging`. Exit 0: `merged #<n>`. Exit 4: `GitHub rate limit: try again in a few minutes`. Another refusal: its first line. `q` while a merge runs asks first.
- `b` opens a line for a note. Enter posts it as a PR comment over REST (`gh api repos/{owner}/{repo}/issues/<n>/comments`) whose first line is `TK-OWNER sent back`, then tells the implementer: `The owner sent PR #<n> back. Read the newest "TK-OWNER sent back" comment, do what it asks, push, then stop and wait.` A failed post tells no one. A failed tell says `note posted, agent not told:` and why. The row stays in "Needs you".
- `o` runs `open https://github.com/<slug>/pull/<n>`, or `/issues/<issue>` for a row with no PR.

Out of scope: starting a loop for a project the app does not list yet, the chat pane and main session, the plan flow, releases, and any change to `loop.py` or `agent.sh`.

## Tickets

Rows in `docs/plan.md`. All touch `apps/foreman/src/`, so they run one at a time.

- TK-1 start and stop. Done when the start, record, header and stop tests pass against the fakes, with the negative control above.
- TK-2 Config view line. Done when a test shows each of the three lines for a record with a copy, a record without one, and a driver with no record.
- TK-3 send a line. Done when a test shows each exit's message and the `loop.log` line, and a parser test shows a `foreman` line changes no phase.
- TK-4 merge. Done when a test shows the confirm with the sha, the `pr-merge.sh` arguments, the `merging` row, and the messages for exits 0, 4 and 1.
- TK-5 send back and open. Done when tests show the comment body, the tell text, the failed post and failed tell messages, and both URLs.
- TK-6 live run. Done when its proof file records each step of the integration run against GitHub, the open questions are answered in `docs/implementation-notes/SPEC-001-steer-loop-from-app.md`, and the README and roadmap say what is built.

## Owner decisions

1. **No design file.** Build without one, the keys and copy above being the contract and PR shots the check? Recommended: yes. Alternative: add a `docs/design/` file for these states first.
2. **Merging a PR that changes `scripts/`, `.github/` or `.githooks/`.** Treat the `y` on a confirm that shows the head sha as the owner's review and pass `--allow-ci-change=<sha>`? Recommended: yes, since `pr-merge.sh` still refuses a push after that sha. Alternative: never pass it, and merge those PRs from a terminal.
3. **Permission flags.** Take `RUN_TICKETS_FLAGS` only from the app's environment? Recommended: yes. Alternative: a Config row the app saves.
4. **First prompt.** Start the orchestrator with `/run-tickets`, so the driver starts with no typing? Recommended: yes. Alternative: start it with no prompt and let the owner type.
5. **Data kept on device.** A second file, `foreman-orchestrator.json`, in the loop folder under `$TMPDIR`, and `loop.log` lines that log a send without its text. Recommended: as pinned. Alternative: keep the text of each send in the log.
6. **After a send back.** The ticket stays with the owner and the driver does not run review rounds on it again? Recommended: yes for this spec. Alternative: a later spec changes `loop.py` to hand it back to the loop.

## Open questions

- Does the driver the orchestrator starts as a background task see `RUN_TICKETS_CONFIG` and `REX_SESSION`? `SKILL.md` says a background task gets the session's environment; the live run (TK-6) settles it by the config the started agents report.
- Does `agent.sh tell` reach a `rex:` handle from the app's process, and a `plain:` codex or opencode agent? Only fakes have been run. TK-6 settles the rex case; a real codex agent waits for group 2's open box.
- How long `pr-merge.sh --wait` runs its local checks on a real PR, and whether the UI stays usable meanwhile. TK-6 settles it.

## Must not change

- No earlier spec exists. What the app pins today stays: the repo is never written, the copy at `~/.config/foreman/<project>/agents.toml` is the only config written, the views, keys and `--status` output in `apps/foreman/README.md`.
- The kit's interfaces: `orchestrator.sh` arguments, `agent.sh tell` exit codes, `pr-merge.sh` flags and exits, the `loop.log` lines the driver writes.

## Verification

- Unit (`cargo test` in `apps/foreman`, run by `scripts/test.sh`): fake `rex`, `tmux`, `gh` and `open` on `PATH`, `RUN_TICKETS_CLAUDE` naming a fake claude, a temp repo with a fake `scripts/pr-merge.sh`. Each records its arguments and environment; the tests assert the command lines, the environment (with and without an own copy), every refusal, every exit code's message, the record file and the `loop.log` line.
- Integration: TK-6, a live loop on this repo in Rex: start from the app, see a driver pid, tell an agent and see it act, open a row, merge an owner PR, stop, and compare with GitHub.
- UI: `TestBackend` screens for each confirm, `merging`, each message, and the four Overview header lines, in the app's one theme; terminal shots of the live run attached to its PR.
- Negative control: the start passes no `RUN_TICKETS_CONFIG` while an own copy exists. The fake claude records an environment without it, and the start test goes red.

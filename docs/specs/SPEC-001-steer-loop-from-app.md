# SPEC-001: Steer a loop from the app

Status: draft
Lane: normal
Depends on: none

## Problem

Foreman watches a loop and edits who runs each role, and nothing else. To start or stop a loop, send a line to an agent, or act on a "Needs you" item, the owner leaves the app for another terminal or the browser. The main session planned next (roadmap group 4) needs these actions to exist first.

## Source of truth

- `apps/foreman/ROADMAP.md`: group 3, and the group 2 box "The loop reads your copy without a line typed by hand" (one box, two outcomes: the started loop uses the saved file, and Config says which file it reads).
- `apps/foreman/README.md` and `apps/foreman/src/`: the screens as built. `docs/design/` has no file for this app, so the keys and copy below are proposals (Owner decisions, 1).
- `.agents/skills/run-tickets/`: `orchestrator.sh`, `agent.sh` (`tell`, `busy`, exit codes), `agents.py` (config lookup), `loop.py` (`loop-handles.json`, the `owner` mark), `SKILL.md`. `scripts/pr-merge.sh` (`--wait`, `KIT_MERGE_HEAD_COMMIT`, `--allow-ci-change`, exit 4).

No material outside `main` is relied on.

## Pinned contract

Roots: the loop folder is `<--state-root>/<project>-loop`, the owner's copy `<--config-root>/<project>/agents.toml`, as today.

Start (Overview, `S`):

- Runs `bash <skill dir>/orchestrator.sh "/run-tickets"` in the repo, in a new tab `<project> orchestrator`: `rex window new` when a Rex session is known (`REX_SESSION`, else the session `rex block inspect "$REX_BLOCK"` names), `tmux new-window` under tmux.
- Its environment is the app's, plus `REX_SESSION` and `RUN_TICKETS_STATE_DIR=<loop folder>`, plus `RUN_TICKETS_CONFIG=<own copy>` when it exists; `RUN_TICKETS_CONFIG`, `BOARD_OWNER` and `BOARD_NUMBER` are removed otherwise, so each repo's `board.sh` uses its own board (Owner decisions, 3).
- Refused, nothing started, with a one-line reason: any driver runs for the repo; the recorded tab is open; Config has unsaved changes; no repo or no `orchestrator.sh`; no Rex session and no tmux.
- Writes `<loop folder>/foreman-orchestrator.json`: `handle` (`rex:<block>` or `tmux:<pane>`), `config` (the copy's path, `repo` for the repo's `agents.toml`, or `defaults` when neither file exists, as `agents.py` falls back), `started` (epoch seconds), `driver` (empty).

Which driver is the app's:

- The tab is open when `rex block inspect` or `tmux display-message -t <pane>` succeeds on the handle.
- On each read, a driver found for the repo (`driver_for`, as today) whose process start time (`ps -o lstart=`) is at or after `started` is recorded as `driver`: pid and start time. A driver that started before is external.
- A recorded driver counts only while a process with that pid has that start time.
- A record whose tab is closed and whose driver is gone or never came is deleted on read.

Overview driver line, one of: `orchestrator open, driver pid <n>`; `orchestrator open, no driver yet`; `orchestrator tab closed, driver pid <n>`; `driver pid <n>, started outside the app`; and the three lines shown today, `driver ended: LOOP DONE`, `no driver running for this repo`, `repo not found, driver not checked`.

Stop (Overview, `X`):

- With no recorded driver and no open tab: `nothing the app started is running`. With only an external driver: `this driver was started outside the app: stop it from its own session`.
- Otherwise asks `stop the loop of <project>? y/n`; any key but `y` cancels. On `y`: SIGTERM to the recorded driver, wait up to 5 s, then close the tab. Agents keep running, as `SKILL.md` says of a stopped driver.
- Outcomes: `stopped` and the record deleted; `driver pid <n> did not exit`, record kept; `driver stopped, tab not closed: <why>`, record kept with `driver` empty.

Config view: with a record, `The running loop reads: <path>`, `the repo's agents.toml` or `the loop's built-in defaults`. With a driver and no record: `started outside the app: which file it reads is not known`. With no driver, nothing new.

Send a line (Overview "In flight", Tickets view; `t` implementer, `T` reviewer):

- The ticket maps to the `loop-handles.json` entry whose `tid` is its id, and to that entry's `impl` or `review`. No entry or an empty field: `no <role> for <id>`, no line opened.
- Enter runs `bash <skill dir>/agent.sh tell <handle> <line>` in the repo. For a `rex:` handle `REX_SESSION` is the handle's block id, so a tab started outside the app is reached. Esc or an empty line sends nothing.
- Exit 0: `sent to <id> <role>`. 1: `not sent: the agent is busy or shows a dialog`. 3: `not sent: the agent is gone`. Other: `not sent:` and the first output line.
- A send appends `HH:MM:SS foreman told <id> <role> (<n> chars)` to `loop.log` in one append write; the text is not logged. It shows in the Log view and in the ticket's lines in the Tickets view. A line whose first word after the time is `foreman` changes no ticket's phase and does not clear `LOOP DONE`.

"Needs you" rows (Overview):

| Row | `m` merge | `b` send back | `o` open |
|---|---|---|---|
| `OWNER MERGE`, PR | yes | yes | PR |
| `NEED HUMAN`, PR | yes | yes | PR |
| `NEED HUMAN`, no PR | `no PR for <id>` | `no PR for <id>` | issue |
| `STALL` (the driver still holds it) | `the loop still holds <id>` | same | PR |

- `m` reads the PR's full head sha and files over REST (`repos/<slug>/pulls/<n>`, `/files`). A PR changing `docs/specs/`: `a spec PR: approve it on GitHub`. A PR changing `scripts/`, `.github/` or `.githooks/` (not the two template paths `pr-merge.sh` exempts): `changes CI rule paths: review and merge it from a terminal` (Owner decisions, 2). Else asks `merge PR #<n> at <sha7>? y/n`.
- On `y`: `KIT_MERGE_HEAD_COMMIT=<full sha> bash scripts/pr-merge.sh --wait <n>` in the repo, off the UI thread, one at a time, the row showing `merging`. So a push after the confirm is refused. Exit 0: `merged #<n>`. Exit 4: `GitHub rate limit: try again in a few minutes`. Other: `not merged:` and the first refusal line. `q` during a merge asks first.
- `b` with no implementer handle: `no implementer for <id>: nothing posted`. Else opens a line; Enter posts a PR comment (`gh api repos/<slug>/issues/<n>/comments`) whose first line is `TK-OWNER sent back`, then tells the implementer: `The owner sent PR #<n> back. Read the newest "TK-OWNER sent back" comment, do what it asks, push, then stop and wait.` A failed post: `not posted:` and why, nobody told. A failed tell: `note posted, agent not told: <why>; t sends a line`. The row stays in "Needs you".
- `o` runs `open https://github.com/<slug>/pull/<n>`, or `/issues/<issue>` with no PR. No slug: `no GitHub repo known for <project>`.

Out of scope: a project the app does not list yet, the chat pane and main session, the plan flow, releases, any change to `loop.py`, `agent.sh` or `pr-merge.sh`.

## Owner decisions

1. **UI with no design file.** Accept the keys (`S`, `X`, `t`, `T`, `m`, `b`, `o`), the copy and the row table above as the UI contract, checked by test screens and PR shots? Recommended: yes. Alternative: a `docs/design/` file first.
2. **Merges the app refuses.** Refuse spec PRs and CI rule path PRs, leaving them to GitHub and a terminal? Recommended: yes in this spec. Alternative: a later spec adds a review step that records the reviewed sha and passes `--allow-ci-change`.
3. **Board settings.** Remove `BOARD_OWNER` and `BOARD_NUMBER` so each repo's `board.sh` names its own board? Recommended: yes. Alternative: a board owner and number saved per project in the app. The issue asked for board settings in the environment; this is the departure.
4. **Permission flags.** `RUN_TICKETS_FLAGS` only from the app's environment? Recommended: yes. Alternative: a Config row.
5. **First prompt.** Start the orchestrator with `/run-tickets`? Recommended: yes. Alternative: no prompt; the owner types.
6. **What the app writes.** Today it writes only the owner's copy, on save (`apps/foreman/README.md`, line 3). This adds `foreman-orchestrator.json` in the loop folder and `foreman told` lines in the driver's `loop.log`, without the text sent. Recommended: as pinned, README updated. Alternative: keep sends in a file of the app's own, or log the text.
7. **After a send back.** The ticket stays with the owner and the driver does not review it again? Recommended: yes. Alternative: a later spec changes `loop.py` to hand it back.

## Open questions

- Does the driver the orchestrator starts see `RUN_TICKETS_CONFIG` and `REX_SESSION`? `SKILL.md` says a background task gets the session's environment. TK-6 settles it.
- Does `rex send` with a block id as the session reach a tab the app did not start? TK-6 settles it.
- How long a real `pr-merge.sh --wait` runs, and does the UI stay usable? TK-6 settles it.
- Does `tell` reach a real codex or opencode agent? Not settled here: it waits for group 2's real-agent box.
- `board.sh` still names the placeholder owner `your-login`, and issue #13 is not on a board. The owner sets the board up before TK-6.

## Must not change

- No earlier spec exists. What the app does today stays: no repo file is written, the copy goes under `--config-root`, the views, keys and `--status` output in `apps/foreman/README.md`, and the three driver lines it shows.
- The kit's interfaces: `orchestrator.sh` arguments, `agent.sh tell` exits, `pr-merge.sh` flags and exits, the driver's `loop.log` lines.

## Verification

- Unit (`cargo test`, run by `scripts/test.sh`): fake `rex` and `tmux` on `PATH` that run the pane command with the environment they were given, `RUN_TICKETS_CLAUDE` naming a fake claude that records its `--model` and `RUN_TICKETS_CONFIG`, fake `gh`, `open`, `ps` and `scripts/pr-merge.sh` that record their input. Tests: the start environment with and without a copy and with `BOARD_*` set; every refusal; the record and its `config` value for copy, repo file and defaults; each driver line, including a stale record, an external driver and a reused pid; each stop outcome; each Config line; each tell exit; a `foreman` line appended after `LOOP DONE` keeps it done; each row of the table; `KIT_MERGE_HEAD_COMMIT` set to the confirmed sha; each merge exit; each send back failure.
- Each new prompt and message drawn on `TestBackend`, in the app's one theme, with empty (no project, no rows), loading (`merging`, `orchestrator open, no driver yet`), ready and error states.
- Integration (TK-6): a live loop in Rex on this repo, with the board set up. Fixtures: two tickets made for the run, one docs-only that the loop merges, one changing the placeholder paragraph of `AGENTS.md`, which the loop hands to the owner. Start from the app with a saved copy that names a non-default model; the started agents run that model and Config names the copy. Tell an agent; open a row; send the `AGENTS.md` PR back, see the push; merge it from the app while moving between views; stop, and see the agents still answer `agent.sh busy`. The proof file compares each step with GitHub.
- Negative control: the start drops `RUN_TICKETS_CONFIG` while a copy exists. The fake claude, run by the fake multiplexer, then receives the repo file's model, not the copy's, and the start test goes red.

## Tickets

Rows in `docs/plan.md`. All touch `apps/foreman/src/`, so they run one at a time.

- TK-1 start, record, driver line, stop. Done when the start, record, driver line and stop tests above pass, with the negative control.
- TK-2 Config line. Done when a test shows each Config line for copy, repo file, defaults and an external driver.
- TK-3 send a line. Done when the tell tests and the `LOOP DONE` test pass.
- TK-4 merge. Done when the row table tests for `m`, the sha test and the exit tests pass.
- TK-5 send back and open. Done when the row table tests for `b` and `o` and the failure tests pass.
- TK-6 live run. Done when its proof file records each integration step, the first three open questions are answered in `docs/implementation-notes/SPEC-001-steer-loop-from-app.md`, and the README and roadmap say what is built. The codex and opencode question stays open.

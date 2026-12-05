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

- The pane runs `bash -c 'echo $$ > <loop folder>/foreman-orchestrator.pid; exec bash <skill dir>/orchestrator.sh "/run-tickets"'` in the repo, so the pid written is the orchestrator's (`orchestrator.sh` and `claude` both `exec`). It opens in a new tab `<project> orchestrator`: `rex window new` when a Rex session is known (`REX_SESSION`, else the session `rex block inspect "$REX_BLOCK"` names), `tmux new-window` under tmux.
- Board: the project's board is `owner` and `number` in `<--config-root>/<project>/board.toml`, two Config rows saved with the rest (Owner decisions, 3). Before each start the app reads that board once (`gh project item-list <number> --owner <owner> --format json`) and starts only when it has at least one item and every issue item's repository is the repo's slug. Otherwise: `board <owner>/<number> is not <slug>'s board: not started`, or `no board set for <project>: set it in Config`.
- Its environment is the app's, with these set, never inherited: `REX_SESSION`, `RUN_TICKETS_STATE_DIR=<loop folder>`, `BOARD_OWNER`, `BOARD_NUMBER` and `BOARD_OWNER_KIND` (`users` or `orgs`) from the checked board, and `RUN_TICKETS_CONFIG=<own copy>` when it exists, else removed. The driver, `board.sh` and `loop.py`'s follow-up board writes all read these.
- Refused, nothing started, with a one-line reason: any driver runs for the repo; the app's orchestrator is alive; Config has unsaved changes; no repo or no `orchestrator.sh`; no Rex session and no tmux; the board check above fails.
- Writes `<loop folder>/foreman-orchestrator.json`: `handle` (`rex:<block>` or `tmux:<pane>`), `config` (the copy's path, `repo` for the repo's `agents.toml`, or `defaults` when neither file exists, as `agents.py` falls back), `board`, and `orchestrator`: the pid from the pid file and its start time (`ps -o lstart=`), read once the file appears.

Which processes are the app's:

- The orchestrator is alive while a process has the recorded pid and start time. The tab counts as the app's only then; a handle that resolves while that process is gone (a reused pane id) does not.
- A driver for the repo (`driver_for`, as today) is the app's only when the recorded orchestrator process is its ancestor (the `ps -o ppid=` chain). Any other driver is external, whenever it started.
- Every check runs again when an action is confirmed, before a signal is sent or a tab closed.
- A record whose orchestrator is gone and that has no app driver is deleted on read.

Overview driver line, one of: `orchestrator open, driver pid <n>`; `orchestrator open, no driver yet`; `starting orchestrator` (record, no pid file yet); `driver pid <n>, started outside the app`; and the three lines shown today, `driver ended: LOOP DONE`, `no driver running for this repo`, `repo not found, driver not checked`.

Stop (Overview, `X`):

- With no live app orchestrator and no app driver: `nothing the app started is running`. With only an external driver: `this driver was started outside the app: stop it from its own session`.
- Otherwise asks `stop the loop of <project>? y/n`; any key but `y` cancels. On `y`: SIGTERM to the app driver, wait up to 5 s, then close the tab while the orchestrator is still the recorded process. Agents keep running, as `SKILL.md` says of a stopped driver.
- Outcomes: `stopped` and the record deleted; `driver pid <n> did not exit`, record kept; `driver stopped, tab not closed: <why>`, record kept.

Config view: `The running loop reads: <path>`, `the repo's agents.toml` or `the loop's built-in defaults` only while an app driver is alive. A live app orchestrator with no driver yet: `the loop starting from the app will read: <same>`. A driver that is not the app's: `started outside the app: which file it reads is not known`. Otherwise nothing new.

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
| `STALL` only | `the loop still holds <id>` | same | PR |

- Precedence: a row whose last alert is `OWNER MERGE` or `NEED HUMAN` is that row, even with the stall flag still set. `m` and `b` also need the `owner` mark on the ticket's `loop-handles.json` entry, read at the key press and again at `y` or Enter: the driver logs the alert before it saves the mark. No mark, or no entry while a driver runs: `the loop still holds <id>`. No entry and no driver: allowed.
- `m` reads, over REST, the PR (head sha A, `changed_files`), then every page of `/pulls/<n>/files?per_page=100`, then the PR again. A failed read, a second head that is not A, or a file count that is not `changed_files`: `cannot tell what PR #<n> changes at <sha7>: not merged`. A PR changing `docs/specs/`: `a spec PR: approve it on GitHub`. A PR changing `scripts/`, `.github/` or `.githooks/` (not the two template paths `pr-merge.sh` exempts): `changes CI rule paths: review and merge it from a terminal` (Owner decisions, 2). Else asks `merge PR #<n> at <sha7 of A>? y/n`.
- On `y`: `KIT_MERGE_HEAD_COMMIT=<full sha> bash scripts/pr-merge.sh --wait <n>` in the repo, off the UI thread, one at a time, the row showing `merging`. So a push after the confirm is refused. Exit 0: `merged #<n>`. Exit 4: `GitHub rate limit: try again in a few minutes`. Other: `not merged:` and the first refusal line. `q` during a merge asks first.
- `b` with no implementer handle: `no implementer for <id>: nothing posted`. Else opens a line; Enter posts a PR comment (`gh api repos/<slug>/issues/<n>/comments`) whose first line is `TK-OWNER sent back`, then tells the implementer: `The owner sent PR #<n> back. Read the newest "TK-OWNER sent back" comment, do what it asks, push, then stop and wait.` A failed post: `not posted:` and why, nobody told. A failed tell: `note posted, agent not told: <why>; t sends a line`. The row stays in "Needs you".
- `o` runs `open https://github.com/<slug>/pull/<n>`, or `/issues/<issue>` with no PR. No slug: `no GitHub repo known for <project>`.

Out of scope: a project the app does not list yet, the chat pane and main session, the plan flow, releases, any change to `loop.py`, `agent.sh` or `pr-merge.sh`.

## Owner decisions

1. **UI with no design file.** Accept the keys (`S`, `X`, `t`, `T`, `m`, `b`, `o`), the copy and the row table above as the UI contract, checked by test screens and PR shots? Recommended: yes. Alternative: a `docs/design/` file first.
2. **Merges the app refuses.** Refuse spec PRs and CI rule path PRs, leaving them to GitHub and a terminal? Recommended: yes in this spec. Alternative: a later spec adds a review step that records the reviewed sha and passes `--allow-ci-change`.
3. **Board settings.** A board owner and number saved per project in the app, checked against the repo before each start and set in the loop's environment? Recommended: yes. Alternative: each repo's `board.sh` default, set once by its setup, with the same check (this repo's still names `your-login`).
4. **Permission flags.** `RUN_TICKETS_FLAGS` only from the app's environment? Recommended: yes. Alternative: a Config row.
5. **First prompt.** Start the orchestrator with `/run-tickets`? Recommended: yes. Alternative: no prompt; the owner types.
6. **What the app writes.** Today it writes only the owner's copy, on save (`apps/foreman/README.md`, line 3). This adds `foreman-orchestrator.json` and `foreman-orchestrator.pid` in the loop folder, `board.toml` beside the owner's copy, and `foreman told` lines in the driver's `loop.log`, without the text sent. Recommended: as pinned, README updated. Alternative: keep sends in a file of the app's own, or log the text.
7. **After a send back.** The ticket stays with the owner and the driver does not review it again? Recommended: yes. Alternative: a later spec changes `loop.py` to hand it back.

## Open questions

- Does the driver the orchestrator starts see `RUN_TICKETS_CONFIG` and `REX_SESSION`, and is `claude` its ancestor? `SKILL.md` says a background task gets the session's environment. On this Mac, a Claude Code shell command's parent is `claude` (checked by hand), but not yet a background task's. TK-6 settles it. Reading another process's environment with `ps -E` showed nothing here, so ownership is by ancestry, not an environment marker.
- Does `rex send` with a block id as the session reach a tab the app did not start? TK-6 settles it.
- How long a real `pr-merge.sh --wait` runs, and does the UI stay usable? TK-6 settles it.
- Does `tell` reach a real codex or opencode agent? Not settled here: it waits for group 2's real-agent box.
- `board.sh` still names the placeholder owner `your-login`, and issue #13 is not on a board. The owner sets the board up and saves it in the app before TK-6.

## Must not change

- No earlier spec exists. What the app does today stays: no repo file is written, the copy goes under `--config-root`, the views, keys and `--status` output in `apps/foreman/README.md`, and the three driver lines it shows.
- The kit's interfaces: `orchestrator.sh` arguments, `agent.sh tell` exits, `pr-merge.sh` flags and exits, the driver's `loop.log` lines.

## Verification

- Unit (`cargo test`, run by `scripts/test.sh`): fake `rex` and `tmux` on `PATH` that run the pane command with the environment they were given, `RUN_TICKETS_CLAUDE` naming a fake claude that records its `--model` and `RUN_TICKETS_CONFIG`, fake `gh`, `open`, `ps` and `scripts/pr-merge.sh` that record their input. Tests: the start environment with and without a copy, with stale `BOARD_*` inherited; two repos with overlapping issue numbers and their own boards, each started with and without a copy, each child seeing only its own board; a board holding another repo's issue refused; every refusal; the record and its `config` value for copy, repo file and defaults; each driver line, including a stale record, a driver started later outside the app (external), a reused pid, and a pane id reused after the orchestrator exited; each stop outcome; each Config line; each tell exit; a `foreman` line appended after `LOOP DONE` keeps it done; each row of the table; a stalled row followed by `OWNER MERGE` refused before the `owner` mark is saved and allowed after; a files read cut short, paged, or with the head moving between the two PR reads; the prompt showing head A, the fake GitHub moved to head B before `y`, the app still passing `KIT_MERGE_HEAD_COMMIT=A` and showing the guard's refusal (the guard itself: `scripts/test-pr-merge.sh`); each merge exit; each send back failure.
- Each new prompt and message drawn on `TestBackend`, in the app's one theme, with empty (no project, no rows), loading (`merging`, `orchestrator open, no driver yet`), ready and error states.
- Integration (TK-6): a live loop in Rex on this repo, with the board set up. Fixtures, made for the run: ticket A changes the placeholder paragraph of `AGENTS.md` and the `description` in `apps/foreman/Cargo.toml`, so the loop hands it to the owner and `pr-merge.sh` owes local checks; ticket B is docs-only and is held open in review (its reviewer told from the app to wait) so the driver still has a ticket in flight at Stop. Start from the app with a saved copy naming a non-default model; the agents run that model and Config names the copy. Tell an agent; tell an agent in a Rex tab started outside the app with `agent.sh start`, and see it act on the line; open a row; send A back, see the push; merge A from the app while moving between views as its checks run; stop with B in flight, and see the driver exit and B's same handles answer 0 or 1 to `agent.sh busy`. The proof file compares each step with GitHub.
- Negative control: the start drops `RUN_TICKETS_CONFIG` while a copy exists. The fake claude, run by the fake multiplexer, then receives the repo file's model, not the copy's, and the start test goes red.

## Tickets

Rows in `docs/plan.md`. All touch `apps/foreman/src/`, so they run one at a time.

- TK-1 board check, start, record, driver line, stop. Done when the board, start, record, ownership, driver line and stop tests above pass, with the negative control.
- TK-2 Config lines and the board rows. Done when a test shows each Config line for copy, repo file, defaults, a starting loop and an external driver, and the board rows save to `board.toml`.
- TK-3 send a line. Done when the tell tests and the `LOOP DONE` test pass.
- TK-4 merge. Done when the row table, precedence, files read, head A to B and exit tests pass.
- TK-5 send back and open. Done when the row table tests for `b` and `o` and the failure tests pass.
- TK-6 live run. Done when its proof file records each integration step, the first three open questions are answered in `docs/implementation-notes/SPEC-001-steer-loop-from-app.md`, and the README and roadmap say what is built. The codex and opencode question stays open.

# SPEC-002: Watch an agent from the app

Status: draft
Lane: normal
Depends on: SPEC-001 (merged in #14), TK-7 (#16, merged in #18), TK-8 (#26) for tmux handles

## Problem

The owner cannot see a ticket's implementer or reviewer from Foreman. SPEC-001 moved Watch here with one rule: Rex liveness comes from evidence that the agent process runs, else unknown, since the kit opens Claude tabs with `--keep-open`.

## Source of truth

`apps/foreman/ROADMAP.md` group 1, "Open an agent to watch it"; SPEC-001 Out of scope, and the Watch contract and owner decision in the PR #14 history (commit `b053dd03`, comments "TK-REVIEW round=3" and the owner's decision after it); `.agents/skills/run-tickets/agent.sh` (handles, `busy` and its `screen_state`, pid files, `--keep-open`); `loop.py` (`loop-handles.json`); TK-7. No design file covers Foreman. Checked on this Mac: `rex block call process -s <block id> -b <block id>` answers `last_exit` (null while the program runs) and `child.pid`; `rex capture` takes the same scope; a closed block answers `block target "<id>" not found`.

## Pinned contract

**Open.** In Tickets, or on an Overview In flight row, `w` watches the selected ticket's implementer and `W` its reviewer: the `impl` or `review` handle of the entry in `loop-handles.json` whose `tid` is the ticket. No row selected: `no ticket selected`. No handle: `no <role> for <id>`. Elsewhere: `w watches a ticket from Tickets or In flight`. None of these opens Watch.

**Screen.** The last lines that fit, trailing blank lines dropped, under a header `<id> <role> <state>`, read again every 1 s. Until the first read ends: `reading the screen`.

- `rex:<block>`: `rex capture --trim`, scoped `-s <block> -b <block>`.
- `tmux:` handle: `capture-pane -p` on the server `agent.sh` recorded for it (TK-8).
- `plain:<key>` (any harness in plain mode, codex and opencode always): the end of `${TMPDIR:-/tmp}/run-tickets/<key>.log` as written, JSON lines included (Owner decisions, 2).
- Empty: `nothing on screen yet`. A read that fails or takes over 2 s: the last screen kept, `cannot read the screen: <reason>` under the header, marking it stale. The state probe runs every refresh whether the read worked or not.

**State**, per handle, from evidence that the process is the agent's and runs, never from the screen or the tab alone. A Rex or tmux handle is always a Claude agent (codex and opencode handles are `plain:`); "the agent" is a process whose executable is named `claude` and whose working directory is the ticket's worktree, `<repo>/.claude/worktrees/<branch after its first />` (a renamed binary gives `unknown`).

- Rex: `process` on the block. Alive: `last_exit` null, `child` is the agent by its `name` or `argv0` and `cwd`, and `ps` shows `child.pid` running with the same executable. `last_exit` set: `ended (exit <n>)`. Anything else (no `process` method, no `child`, a `child` that is not the agent, a dead `child.pid`, not found, no reply): `unknown: <reason>`.
- tmux: on the recorded server (it answers, with the recorded server pid), the pane with `pane_dead` 0 whose `pane_pid` is the agent (`ps` for its executable, `lsof -a -d cwd -p <pane_pid>` for its own directory, as Foreman's `cwd` lookup does; never `pane_current_path`, which follows the foreground process): alive. `pane_dead` 1: `ended (exit <pane_dead_status>)`. Pane missing there: `ended (pane closed)`. No record, another server pid, a `pane_pid` that is not the agent, no answer: `unknown: <reason>`.
- plain: the pid file's pid running with its recorded start time, the check `agent.sh busy` makes: `working`. Pid file there, that pid not running with that start time: an observation about that pid only, not about the agent or its session. Then, apart from `busy`, the log is read for a session id the way `agent.sh`'s `session_of` reads it (claude: always the key; codex: a `thread_id`; opencode: a `sessionID`). Log read, an id found: `waiting`. Log read, no id: `ended (no session id)`, which records only that the pid is not running and the log names no session. Log missing or unreadable: `unknown: cannot read the log`. No pid file: `unknown: no pid file` (Owner decisions, 4).
- Alive Rex or tmux shows `working` or `waiting`, read from the newest screen as `agent.sh`'s `screen_state` reads it, only when the read of this refresh worked. Alive with no screen read yet, or with this refresh's read failed: `alive, screen not read`. Ended and unknown keep the last screen.

**Keys.** Reading never blocks keys. In Watch, Esc is the only key: it returns at once to the view it came from, on the same ticket's row if that row is still there, else on the row at the same position, or the last row, or none. Every other key, Ctrl-C included, does nothing. The app never sends input to an agent: no `rex send`, `send-key` or `write` call, no `tmux send-keys`, no `agent.sh` call, no resume, and it writes no file. The keys list (`?`) gets rows for `w` and `W`.

Out of scope: typing to agents (group 3, the main session), the orchestrator's own tab, a kit script change.

## Owner decisions

1. **UI contract without a design file.** Keys `w`, `W`, Esc, the copy above, 1 s refresh and 2 s read limit, checked by test screens and PR shots? Recommended: yes, as SPEC-001 decision 1. Alternative: a design file for Watch first.
2. **codex and opencode screens.** Show their log's JSON lines as written, the same text their TK-7 tab shows? Recommended: yes. Alternative: render each event, a parser per harness to keep in step.
3. **Spec number.** Open PR #24 also adds `docs/specs/SPEC-002-codex-opencode-agent-tabs.md`. Which keeps SPEC-002? Recommended: this one (issue #23 carries it); #24 renumbers. Alternative: the reverse.
4. **Plain agent between runs and with no pid file.** The `b053dd03` draft showed a plain agent whose pid is not running as `ended`. Show `waiting` instead when the recorded pid is not running and the log, read apart from `busy`, names a session id; `ended (no session id)` when the log is read and names none; and `unknown` when the log cannot be read or there is no pid file, where `agent.sh` says gone? Recommended: yes; the app may read another `TMPDIR` than the driver, so a missing file is no evidence. Alternative: `ended` for both, as drafted then.

## Open questions

- Does `last_exit` become set on a `--keep-open` Rex block once its claude exits? The schema says so; none has been read. If not, it shows `unknown`, never alive. Settled by TK-16.
- Does `child` name the agent itself on a block the kit opened, given the runner `exec`s claude? Checked only on this session's block. If not, Rex agents show `unknown`. Settled by TK-16.

## Must not change

SPEC-001: views, keys `S X o`, `--status`, the driver and Config lines, and the rule that the app writes no repo file. `agent.sh` handle formats, its `--keep-open` launches and `loop-handles.json`.

## Verification

- `cargo test --manifest-path apps/foreman/Cargo.toml` with fake `rex`, `tmux` and `ps`, one test per bullet, plus: a Rex block present with `last_exit` null, a dead `child.pid` and a waiting prompt on screen (`unknown`); `last_exit` set (`ended`); a live `child.pid` and a live `pane_pid` that are another process (`unknown`); a Rex without `process`; a tmux `pane_pid` that is the agent while the foreground process sits in another directory (alive); a tmux pane id reused on another server; a plain pid file with a dead pid and no session id in a codex and an opencode log (`ended (no session id)`); a plain pid reused with another start time; from a `working` screen, a tmux pane that closes (`ended (pane closed)`, last screen and the read error) and a Rex block that disappears (`unknown`, same); the first read pending; an alive agent before its first read worked and after a failed read (`alive, screen not read`, the error line); a 3 s read with Esc returning at once; Esc after the ticket's row moved and after it left; no row selected; a ticket with no reviewer yet.
- Read only: in Watch on each handle kind, every printable key, Enter and Tab; the fakes log no input call and the run-tickets folder is unchanged.
- UI: `TestBackend` screens and PR shots of each header state, reading, empty, read error, no row and no handle. Foreman paints its own background on every cell (`theme.rs`), so one set of shots stands for both; one extra shot in a light terminal profile shows that it holds.
- Negative control: Rex alive becomes "the block exists". The fixture above with `last_exit` null, a dead `child.pid` and a waiting prompt, `unknown` in the green run, then shows `waiting` and fails.
- Live: TK-16.

## Tickets

- TK-14 Watch view, keys and plain handles. TK-15 Rex and tmux. Each done when its tests pass, TK-15 with the negative control.
- TK-16 Live Watch on the bound repo. The tester starts the driver by hand, not with `S` (Start strips inherited `RUN_TICKETS_*`), with `RUN_TICKETS_KEEP_TABS=1`, so no tab or handle is closed, and `RUN_TICKETS_STATE_DIR=<state-root>/<checkout-directory-name>-loop`, with Foreman run with that `--state-root` and `--projects` pointing at the checkout's parent directory: a claude, a codex and an opencode ticket. For each harness and both roles: the view shows a line the agent wrote that its own tab or log shows at the same time, the header is `working` or `waiting` as the agent is, and Esc returns to the ticket's row. One claude agent at an idle prompt (`agent.sh busy` exits 1) is ended by the tester with `agent.sh tell <handle> /exit` (never from the app) and keeps its Rex block. Before the exit the proof records the scoped `process` reply, the `child.pid` it gives as the agent (saved), and `ps -p <saved pid> -o pid,lstart,comm`; after it, the `process` reply, `ps` for the same saved pid, and the header. One agent of a driver started in another Rex session is watched too. Done when the proof file has all of this and the answers to both open questions. `unknown` for the exited agent passes if recorded; alive or `waiting` fails. The roadmap box is ticked only when every harness and role passed.

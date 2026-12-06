# SPEC-002: Watch an agent from the app

Status: draft
Lane: normal
Depends on: SPEC-001 (merged in #14), TK-7 (#16, merged in #18), TK-8 (#26) for tmux handles

## Problem

From Foreman the owner cannot see what a ticket's implementer or reviewer is doing; they switch to the terminal tool and hunt for its tab. SPEC-001 moved Watch out of its scope with one rule: Rex liveness comes from evidence that the agent process runs, and shows unknown without it, because the kit opens Claude tabs with `--keep-open`.

## Source of truth

`apps/foreman/ROADMAP.md` group 1, "Open an agent to watch it"; SPEC-001 Out of scope, and the Watch contract and owner decision in the PR #14 history (commit `b053dd03`, comments "TK-REVIEW round=3" and the owner's decision after it); `.agents/skills/run-tickets/agent.sh` (handles, `busy` and its `screen_state`, pid files, `--keep-open`); `loop.py` (`loop-handles.json`, `close_tabs`); TK-7 and `docs/verification/open-tab-codex-opencode.md`. No design file covers Foreman (`docs/design/README.md`). Checked on this Mac: `rex block call process -s <block id> -b <block id>` answers `last_exit` (null while the program runs) and `child.pid`; `rex capture` takes the same scope; a closed block answers `block target "<id>" not found`.

## Pinned contract

**Open.** In Tickets, or on an Overview In flight row, `w` watches the selected ticket's implementer and `W` its reviewer: the `impl` or `review` handle of the entry in `loop-handles.json` whose `tid` is the ticket. No handle: `no <role> for <id>`, nothing opened. Elsewhere: `w watches a ticket from Tickets or In flight`.

**Screen.** The last lines that fit, trailing blank lines dropped, under a header `<id> <role>: <state>`, read again every 1 s:

- `rex:<block>`: `rex capture --trim`, scoped `-s <block> -b <block>`.
- `tmux:` handle: `capture-pane -p` on the server `agent.sh` recorded for it (TK-8).
- `plain:<key>` (any harness in plain mode, codex and opencode always): the end of `${TMPDIR:-/tmp}/run-tickets/<key>.log` as written, JSON lines included (Owner decisions, 2).
- Empty: `nothing on screen yet`. A read that fails or takes over 2 s: `cannot read the screen: <reason>`, last screen kept, state unchanged.

**State**, per handle, from the process, never from the screen alone:

- Rex: `process` on the block. `last_exit` null, and `child.pid` alive by `ps`: alive. `last_exit` set: `ended (exit <n>)`, last screen kept. Anything else (no `process` method, no `child`, a dead `child.pid` with `last_exit` null, not found, no reply): `unknown: <reason>`. A block still on screen is not evidence.
- tmux: on the recorded server (it answers, with the recorded server pid), the pane with `pane_dead` 0 and `pane_pid` alive: alive. `pane_dead` 1: `ended (exit <pane_dead_status>)`. Pane missing there: `ended (pane closed)`. No record, another server pid, no answer: `unknown: <reason>`.
- plain: the pid file's pid alive with its recorded start time: `working`. Otherwise `not running` (its turn is over or it was closed: the app cannot tell which). No pid file: `unknown: no pid file`.
- Alive Rex or tmux shows `working` or `waiting`, read from the screen as `agent.sh`'s `screen_state` reads it.

**Keys.** Reading never blocks keys. In Watch, Esc returns at once to the view and row it came from, Ctrl-C quits as elsewhere, and every other key does nothing. The app never sends input to an agent: no `rex send`, `send-key` or `write` call, no `tmux send-keys`, no `agent.sh` call, no resume, and it writes no file. The keys list (`?`) gets rows for `w` and `W`.

Out of scope: typing to agents (group 3, the main session), the orchestrator's own tab, a kit script change.

## Owner decisions

1. **UI contract without a design file.** Keys `w`, `W`, Esc, the copy above, 1 s refresh and 2 s read limit, checked by test screens and PR shots? Recommended: yes, as SPEC-001 decision 1. Alternative: a design file for Watch first.
2. **codex and opencode screens.** Show their log's JSON lines as written, the same text their TK-7 tab shows? Recommended: yes, nothing to keep in step with harness formats. Alternative: render each event as a short line, which needs a parser per harness and breaks when they change.
3. **Spec number.** Open PR #24 also adds `docs/specs/SPEC-002-codex-opencode-agent-tabs.md`. Which keeps SPEC-002? Recommended: this one, since spec issue #23 carries the number; PR #24 renumbers to the next free number. Alternative: #24 keeps it and this spec renumbers before merge.

## Open questions

- Does `last_exit` become set on a `--keep-open` Rex block once its claude exits? The schema says so; no exited agent block has been read. If not, such an agent shows `unknown`, never alive. Settled by TK-16.
- Does `child.pid` name the agent itself, given the runner `exec`s claude? Checked for this session's own block (it names claude), not for a block the kit opened. Settled by TK-16.

## Must not change

SPEC-001: views, keys `S X o`, `--status`, the driver and Config lines, and the rule that the app writes no repo file. `agent.sh` handle formats, its `--keep-open` launches and `loop-handles.json`.

## Verification

- `cargo test` with fake `rex`, `tmux` and `ps`, one test per bullet, plus: a Rex block kept open after exit (`last_exit` set: ended; `last_exit` null with a dead `child.pid`: unknown), a Rex without `process`, a tmux pane id reused on another server, a plain pid reused with another start time, a 3 s read with Esc returning at once, a ticket with no reviewer yet.
- Read only: in Watch on each handle kind, every printable key, Enter and Tab; the fakes log no input call and the run-tickets folder is unchanged.
- UI: `TestBackend` screens and PR shots of each state line, empty, read error and no handle.
- Negative control: Rex alive becomes "the block exists"; the kept-open test shows `waiting` for an exited agent and fails.
- Live: TK-16.

## Tickets

- TK-14 Watch view, keys and plain handles. TK-15 Rex and tmux. Each done when its tests pass, TK-15 with the negative control.
- TK-16 Live Watch in a real loop: a claude, a codex and an opencode ticket, implementer and reviewer each watched while working, and one claude agent watched after it exits with its Rex block left open. Done when the proof file records what each header showed beside `ps` for that pid, and the answers to both open questions. `unknown` for the exited agent passes if recorded; alive or `waiting` for it fails. The roadmap box is ticked only when all three harnesses were watched.

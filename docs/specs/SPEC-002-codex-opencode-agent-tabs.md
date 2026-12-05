# SPEC-002: Codex and opencode agent tabs

Status: draft
Lane: normal
Depends on: none

## Problem

Only a Claude agent opens in a tab or pane. A codex or opencode agent runs in the background with a log file and nothing on screen, so the owner cannot see every agent of the loop in the terminal tool. TK-7 (#16) built the behavior this spec pins.

## Source of truth

`.agents/skills/run-tickets/agent.sh` and `test-agent.sh` as built; issue #16; the proof file `docs/verification/open-tab-codex-opencode.md`; the loop playbook in `.agents/skills/run-tickets/SKILL.md`.

## Pinned contract

**View.** With rex or tmux, starting a codex or opencode implementer or reviewer opens a labelled tab or pane that tails the agent's log. With `--beside`, the reviewer splits the implementer's pane in the same tab or window, in either harness direction (a codex or opencode agent beside a Claude one, and the reverse).

**Typing.** The tab takes no typing. `agent.sh tell` reaches the agent by resuming the session id in its log: `thread_id` for codex, `sessionID` for opencode. The first log line that carries the id is the one tell uses.

**Handles.** The handle printed for a codex or opencode agent stays `plain:<uuid>` in every tool. Claude handles stay `rex:block:N`, `tmux:%N` and `plain:<uuid>`.

**Busy.** `agent.sh busy` sees a codex or opencode agent as busy while its process runs and as waiting after it exits, as a plain agent does. The driver's wait therefore works unchanged.

**Close.** `agent.sh close` closes the tab or pane, then ends the background process, and exits 0 only when both are gone. Closing an agent that is gone already exits 0.

**plain.** No pane: the agent runs in the background with its log, as before. `--beside` opens nothing and drops the target.

**rex.** A plain agent's pane reference is `rex:block:N` on the session in `REX_SESSION`. The pane closes on that session, and its tab closes with its last pane.

**tmux.** A plain agent's saved pane reference records the server pid, the socket path and the pane id, as `tmux:<pid>|<socket>|<pane>`. Close and `--beside` use only that server and that pane.

- A record whose server pid or socket does not match closes nothing, keeps the record and exits 1, so a retry can still work.
- A record whose pane or server is gone exits 0: the pane is gone with it.
- An empty or malformed pane id is refused without running a tmux command that could target the current pane.

**Failed start.** A split or window that yields no pane id fails `agent.sh start` with a message and no handle. A codex or opencode run it had already started is stopped and its pid record removed. The pane it meant to sit beside stays open.

**Label.** A tmux split pane carries a visible label: `pane_title` is set to the agent label and the window shows `pane-border-status top`.

**Claude.** Starting, telling and closing a Claude agent are unchanged.

## Must not change

- The headless codex and opencode commands, their flags (`RUN_TICKETS_CODEX_FLAGS`, `RUN_TICKETS_OPENCODE_FLAGS`) and their session-resume behavior.
- The rex and tmux handle shapes and the plain mode.
- How a Claude agent starts and is told.

## Verification

- Unit: `.agents/skills/run-tickets/test-agent.sh` covers start, tell, close and `--beside` for codex and opencode in rex and tmux with fakes; a split that fails for a plain and for a Claude start; a stale `--beside` target that leaves the target pane open; an empty pane id; a close from another tmux server that leaves that server's pane alone; and a pane record that does not match, kept for a retry.
- Integration or device: one real codex agent and one real opencode agent started in a Rex tab, told one line and closed (`docs/verification/open-tab-codex-opencode.md`).
- UI: the terminal tab or pane shows the agent's log lines; the reviewer pane shows its label on a visible border.
- Negative control: making `open_view` open nothing turns the tests red.

## Tickets

- TK-7 Open a tab for a codex or opencode agent. Done when the tests above pass and the two real agents are recorded in the proof file. This spec is the retrospective record of that build.

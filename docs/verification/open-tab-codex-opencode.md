# Open a tab for a codex or opencode agent

Machine: macOS 27.0 (arm64), bash and the script tests, plus one real codex and one real opencode run in a Rex tab.

| Check | Result |
|---|---|
| rex: a codex or opencode agent is plain, with a labelled tab that tails its log | green |
| rex: the reviewer splits beside the implementer across harnesses | green |
| rex: tell resumes the session, close ends the run and closes the pane | green |
| tmux: a codex or opencode agent gets a labelled window that tails its log | green |
| tmux: tell resumes the session, close kills the pane | green |
| plain: a codex or opencode agent is unchanged (background run, log file, no pane) | green |
| one real codex agent started in a Rex tab, told one line, closed | green |
| one real opencode agent started in a Rex tab, told one line, closed | green |
| `scripts/test.sh` | green |

## Negative control

Command: bash .agents/skills/run-tickets/test-agent.sh
Exit: 1
Output:
PASS  tmux close: closing it again, already gone: exit 0
PASS  tmux close: a pane agent.sh did not start: exit 1
PASS  tmux close: that pane is left open
PASS  tmux close: a handle agent.sh did not start that is gone already: exit 0
PASS  tmux close: a handle saved under another tmux server is gone: exit 0
PASS  tmux close: the pane now under that id is left open
FAIL  tmux: a codex reviewer is plain, in a window named for the agent that tails its log
PASS  tmux: tell reaches the codex agent by resuming its session
FAIL  tmux: close of a codex agent kills the pane that tailed its log
FAIL  tmux: an opencode implementer is plain, in a window named for the agent
PASS  tmux: tell reaches the opencode agent by continuing its session
FAIL  tmux: close of an opencode agent kills the pane that tailed its log
PASS  rex start: the board settings go to the pane
PASS  rex start: no board setting, none passed
failures: 10
Verdict: RED, as expected

Broke: an edit that makes `open_headless` in `.agents/skills/run-tickets/agent.sh` never open a view (changed: `.agents/skills/run-tickets/agent.sh`), run through `scripts/negctl.sh`. Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Real agents in a Rex tab

A throwaway git repo under a temp directory held a copy of the skill and a smoke prompt that told the agent to change no file. `agent.sh` started each agent in the current Rex session with `--focus=false`, so no window came forward and no synthetic desktop input was posted.

codex reviewer: handle `plain:94903040-fdce-4727-818d-56ade7a7d5bf`, pane `rex:block:01a24754-bc1a-740b-9a5a-86ff840609ac`. Its log showed `{"type":"thread.started","thread_id":"01a24754-bc9f-7563-84ea-b97e80a3bbe3"}` then `{"type":"item.completed","item":{"type":"agent_message","text":"READY"}}`. `agent.sh tell` resumed the same thread and the log then showed `"text":"DONE"`. `agent.sh close` exited 0 and `rex block inspect` then said `block target "01a24754-bc1a-740b-9a5a-86ff840609ac" not found`.

opencode implementer: handle `plain:c824fa94-e285-4a6c-99c9-4d74b6c44c5a`, pane `rex:block:01a24754-fd82-76e9-9161-8d05a03f3f03`. Its log showed `{"type":"step_start",...,"sessionID":"ses_db8ab00b2ffecOJCxZ3a1ERS9n"}` and a text part `"text":"READY"`. `agent.sh tell` continued session `ses_db8ab00b2ffecOJCxZ3a1ERS9n` and the log then showed `"text":"DONE"`. `agent.sh close` exited 0 and `rex block inspect` then said `block target "01a24754-fd82-76e9-9161-8d05a03f3f03" not found`.

## Green run

Command: bash .agents/skills/run-tickets/test-agent.sh
Exit: 0
Output:
PASS  tmux: tell reaches the codex agent by resuming its session
PASS  tmux: close of a codex agent kills the pane that tailed its log
PASS  tmux: an opencode implementer is plain, in a window named for the agent
PASS  tmux: tell reaches the opencode agent by continuing its session
PASS  tmux: close of an opencode agent kills the pane that tailed its log
PASS  rex start: the board settings go to the pane
PASS  rex start: no board setting, none passed
failures: 0
Verdict: GREEN

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER bash scripts/test.sh
Exit: 0
Output:
test result: ok. 16 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out
ok   scripts/test-board.sh
ok   scripts/test-check-doc-links.sh
ok   scripts/test-check.sh
ok   scripts/test-githooks.sh
ok   scripts/test-negctl.sh
ok   scripts/test-pr-merge.sh
ok   scripts/test-pr-shape.sh
ok   scripts/test-secret-scan.sh
ok   .agents/skills/run-tickets/test-agent.sh
ok   .agents/skills/run-tickets/test-loop.sh
ok   .agents/skills/run-tickets/test-state.sh
ok   .agents/skills/run-tickets/test-wait.sh
Verdict: GREEN

The `BOARD_*` variables were unset for that run because this session exports the loop's real board owner and number, and `scripts/test-board.sh` does not clear them, so its fixture cache keys do not match. With them unset, the suite is green.

## Review round 1: tmux pane identity

A tmux pane handle now records the tmux server pid and socket with the pane id. A start whose split or window fails exits non-zero and stops the background run; close only kills a pane on the server it recorded, keeps the record when the server changed, and refuses an empty pane id. A reviewer split beside its implementer gets a pane title shown on the pane border.

Command: bash .agents/skills/run-tickets/test-agent.sh
Exit: 0
Output:
PASS  tmux --beside: a split that fails fails the start
PASS  tmux --beside: the failed start left no agent process
PASS  tmux --beside: the failed start left no pid record
PASS  tmux --beside: the failed start left the target pane open
PASS  tmux --beside: a split that fails fails a Claude start too
PASS  tmux --beside: the failed Claude start left the target pane open
PASS  tmux close: a handle closes on the server that holds its pane
PASS  tmux close: the pane on the recorded server is gone
PASS  tmux close: the same pane id on another server is left open
PASS  tmux close: a pane whose server record does not match is left open
PASS  tmux close: the cleanup record is kept for a retry
PASS  tmux close: a retry with the right record closes the pane
PASS  rex start: the board settings go to the pane
PASS  rex start: no board setting, none passed
failures: 0
Verdict: GREEN

Command: bash .agents/skills/run-tickets/test-agent.sh
Exit: 1
Output:
PASS  tmux close: exit 0
PASS  tmux close: the pane is killed, its window stays with the other pane
PASS  tmux close: the last pane: exit 0
PASS  tmux close: the last pane takes its window with it
PASS  tmux close: closing it again, already gone: exit 0
PASS  tmux close: a pane agent.sh did not start: exit 1
PASS  tmux close: that pane is left open
PASS  tmux close: a handle agent.sh did not start that is gone already: exit 0
PASS  tmux close: an empty pane id is refused
PASS  tmux close: an empty pane id kills nothing
PASS  tmux close: a record from another server: exit 1, nothing closed
PASS  tmux close: the pane now under that id is left open
PASS  tmux close: a pane whose server is gone: exit 0
FAIL  tmux close: a handle closes on the server that holds its pane
FAIL  tmux close: the pane on the recorded server is gone
FAIL  tmux close: the same pane id on another server is left open
PASS  tmux close: a pane whose server record does not match is left open
PASS  tmux close: the cleanup record is kept for a retry
PASS  tmux close: a retry with the right record closes the pane
failures: 3
Verdict: RED, as expected

Broke: `close_pane` in `.agents/skills/run-tickets/agent.sh` ran `tmux kill-pane` on whatever server the command reached instead of `tmux -S <recorded socket> kill-pane`. The test closed a handle while the default tmux pointed at a second server holding the same pane id: the pane on the second server was killed and the recorded one stayed open. Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Review round 2: stale panes, retryable close, reused handles

`--beside` now fails the start when its pane is gone or on another tmux server, for codex, opencode and Claude. Close takes a failed tmux pane listing or a failed Rex block lookup as "try again" (exit 1, record kept), not as gone. A native Claude `tmux:%N` handle is resolved on the current tmux server first. What was verified is only the case the test covers: two private servers each gave a Claude agent the same `tmux:%N`, and `busy` and `close` were run with each server as the current one; each saw its own agent as live and closed only its own pane. Several tmux servers with reused pane ids are not supported in general yet (for example a command run from a server that did not start the agent); a follow-up ticket ties every tmux handle to the server that made it. A Claude split beside a Claude agent keeps its old presentation; only a codex or opencode split gets the label and border.

Command: bash .agents/skills/run-tickets/test-agent.sh
Exit: 0
Output:
PASS  rex close: a block lookup that fails is not taken as gone
PASS  rex close: after a failed lookup the record and the pane are kept
PASS  rex close: a retry once the lookup works closes the pane
PASS  tmux --beside: a Claude reviewer beside a Claude implementer keeps the default pane title
PASS  tmux --beside: a Claude split leaves the window's pane borders as they were
PASS  tmux close: a record from another server: exit 1, nothing closed
PASS  tmux --beside: a stale pane fails a codex start
PASS  tmux --beside: a stale pane opens no window of its own
PASS  tmux --beside: a stale pane starts no agent
PASS  tmux --beside: a stale pane fails a Claude start
PASS  tmux --beside: a stale pane opens no Claude window
PASS  tmux close: a pane lookup that fails is not taken as gone
PASS  tmux close: after a failed lookup the record and the pane are kept
PASS  tmux close: a retry once the lookup works closes the pane
PASS  tmux close: the same pane id on another server is left open
PASS  tmux --beside: a pane on another server fails the start
PASS  tmux --beside: a pane on another server opens no window of its own
PASS  tmux --beside: a pane on another server starts no agent
PASS  tmux: a second server gives a Claude agent the same pane handle
PASS  tmux busy: a live Claude agent whose handle another server reused is not gone
PASS  tmux busy: the other server's agent under that handle is not gone either
PASS  tmux close: a reused Claude handle closes on this server
PASS  tmux close: the other server's pane with that id is left open
PASS  tmux close: the other server closes its own agent
PASS  tmux close: the other server's pane is gone then
failures: 0
Verdict: GREEN

Each break below was applied alone to `.agents/skills/run-tickets/agent.sh`, the test run, and the file restored with git checkout.

Command: bash .agents/skills/run-tickets/test-agent.sh
Exit: 1
Output:
FAIL  tmux --beside: a stale pane fails a codex start
FAIL  tmux --beside: a stale pane opens no window of its own
FAIL  tmux --beside: a stale pane starts no agent
FAIL  tmux --beside: a stale pane fails a Claude start
FAIL  tmux --beside: a stale pane opens no Claude window
FAIL  tmux --beside: a pane on another server fails the start
FAIL  tmux --beside: a pane on another server opens no window of its own
FAIL  tmux --beside: a pane on another server starts no agent
failures: 8
FAIL  tmux close: a pane lookup that fails is not taken as gone
FAIL  tmux close: after a failed lookup the record and the pane are kept
FAIL  tmux close: a retry once the lookup works closes the pane
failures: 3
FAIL  rex close: a block lookup that fails is not taken as gone
FAIL  rex close: after a failed lookup the record and the pane are kept
FAIL  rex close: a retry once the lookup works closes the pane
failures: 3
FAIL  tmux close: this server's pane is gone
FAIL  tmux close: the other server's pane with that id is left open
failures: 2
FAIL  tmux --beside: a Claude reviewer beside a Claude implementer keeps the default pane title
FAIL  tmux --beside: a Claude split leaves the window's pane borders as they were
failures: 2
Verdict: RED, as expected

Broke, in order: `open_agent` ignoring a `resolve_beside` failure (8 failures); `tmux_panes_at` taking any failed listing as an empty server (3); `close_pane` taking any failed `rex block inspect` as gone (3); `tmux_record` always taking the newest record for a handle (2); `open_agent` labelling a Claude split (2). Restored each time; the tree is clean and the test is green again (exit 0).

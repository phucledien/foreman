# Run tickets: when something stalls

Read with `SKILL.md`, section 2.

## An agent does not take a message

`agent.sh tell` exits 1 when the agent is busy or shows a dialog: wait a minute and try again, and look at the agent if it stays that way. It exits 3 when the agent is gone (a new session, a closed pane). Then start a new one with `RUN_TICKETS_NOTE` saying where the loop stands, because the plain prompt would start from the top:

```sh
RUN_TICKETS_NOTE='The PR is #<pr> and review round <n-1> is answered. Skip the opening steps. Re-review and post "TK-REVIEW round=<n> verdict=...".' \
  bash .agents/skills/run-tickets/agent.sh start review <id> <issue> <branch> reviewer
```

For an implementer the note names the round it owes: `... Read "TK-REVIEW round=<n>", handle it and post "TK-RESPONSE round=<n>". Do not post "TK-IMPL ready" again.`

An agent whose program has exited while its pane stays open reads as busy, not gone: if `tell` keeps refusing and the screen does not change, look at the pane and restart the agent.

When `wait.sh` exits 1 (timeout), check the agent with `agent.sh busy <handle>`: still working means wait again, gone means restart it as above. When it exits 3, `gh` is failing: fix that first.

## The driver logs STALL

`STALL <id> pr <n>` means the PR was approved 45 minutes ago and is still open. Read the lines above it in `loop.log` for that PR:

- `merge waits` over and over: another pr-merge holds the local checks, and the `merge waits` line in `loop.log` names its pid (`another pr-merge (pid <pid>) holds the checks`). `pr-merge.sh` keeps the same pid in `${TMPDIR}/pr-merge-local-checks.lock/pid`, prints its busy line only while that pid is alive, and takes the lock over by itself once the pid is gone. So check the pid (`ps -p <pid> -o etime,command`): a merge still running its checks means wait; a process that is not a pr-merge, or one stuck for hours, is the owner's to stop.
- `merge refused`: the implementer was told the reason. Look at its pane (`agent.sh busy <handle>`); if it is gone, restart it as above with the refusal in `RUN_TICKETS_NOTE`.
- No merge line at all: the implementer reads as busy, so the driver will not merge under it. Look at its pane; an agent that has exited while its pane stays open reads as busy.

## The driver has stopped

Its background task ended (your session is told, with its output), the check in `SKILL.md` (The driver) prints no pid, or the last log line is old. `LOOP DONE` with a list is a normal end: every branch it took is done. Otherwise, a Python error or a session of yours that ended under it, start it again as a background task with the same command and the same `RUN_TICKETS_STATE_DIR` (`SKILL.md`, The driver). It reads `loop-handles.json` and carries on; it does not start a second agent for a branch it already has. Never run two drivers on one state folder.

## Tabs left open

The driver closes a merged ticket's agents itself, and those of a ticket it handed to the owner once that ticket is over (its issue closed, or every PR on its branch merged or closed). A tab can still be left: a close that failed (`close failed` in `loop.log`), a run with `RUN_TICKETS_KEEP_TABS=1`, a ticket the owner finished after the driver ended, or a run from before the driver kept those handles. Leave the tabs of a ticket in Need human or still In review alone: the owner may want to talk to that agent.

- Run `python3 .agents/skills/run-tickets/loop.py --sweep`, or start the driver again: both close the agents of every branch `loop-handles.json` marks as merged, and of every branch marked owner whose ticket is over.
- Or close one by hand with its handle (the `started <id> ... (<handle>)` line in `loop.log`, or `loop-handles.json`): `bash .agents/skills/run-tickets/agent.sh close <handle>`. It exits 0 once the agent is gone and refuses, exit 1, a handle it did not start; it keeps the handles it started in `${TMPDIR}/run-tickets/started`.
- A tab `agent.sh` refuses (started before it kept that list): check on the board that the ticket is Done, then close the tab named `<id> impl` yourself. Rex: `rex window ls -s "$REX_SESSION"` lists the tabs, `rex window close -s "$REX_SESSION" <id>` closes one. tmux: `tmux kill-window -t '<id> impl'`. Plain: the agent ends by itself; `${TMPDIR}/run-tickets/<session>.pid` holds the pid of one that still runs.

## A worktree left behind

`kept <id> worktree` in `loop.log` means the ticket was merged but `git worktree remove` refused its worktree, most often for changed or untracked files. Look at what is there (`git -C .claude/worktrees/<slug> status`), save what matters, then remove it yourself. `kept branch` means the local branch is not at the merged head. Either it holds commits that were never pushed, or the PR was refreshed on GitHub (an "Update branch" merge) and the local branch is only behind: `git log origin/<branch>..<branch>` prints nothing in the second case, and `git log origin/main..<branch>` shows what a branch whose remote is gone still holds. Delete it yourself once you have read that. A ticket closed without a merge keeps its worktree and branch on purpose.

## A Ready ticket does not start

`WAIT <id>: it touches <path>, and so does <other>` means both tickets list that path under `Touches` and the other one is still open. It starts by itself once the other ticket is merged or closed and its agents are gone. A ticket handed to the owner holds its paths until the owner settles it. To run both anyway, take the path out of one issue's `Touches`. The driver ends when nothing is in flight, so a waiting ticket can still be in Ready at `LOOP DONE`: the last line lists it.

## Tests

`bash .agents/skills/run-tickets/test-state.sh` proves the round logic, the 3 round limit included, against canned comments. `bash .agents/skills/run-tickets/test-wait.sh` proves `wait.sh` against a stub. `bash .agents/skills/run-tickets/test-agent.sh` proves tool detection, the plain and tmux tools with a fake agent, and `close` for each tool (Rex against a fake `rex`). `bash .agents/skills/run-tickets/test-loop.sh` proves the driver's merge waits, refusals, retries, owner merges, stalls, restarts and tab closing with fake `gh`, `git`, `board.sh`, `agent.sh`, `pr-merge.sh` and a fake clock. Starting and messaging a real Rex pane is proven by use only. `scripts/check.sh` does not run these four (it runs only `scripts/test-*.sh`, and changing it is the owner's): run them yourself when you change the skill.

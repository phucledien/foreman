# Worktree tidy and the overlap gate

Machine: Mac mini, macOS 27.0, bash and the script tests only.

| Check | Result |
|---|---|
| A ticket the owner merged: after its agents are closed, its worktree is removed without `--force` and its branch is deleted when it is at the merged head | green |
| A ticket closed unmerged, a worktree with changes, a branch with other commits, a close that failed, `RUN_TICKETS_KEEP_TABS=1`: kept | green |
| A PR merged by hand in review gets the same tidy | green |
| `tidy()` against real git in a temp repo: clean worktree removed with its branch, one with an untracked file kept, a branch with an unmerged commit kept | green |
| An issue body with CRLF line ends is read the same | green |
| A Ready ticket whose `Touches` paths overlap a ticket still open, in flight or with the owner, waits; `WAIT` is logged once | green |
| A ticket with no `Touches`, or with a name that only starts the same, starts as before | green |
| Every other loop test | green |

## Negative control

Command: bash .claude/skills/run-tickets/test-loop.sh
Exit: 1
Output:
FAIL  overlap: a ticket waiting for the owner still holds its paths
FAIL  overlap: two Ready tickets that touch the same path, the lower number starts and the other waits
FAIL  overlap: once the ticket in the way is gone, the waiting one starts
failures: 8
Verdict: RED, as expected

Broke: a perl edit that makes `one_pass()` in `.claude/skills/run-tickets/loop.py` ignore a clash (changed: .claude/skills/run-tickets/loop.py), run through `scripts/negctl.sh`. Restored with git checkout; the tree is clean and the test is green again (exit 0). negctl prints the last 15 lines of the red run; the FAIL lines among them are shown.

## Negative control, the tidy

Command: bash .claude/skills/run-tickets/test-loop.sh
Exit: 1
Output:
failures: 7
Verdict: RED, as expected

Broke: a perl edit that makes `tidy()` return before it removes anything (changed: .claude/skills/run-tickets/loop.py), run through `scripts/negctl.sh`. Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Green run

Command: bash .claude/skills/run-tickets/test-loop.sh
Exit: 0
Output:
PASS  --help shows the default state folder with no stray backslash
PASS  --help prints the usage header
PASS  the driver names no checkout path
failures: 0
Verdict: GREEN

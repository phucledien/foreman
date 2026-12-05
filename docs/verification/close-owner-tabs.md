# Close owner tabs

Machine: Mac mini, macOS 27.0, bash and the script tests only.

| Check | Result |
|---|---|
| A ticket handed to the owner keeps its agents while its PR is open, and takes no slot | green |
| Once its PR is merged or closed, or its issue is closed, the next pass closes both agents | green |
| A read that fails, or RUN_TICKETS_KEEP_TABS=1, closes nothing | green |
| `loop.py --sweep` closes them with no pass | green |
| Every other loop test | green |

## Negative control

Command: bash .claude/skills/run-tickets/test-loop.sh
Exit: 1
Output:
FAIL  handed to the owner: both of its agents are closed once the PR is merged or closed
FAIL  handed to the owner: the closed line is logged and the branch leaves loop-handles.json
failures: 2
Verdict: RED, as expected

Broke: a perl edit that makes `ended()` in `.claude/skills/run-tickets/loop.py` never count a merged or closed PR (changed: .claude/skills/run-tickets/loop.py), run through `scripts/negctl.sh`. Restored with git checkout; the tree is clean and the test is green again (exit 0). The FAIL lines are from a second run of the same break, because negctl prints only the last 15 lines of the red run.

## Green run

Command: bash .claude/skills/run-tickets/test-loop.sh
Exit: 0
Output:
PASS  --help shows the default state folder with no stray backslash
PASS  --help prints the usage header
PASS  the driver names no checkout path
failures: 0
Verdict: GREEN

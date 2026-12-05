# scripts/test.sh runs this repo's own tests

Machine: macOS 27.0, rustc 1.100.0.

`scripts/test.sh` was the empty starting stub, so the merge gate passed any code change here. It now runs the terminal app's tests and every script test.

| Check | How | Result |
|---|---|---|
| Green on main's code | `bash scripts/test.sh` | exit 0: 16 app tests and 13 script tests pass, about 2 minutes 20 seconds |
| Red when an app test fails | negative control below | exit 1 |

## Negative control

Break: the short form of a path under home returns the full path (`apps/foreman/src/data.rs`).

Command: bash scripts/test.sh
Exit: 1
Output:
```text
error: test failed, to rerun pass `--bin foreman`
ok   scripts/test-agent-guard.sh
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
```
Verdict: RED, as expected

negctl restored the file with git checkout and the run went green again (exit 0).

## Final green run

Command: bash scripts/test.sh
Exit: 0
Verdict: GREEN

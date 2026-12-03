# Git hooks and a secret scan

Machine: Mac mini, macOS 27.0, bash and the script tests only.

| Check | Result |
|---|---|
| `scripts/secret-scan.sh` finds each of eight shapes by file and line and never prints the value | green |
| `secret-ok:` with a reason of 10+ characters lets a line through; a shorter reason does not | green |
| `.githooks/pre-commit` refuses a commit on `main` and lets a new repo's first commit through | green |
| `.githooks/pre-push` refuses a push to `main` and a push that adds a token, on an old and a new branch | green |
| `check.sh` fails on an added token; `pr-merge.sh` treats `.githooks/` as an owner path | green |
| Every other script test | green |

## Negative control

Command: bash scripts/test-secret-scan.sh
Exit: 1
Output:
FAIL  secret-ok with a reason under 10 characters: still a finding
PASS  a value already on main: the branch scan passes
FAIL  --all: finds the value on main
PASS  --all: names old.txt line 1
FAIL  <base> <head>: finds what the range adds
PASS  <base> <head>: a later range without it passes
PASS  a value added then removed on the branch: the diff holds none, exit 0
PASS  unknown option: exit 2
PASS  one commit only: exit 2
PASS  a base that is no commit: exit 2
PASS  no origin/main: exit 2
PASS  no origin/main: says to fetch
PASS  --help: exit 0 and the usage
PASS  this repo, every tracked file: clean
failures: 19
Verdict: RED, as expected

Broke: a perl edit that stops `scripts/secret-scan.sh` counting a finding (changed: scripts/secret-scan.sh), run through `scripts/negctl.sh`. Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Negative control, the push hook

Command: bash scripts/test-githooks.sh
Exit: 1
Output:
FAIL  push of a branch onto main: refused
FAIL  push onto main: says to open a PR
FAIL  push onto main: the remote main did not move
PASS  push that adds a token: refused
PASS  deleting a remote branch: allowed
failures: 3
Verdict: RED, as expected

Broke: a perl edit that makes `.githooks/pre-push` compare the pushed ref with a branch name that does not exist (changed: .githooks/pre-push), run through `scripts/negctl.sh`. Restored with git checkout; the tree is clean and the test is green again (exit 0). The output is trimmed to the lines that changed and the last two that passed.

## Green run

Command: for t in scripts/test-*.sh .claude/skills/run-tickets/test-*.sh; do bash "$t" >/dev/null 2>&1; echo "$? $t"; done
Exit: 0
Output:
0 scripts/test-agent-guard.sh
0 scripts/test-board.sh
0 scripts/test-check-doc-links.sh
0 scripts/test-check.sh
0 scripts/test-githooks.sh
0 scripts/test-negctl.sh
0 scripts/test-pr-merge.sh
0 scripts/test-pr-shape.sh
0 scripts/test-secret-scan.sh
0 .claude/skills/run-tickets/test-agent.sh
0 .claude/skills/run-tickets/test-loop.sh
0 .claude/skills/run-tickets/test-state.sh
0 .claude/skills/run-tickets/test-wait.sh
Verdict: GREEN

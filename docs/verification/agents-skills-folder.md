# The skills in .agents, linked for Claude Code

Machine: macOS 27.0, /bin/bash 3.2.57, python3 3.14.8, rustc 1.100.0, Claude Code 2.1.337.

The two skills moved from `.claude/skills/` to `.agents/skills/`. `.claude/skills` is now a link to `../.agents/skills`, kept in git as a link.

| Check | How | Result |
|---|---|---|
| Every script test, run from the new path | by hand, below | pass |
| A test run through the link | by hand, below | pass |
| The setup guide's copy and rename on an empty repo, then every script test there | by hand, below | pass |
| Claude Code lists both skills | by hand, below | pass |
| foreman reads a repo with the skills in the new folder, and one that still has them in the old folder | `a_repo_with_its_skills_in_the_old_folder_is_still_read` and the tests that were there | pass |
| No doc link goes through the linked folder | `git grep` for a markdown link holding `.claude/skills` | none |

Not covered: no other agent tool was run against `.agents/skills`, so nothing here shows which tools find skills there by themselves. A clone on a file system without links (Windows without developer mode) was not tried.

## Negative control

Break: foreman looks only in the new folder.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml
Exit: 101
Output:
```text
failures:

---- data::tests::a_repo_with_its_skills_in_the_old_folder_is_still_read stdout ----

thread 'data::tests::a_repo_with_its_skills_in_the_old_folder_is_still_read' (56115336) panicked at src/data.rs:501:9:
assertion failed: p.editable
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    data::tests::a_repo_with_its_skills_in_the_old_folder_is_still_read

test result: FAILED. 14 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.15s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

negctl restored the file with git checkout and the test went green again (exit 0).

## By hand

Command: for t in scripts/test-*.sh .agents/skills/run-tickets/test-*.sh; do /bin/bash "$t" >/dev/null 2>&1; echo "$? $t"; done
Exit: 0
Output:
```text
0 scripts/test-agent-guard.sh
0 scripts/test-board.sh
0 scripts/test-check-doc-links.sh
0 scripts/test-check.sh
0 scripts/test-githooks.sh
0 scripts/test-negctl.sh
0 scripts/test-pr-merge.sh
0 scripts/test-pr-shape.sh
0 scripts/test-secret-scan.sh
0 .agents/skills/run-tickets/test-agent.sh
0 .agents/skills/run-tickets/test-loop.sh
0 .agents/skills/run-tickets/test-state.sh
0 .agents/skills/run-tickets/test-wait.sh
```
Verdict: GREEN

Command: /bin/bash .claude/skills/run-tickets/test-state.sh | tail -1
Exit: 0
Output:
```text
failures: 0
```
Verdict: GREEN (the old path still reaches the same files)

An empty repo, the paths of step 2 of docs/SETUP.md copied in, the link made with the guide's command, then the rename of step 4 with PREFIX=AB.

Command: ls -l .claude/skills; grep -c "AB-" .agents/skills/run-tickets/SKILL.md; grep -c "TK-" .agents/skills/run-tickets/SKILL.md; then the same test loop as above
Exit: 0
Output:
```text
skills -> ../.agents/skills
8
0
13 lines, each "0 <test>"
```
Verdict: GREEN (the rename reaches the files under .agents, and all 13 tests pass in the copy)

Command: claude -p 'Do not use any tool. Print the names of every skill listed as available to you in this session whose name contains the word "tickets" or the word "pr", one per line, If there is none, print NONE.' --model haiku
Exit: 0
Output:
```text
run-tickets
ship-pr
```
Verdict: GREEN (run in the scratch repo made by the setup steps above, which has the link and no other copy of the skills)

Command: the same, after rm .claude/skills in that scratch repo
Exit: 0
Output:
```text
NONE
```
Verdict: RED, as expected (without the link Claude Code does not find the skills, so the link is what it reads them through)

## Final green run

Command: cargo test --manifest-path apps/foreman/Cargo.toml
Exit: 0
Output:
```text
test result: ok. 15 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out
```
Verdict: GREEN

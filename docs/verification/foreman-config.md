# foreman: change who runs each role

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0, tmux for the run by hand.

| Check | How | Result |
|---|---|---|
| The file is read into roles and limits, with defaults for what it leaves out | `roles_from_the_config_file` | pass |
| A save changes only the changed values; comments and unchanged text stay; nothing changed gives the same bytes | `a_change_is_written_and_the_rest_of_the_file_stays` | pass |
| A harness outside the three, an orchestrator off claude, a bad size and a file whose `roles` is not a table are refused | `a_bad_value_is_refused` | pass |
| Keys in the Config view: cycle a harness, type a model, refuse a bad size, block quit while unsaved, save, drop | `the_config_view_changes_a_role_and_saves_it` | pass |
| A repo with no `agents.py` is shown and never written | `a_repo_whose_loop_reads_no_config_is_not_written` | pass |
| The real app in a terminal, and the loop's loader reading what it wrote | by hand, below | pass |

Not covered: the kit itself has no `agents.toml` loader yet, so the run by hand used the loader and file from a project of mine that has one.

## Negative control

Break: every repo counts as one whose loop reads the file.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml
Exit: 101
Output:
```text
failures:

---- tests::a_repo_whose_loop_reads_no_config_is_not_written stdout ----

thread 'tests::a_repo_whose_loop_reads_no_config_is_not_written' (55490473) panicked at src/main.rs:453:9:
saved agents.toml: agents started from now on use it; not committed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_repo_whose_loop_reads_no_config_is_not_written

test result: FAILED. 12 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.12s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

negctl restored the file with git checkout and the test went green again (exit 0).

## By hand

A scratch repo with an `agents.toml` of 43 lines (comments, three roles on claude, the claude limits) and its `agents.py`. The release build ran in a tmux pane of 120 by 32. Keys sent: `4`, `j`, `j`, space, space, `e`, the model name, enter, `s`.

Command: diff before.toml .claude/skills/run-tickets/agents.toml
Exit: 1
Output:
```text
28,29c28,29
< harness = "claude"
< model = "claude-opus-5-5"
---
> harness = "opencode"
> model = "opencode/deepseek-v4.1-flash"
```
Verdict: GREEN (two lines changed, the reviewer's; every comment and other line is the same)

Command: for r in orchestrator impl review; do python3 .claude/skills/run-tickets/agents.py $r | tr '\n' ' '; echo; done
Exit: 0
Output:
```text
claude claude-opus-5-5 0 200000 
claude claude-opus-5-5 0 200000 
opencode opencode/deepseek-v4.1-flash 0 200000
```
Verdict: GREEN (the loader reads the reviewer on opencode with the typed model)

## Final green run

Command: cargo test --manifest-path apps/foreman/Cargo.toml
Exit: 0
Output:
```text
test data::tests::ids ... ok
test data::tests::a_restart_clears_the_old_state ... ok
test data::tests::what_waits_on_the_owner ... ok
test data::tests::a_ticket_from_start_to_merge ... ok
test data::tests::a_bad_value_is_refused ... ok
test data::tests::roles_from_the_config_file ... ok
test data::tests::a_change_is_written_and_the_rest_of_the_file_stays ... ok
test tests::no_project_is_said_plainly ... ok
test tests::a_pr_github_says_is_merged_stops_waiting ... ok
test tests::overview_leads_with_what_waits_on_the_owner ... ok
test tests::every_view_draws_and_keys_move ... ok
test tests::a_repo_whose_loop_reads_no_config_is_not_written ... ok
test tests::the_config_view_changes_a_role_and_saves_it ... ok
test result: ok. 13 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.12s
```
Verdict: GREEN

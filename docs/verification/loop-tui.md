# loop-tui: a read-only terminal view of the loop

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0.

| Check | How | Result |
|---|---|---|
| A ticket's state is rebuilt from the log, start to merge | `a_ticket_from_start_to_merge` | pass |
| A restart of a ticket clears its old alert | `a_restart_clears_the_old_state` | pass |
| Owner merge, need human and stall are what waits on the owner | `what_waits_on_the_owner` | pass |
| Roles are read from a config file | `roles_from_the_config_file` | pass |
| The overview leads with what waits on the owner | `overview_leads_with_what_waits_on_the_owner` | pass |
| A PR that GitHub says is merged stops waiting | `a_pr_github_says_is_merged_stops_waiting` | pass |
| Every view draws and the keys move | `every_view_draws_and_keys_move` | pass |
| No project is said plainly | `no_project_is_said_plainly` | pass |
| The text form on a made-up state folder | by hand, below | pass |

Not covered by a test: the GitHub check itself (`gh api`), finding the driver process, and the screen in a real terminal. Those were run by hand on this machine against real state folders.

## Negative control

Break: the log reader no longer knows the `OWNER MERGE` line.

Command: bash scripts/negctl.sh "cargo test --quiet --manifest-path apps/loop-tui/Cargo.toml" "perl -pi -e 's/\"OWNER MERGE\"/\"OWNER MERGX\"/' apps/loop-tui/src/data.rs"
Exit: 101
Output:
```text
failures:
    data::tests::what_waits_on_the_owner
    tests::overview_leads_with_what_waits_on_the_owner

test result: FAILED. 7 passed; 2 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s

error: test failed, to rerun pass `--bin loop-tui`
```
Verdict: RED, as expected

The output is the red run from its `failures:` line on; the lines before it were a drawn screen. negctl restored the file with git checkout and the test went green again (exit 0).

## The text form by hand

A state folder `demo-loop` with a seven-line `loop.log`: one owner merge, one need human, one ticket in review. No repo beside it, so GitHub is not asked.

Command: apps/loop-tui/target/release/loop-tui --state-root <dir>/state --projects <dir>/projects --status
Exit: 0
Output:
```text
demo: 2 need you, 0 in flight, no driver (not checked against GitHub)
  TK-1 pr #21 waits for your merge: docs/specs/SPEC-001.md
  TK-2 pr #22 needs you: three review rounds
```
Verdict: GREEN

## Final green run

Command: cargo test --manifest-path apps/loop-tui/Cargo.toml
Exit: 0
Output:
```text
running 9 tests
test data::tests::ids ... ok
test data::tests::a_ticket_from_start_to_merge ... ok
test data::tests::a_restart_clears_the_old_state ... ok
test data::tests::what_waits_on_the_owner ... ok
test tests::no_project_is_said_plainly ... ok
test data::tests::roles_from_the_config_file ... ok
test tests::overview_leads_with_what_waits_on_the_owner ... ok
test tests::a_pr_github_says_is_merged_stops_waiting ... ok
test tests::every_view_draws_and_keys_move ... ok
test result: ok. 9 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s
```
Verdict: GREEN

# foreman: the tickets in flight on a kit loop

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0.

The driver saves each branch it holds in `loop-handles.json` with the ticket id under `tid`. foreman read another key, so "In flight" was always empty on a loop started from this kit.

| Check | How | Result |
|---|---|---|
| A handles file written to disk is read, and an entry with no `tid` is left out | `the_tickets_the_driver_holds_come_from_its_handles_file` | pass |

Not covered: foreman was not run beside a live driver.

## Negative control

Break: foreman reads the old key again.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml
Exit: 101
Output:
```text
---- data::tests::the_tickets_the_driver_holds_come_from_its_handles_file stdout ----

thread 'data::tests::the_tickets_the_driver_holds_come_from_its_handles_file' (55982755) panicked at src/data.rs:481:9:
assertion `left == right` failed
  left: []
 right: ["TK-2"]
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    data::tests::the_tickets_the_driver_holds_come_from_its_handles_file

test result: FAILED. 13 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.16s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

negctl restored the file with git checkout and the test went green again (exit 0).

## Final green run

Command: cargo test --manifest-path apps/foreman/Cargo.toml
Exit: 0
Output:
```text
test data::tests::ids ... ok
test data::tests::a_restart_clears_the_old_state ... ok
test data::tests::a_bad_value_is_refused ... ok
test data::tests::a_ticket_from_start_to_merge ... ok
test data::tests::what_waits_on_the_owner ... ok
test data::tests::roles_from_the_config_file ... ok
test data::tests::a_change_is_written_and_the_rest_of_the_file_stays ... ok
test data::tests::the_tickets_the_driver_holds_come_from_its_handles_file ... ok
test tests::no_project_is_said_plainly ... ok
test tests::a_pr_github_says_is_merged_stops_waiting ... ok
test tests::overview_leads_with_what_waits_on_the_owner ... ok
test tests::every_view_draws_and_keys_move ... ok
test tests::a_repo_whose_loop_reads_no_config_is_not_written ... ok
test tests::the_config_view_changes_a_role_and_saves_it ... ok
test result: ok. 14 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.13s
```
Verdict: GREEN

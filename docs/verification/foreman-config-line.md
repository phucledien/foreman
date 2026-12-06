# foreman: Config names the file the loop started here reads

Spec: `docs/specs/SPEC-001-steer-loop-from-app.md`, section "Pinned contract", **Driver line and Config**; ticket TK-2.

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0. The tests start the loop with `FakeSys` (`apps/foreman/src/session.rs`): it records the tab it is asked to open and writes the pid file, so no test opens a tab, starts claude or reaches GitHub. A driver "of ours" is a fake process whose parent is the recorded orchestrator pid; another live driver is the project's `driver_pid` set by the test.

| SPEC-001 Driver line and Config, and the ticket's Done when | Test | Result |
|---|---|---|
| The three config sources: a loop started with your own copy, with only the kit's `agents.toml`, and with neither shows `The running loop reads: <source>`, the copy's path (also the `RUN_TICKETS_CONFIG` the tab got), the kit file's path, or `built-in defaults` | `config_names_each_of_the_three_sources_of_a_loop_started_here` (main.rs) | pass |
| A save after Start: the kit file was the source; Config saves your own copy with `copy-model`, the view switches to that copy, and the line still names the kit file, before and after a refresh | `a_save_after_start_does_not_change_the_file_the_loop_reads` (main.rs) | pass |
| An open orchestrator with another live driver: `which file this driver reads is not known`, and no `The running loop reads`; the same with no launch at all; once a driver of ours runs, ours wins | `an_open_orchestrator_beside_another_live_driver_says_not_known` (main.rs) | pass |
| Open, no driver: `starting: no driver yet`; ours ended: `the loop started here has ended`; no launch or still starting: none of the new lines | `config_follows_the_open_orchestrator_with_no_driver_and_after_it_ends` (main.rs) | pass |
| Each Config line on screen | `screens_for_config` (main.rs) | pass |

## Screens

`TestBackend` at 110 by 30, written as SVG by `FOREMAN_SHOTS=<absolute path>/docs/verification/foreman-config-line cargo test --manifest-path apps/foreman/Cargo.toml screens_for_config` (cargo runs the test in `apps/foreman`, so a relative path lands there). Each shot is a real start through `FakeSys` in a temporary folder, so the paths on screen are that folder under `/var/folders/.../T/`; a path too long for the row wraps onto the next one. The test checks the line `App::config_line` returns, then the screen for it, before it writes each file.

| File | Shows |
|---|---|
| [1-reads-own-copy.svg](foreman-config-line/1-reads-own-copy.svg) | `The running loop reads: <your own copy's path>` |
| [2-reads-kit-file.svg](foreman-config-line/2-reads-kit-file.svg) | `The running loop reads: <the kit's agents.toml path>` |
| [3-saved-after-start-still-kit-file.svg](foreman-config-line/3-saved-after-start-still-kit-file.svg) | after a save that wrote your own copy (`copy-model`, "On screen: your own file"), the line still names the kit file |
| [4-reads-defaults.svg](foreman-config-line/4-reads-defaults.svg) | `The running loop reads: built-in defaults` |
| [5-other-driver-not-known.svg](foreman-config-line/5-other-driver-not-known.svg) | an open orchestrator beside another live driver: `which file this driver reads is not known` |
| [6-open-no-driver.svg](foreman-config-line/6-open-no-driver.svg) | `starting: no driver yet` |
| [7-loop-ended.svg](foreman-config-line/7-loop-ended.svg) | `the loop started here has ended` |
| [8-no-loop-started-here.svg](foreman-config-line/8-no-loop-started-here.svg) | no loop started here and no driver: the view as before, no new line |

## Green run

`BOARD_OWNER`, `BOARD_OWNER_KIND` and `BOARD_NUMBER` are cleared, as in the earlier foreman proofs, so `scripts/test-board.sh` does not read this shell's board.

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text
running 102 tests
......iii.......................................................i...................... 87/102
...............
test result: ok. 98 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.36s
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
Verdict: GREEN

## Negative control

Break: the Config line reads the config source again when it is drawn, instead of the one recorded at Start. Before the save both give the kit file, so the test's first check passes; after the save the line names your own copy, and the check at line 2710 fails.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_save_after_start
Exit: 101
Output:
```text
---- tests::a_save_after_start_does_not_change_the_file_the_loop_reads stdout ----

thread 'tests::a_save_after_start_does_not_change_the_file_the_loop_reads' (63019435) panicked at src/main.rs:2710:9:
assertion `left == right` failed
  left: Some("The running loop reads: /var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-tk1-21620-cfg-save/config/demo/agents.toml")
 right: Some("The running loop reads: /var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-tk1-21620-cfg-save/projects/demo/.agents/skills/run-tickets/agents.toml")
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_save_after_start_does_not_change_the_file_the_loop_reads

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 101 filtered out; finished in 0.19s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/format!("The running loop reads: {}", l.config_source)/format!("The running loop reads: {}", config_source(p.repo.as_deref().unwrap(), p))/' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Final green run

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text
running 102 tests
.....iii........................................................i...................... 87/102
...............
test result: ok. 98 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.44s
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
Verdict: GREEN

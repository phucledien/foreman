# foreman: Config names the file the loop started here reads

Spec: `docs/specs/SPEC-001-steer-loop-from-app.md`, section "Pinned contract", **Driver line and Config**; ticket TK-2.

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0. The tests start the loop with `FakeSys` (`apps/foreman/src/session.rs`): it records the tab it is asked to open and writes the pid file, so no test opens a tab, starts claude or reaches GitHub. A driver "of ours" is a fake process whose parent is the recorded orchestrator pid; another live driver is the project's `driver_pid` set by the test.

| SPEC-001 Driver line and Config, and the ticket's Done when | Test | Result |
|---|---|---|
| The three config sources: a loop started with your own copy, with only the kit's `agents.toml`, and with neither shows `The running loop reads: <source>`, the copy's path (also the `RUN_TICKETS_CONFIG` the tab got), the kit file's path, or `built-in defaults` | `config_names_each_of_the_three_sources_of_a_loop_started_here` (main.rs) | pass |
| A save after Start: the kit file was the source; Config saves your own copy with `copy-model`, the view switches to that copy, and the line still names the kit file, before and after a refresh | `a_save_after_start_does_not_change_the_file_the_loop_reads` (main.rs) | pass |
| An open orchestrator with another live driver: `which file this driver reads is not known`, and no `The running loop reads`; the same with no launch at all; once a driver of ours runs, ours wins | `an_open_orchestrator_beside_another_live_driver_says_not_known` (main.rs) | pass |
| A pending Start (handoff not yet done) beside another live driver found by a refresh: `which file this driver reads is not known`; the driver line stays `orchestrator starting`, a second `S` is refused with `the project is starting or open in this run` and no second tab is asked for | `a_pending_start_beside_another_live_driver_says_not_known_and_keeps_the_reservation` (main.rs) | pass |
| A driver of ours (parent chain reaches the recorded pid, start time matches) while the terminal cannot confirm the pane: Config still names the recorded source, not the not-known line; `X` then `y` still says `cannot confirm the tab this app started: nothing stopped` and closes nothing | `a_driver_of_ours_names_its_file_while_the_pane_is_unconfirmed` (main.rs) | pass |
| A driver of ours that outlives Stop (`X` `y` closes the tab, the driver keeps running, its parent chain still reaches the recorded pid with its start time): Config still names the recorded source while the Overview says another driver runs; a second `X` says `cannot confirm the tab this app started: nothing stopped` and closes nothing; once the recorded pid's start time changes the line becomes `which file this driver reads is not known`, and with no driver there is no line | `a_driver_of_ours_that_outlives_stop_still_names_its_file` (main.rs) | pass |
| Open, no driver: `starting: no driver yet`; ours ended: `the loop started here has ended`; no launch or still starting: none of the new lines | `config_follows_the_open_orchestrator_with_no_driver_and_after_it_ends` (main.rs) | pass |
| Each Config line on screen | `screens_for_config` (main.rs) | pass |

## Screens

`TestBackend` at 110 by 30, written as SVG by `FOREMAN_SHOTS=<absolute path>/docs/verification/foreman-config-line cargo test --manifest-path apps/foreman/Cargo.toml screens_for_config` (cargo runs the test in `apps/foreman`, so a relative path lands there). Each shot is a real start through `FakeSys` in a temporary folder, so the paths on screen are that folder under `/var/folders/.../T/`; a path too long for the row wraps onto the next one. The test checks the line `App::config_line` returns, then that the Config line block on screen (the rows from below the view's title to the first blank row) equals the whole line, source path and its end included, with whitespace removed so a path wrapped across rows still counts, before it writes each file. The other Config tests check the line on screen the same way, the kit path after a save included. The shot with no line checks that none of the Config lines is on screen.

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

Break: the Config line draws every `/agents.toml` path as `/wrong/agents.toml`, with the right line from `App::config_line`. The screen checks fail. The same break against the save test:

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml config
Exit: 101
Output:
```text
                                                                                                              
                                                                                                              
                                                                                                              
                                                                                                              
                                                                                                              
 1 Overview  2 Tickets  3 Log  4 Config   h/l view · j/k move · tab project · S start · X stop · r read again 


failures:
    tests::config_names_each_of_the_three_sources_of_a_loop_started_here
    tests::screens_for_config

test result: FAILED. 5 passed; 2 failed; 0 ignored; 0 measured; 97 filtered out; finished in 0.27s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's|lines.push(Line::styled(format!(" {text}"), s().fg(color)));|lines.push(Line::styled(format!(" {}", text.replace("/agents.toml", "/wrong/agents.toml")), s().fg(color)));|' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_save_after_start
Exit: 101
Output:
```text
 It is a copy: later changes to the repo's agents.toml do not reach it. Delete it to go back to the repo's    
file.                                                                                                         
                                                                                                              
                                                                                                              
                                                                                                              
 1 Overview  2 Tickets  3 Log  4 Config   saved your copy for demo; the repo is untouched                     
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_save_after_start_does_not_change_the_file_the_loop_reads

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 103 filtered out; finished in 0.19s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's|lines.push(Line::styled(format!(" {text}"), s().fg(color)));|lines.push(Line::styled(format!(" {}", text.replace("/agents.toml", "/wrong/agents.toml")), s().fg(color)));|' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

Break: a pending Start beside another live driver falls through to `driver_state`, which says `Starting`, so no Config line shows.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_pending_start_beside
Exit: 101
Output:
```text
---- tests::a_pending_start_beside_another_live_driver_says_not_known_and_keeps_the_reservation stdout ----

thread 'tests::a_pending_start_beside_another_live_driver_says_not_known_and_keeps_the_reservation' (63252476) panicked at src/main.rs:2797:9:
assertion `left == right` failed
  left: None
 right: Some("which file this driver reads is not known")
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_pending_start_beside_another_live_driver_says_not_known_and_keeps_the_reservation

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 103 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/self.starting.as_ref().is_some_and(|s| s.project == p.name) \&\& p.driver_pid.is_some()/false/' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

Break: the Config line follows the pane-confirmed `ours` instead of the process match, so a driver of ours with the pane unconfirmed shows the not-known line.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_driver_of_ours_names_its_file
Exit: 101
Output:
```text
---- tests::a_driver_of_ours_names_its_file_while_the_pane_is_unconfirmed stdout ----

thread 'tests::a_driver_of_ours_names_its_file_while_the_pane_is_unconfirmed' (63253272) panicked at src/main.rs:2816:9:
assertion `left == right` failed
  left: Some("which file this driver reads is not known")
 right: Some("The running loop reads: /var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-tk1-34105-cfg-pane-unknown/projects/demo/.agents/skills/run-tickets/agents.toml")
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_driver_of_ours_names_its_file_while_the_pane_is_unconfirmed

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 103 filtered out; finished in 0.12s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/&& self.matched.is_some()$/\&\& self.ours.is_some()/' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

Break (round 2): the Config line draws every `agents.toml` path as `agents.toml.bak`. Every test that shows a path on screen goes red: the Config tests, the save test, and the two driver-of-ours tests.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml config
Exit: 101
Output:
```text
                                                                                                              
                                                                                                              
                                                                                                              
                                                                                                              
                                                                                                              
 1 Overview  2 Tickets  3 Log  4 Config   h/l view · j/k move · tab project · S start · X stop · r read again 


failures:
    tests::config_names_each_of_the_three_sources_of_a_loop_started_here
    tests::screens_for_config

test result: FAILED. 5 passed; 2 failed; 0 ignored; 0 measured; 98 filtered out; finished in 0.27s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's|lines.push(Line::styled(format!(" {text}"), s().fg(color)));|lines.push(Line::styled(format!(" {}", text.replace("agents.toml", "agents.toml.bak")), s().fg(color)));|' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_save_after_start
Exit: 101
Output:
```text
 It is a copy: later changes to the repo's agents.toml do not reach it. Delete it to go back to the repo's    
file.                                                                                                         
                                                                                                              
                                                                                                              
                                                                                                              
 1 Overview  2 Tickets  3 Log  4 Config   saved your copy for demo; the repo is untouched                     
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_save_after_start_does_not_change_the_file_the_loop_reads

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 104 filtered out; finished in 0.20s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's|lines.push(Line::styled(format!(" {text}"), s().fg(color)));|lines.push(Line::styled(format!(" {}", text.replace("agents.toml", "agents.toml.bak")), s().fg(color)));|' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_driver_of_ours
Exit: 101
Output:
```text
                                                                                                              
                                                                                                              
                                                                                                              
                                                                                                              
                                                                                                              
 1 Overview  2 Tickets  3 Log  4 Config   h/l view · j/k move · tab project · S start · X stop · r read again 


failures:
    tests::a_driver_of_ours_names_its_file_while_the_pane_is_unconfirmed
    tests::a_driver_of_ours_that_outlives_stop_still_names_its_file

test result: FAILED. 0 passed; 2 failed; 0 ignored; 0 measured; 103 filtered out; finished in 0.28s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's|lines.push(Line::styled(format!(" {text}"), s().fg(color)));|lines.push(Line::styled(format!(" {}", text.replace("agents.toml", "agents.toml.bak")), s().fg(color)));|' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

Break: a launch retired by Stop or a refresh drops its record instead of keeping it for Config, so a driver of ours that outlives Stop shows the not-known line.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml outlives_stop
Exit: 101
Output:
```text
---- tests::a_driver_of_ours_that_outlives_stop_still_names_its_file stdout ----

thread 'tests::a_driver_of_ours_that_outlives_stop_still_names_its_file' (63423711) panicked at src/main.rs:2849:9:
assertion `left == right` failed
  left: Some("which file this driver reads is not known")
 right: Some("The running loop reads: /var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-tk1-15679-cfg-after-stop/projects/demo/.agents/skills/run-tickets/agents.toml")
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_driver_of_ours_that_outlives_stop_still_names_its_file

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 104 filtered out; finished in 0.29s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's|self.recorded = Some(l);|drop(l);|' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Final green run

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text
running 105 tests
.....iii...........................................................i................... 87/105
..................
test result: ok. 101 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.61s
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

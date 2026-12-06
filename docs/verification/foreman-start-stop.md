# foreman: start and stop a project's loop from the Overview

Spec: `docs/specs/SPEC-001-steer-loop-from-app.md`, ticket TK-1 (Bind, Start, Stop, driver line).

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0. Fakes stand in for `rex`, `tmux`, `ps` and claude (`FakeSys` in `apps/foreman/src/session.rs`). Two tests used real tmux, each on its own private, detached server (below); no real Rex tab was opened: see "Not covered".

| Contract bullet (SPEC-001 Verification) | Test in `apps/foreman/src/main.rs` | Result |
|---|---|---|
| `S` opens one tab `<project> orchestrator` in the repo running `orchestrator.sh "/run-tickets"`, with only the allowed environment; stale `BOARD_JSON`, `RUN_TICKETS_CONFIG` and a model override (`RUN_TICKETS_MODEL`) do not reach it; the script itself unsets `RUN_TICKETS_*` and `BOARD_*` and exports the allowed values | `start_opens_one_tab_with_only_the_allowed_environment` | pass |
| `RUN_TICKETS_CONFIG` only when the owner's copy exists | `start_passes_the_owner_copy_only_when_it_exists` | pass |
| The real `orchestrator.sh` and `agents.py`, run by the launch script under a terminal environment that holds stale values, start claude on the copy's model | `start_uses_the_owner_copy_for_the_orchestrator_model` | pass |
| `BOARD_OWNER_KIND=orgs` reaches the real `loop.py` `add_to_board` as `orgs/<owner>/projectsV2/<n>/items`, over a stale `users` value in the terminal's environment | `an_organization_board_reaches_the_loop_as_orgs` | pass |
| Each refusal opens nothing: open or starting in this run, a driver runs, unsaved Config, no repo, no `orchestrator.sh`, no Rex and no tmux, board empty or `your-login`, slug not `FOREMAN_BOARD_REPO`, no slug | `start_refuses_each_condition_and_opens_nothing` | pass |
| One slot for the board: another project cannot start while one is starting, open or held, and the first record is kept | `a_second_project_on_the_same_board_cannot_take_the_slot` | pass |
| The driver check at Start looks at the processes now, not at the last refresh; another repo's driver does not count | `start_checks_the_repo_driver_now_and_not_the_last_refresh` | pass |
| Only python loop processes count as drivers | `only_python_loop_processes_count_as_drivers` (session.rs) | pass |
| Relative roots: the tab's directory, script path, state dir and config path are absolute | `start_resolves_relative_roots_against_the_working_directory` | pass |
| Two repos with the same issue number keep their own PR state; only the bound repo starts | `two_repos_with_the_same_issue_number_keep_apart` | pass |
| A non-GitHub origin at the bound path: its slug is still shown, but there is no `github` slug and no Start | `a_non_github_origin_at_the_bound_path_has_no_start` | pass |
| Only a `github.com` origin counts, `.git` optional; two repos keep their own slug | `only_a_github_origin_counts_and_two_repos_keep_their_own_slug` | pass |
| A second `S` before handoff is refused | `a_second_start_before_handoff_is_refused` | pass |
| The pid file is read once and deleted; the start time is kept | `the_pid_file_is_read_once_and_the_start_time_is_kept` | pass |
| An old token file is not read | `an_old_token_file_is_not_read` | pass |
| A handoff file already there is never reused: each start reserves a new name | `a_handoff_file_already_there_is_never_reused` (session.rs) | pass |
| Next `S` allowed after (a): the terminal refused, no pane | `a_start_the_terminal_refused_is_allowed_again` | pass |
| Next `S` allowed after (b): the app closed the pane and it is gone | `a_start_whose_pane_the_app_closed_is_allowed_again` | pass |
| Held after a failed cleanup | `a_failed_cleanup_holds_the_reservation` | pass |
| Held after a late pane id | `a_late_pane_id_holds_the_reservation` | pass |
| Held when the terminal says it opened something but names no pane | `a_start_with_no_pane_id_is_held` | pass |
| Held when the terminal's reply is inconclusive (non-zero exit or an unparsed reply) | `an_inconclusive_reply_holds_the_reservation`, `an_unparsed_rex_reply_is_not_a_refusal` (session.rs) | pass |
| Held when the cleanup query cannot say the pane is gone | `an_inconclusive_cleanup_query_holds_the_reservation` | pass |
| Held when the pane id is queued after the deadline but before the next poll | `a_late_pane_id_queued_before_the_next_poll_holds_the_reservation` | pass |
| A pid file written after the deadline is not taken; the pane is closed | `a_pid_written_after_the_deadline_is_not_taken` | pass |
| The Rex reply names the new block, including the kit's `block_ids` shape | `rex_json_names_the_new_block`, `the_kit_rex_reply_names_its_block` (session.rs) | pass |
| Rex: the session is resolved from `REX_BLOCK` with `block inspect`, and every call targets `REX_SERVER` (a fake `rex` that logs its arguments) | `rex_is_found_from_the_pane_and_targets_its_server` (session.rs) | pass |
| `X` with no record: the line, no close, no signal | `stop_with_no_record_says_so_and_calls_nothing` | pass |
| `X` after an app restart: the same, the tab stays | `stop_after_a_restart_calls_nothing` | pass |
| `X` asks first; `n` leaves the tab | `stop_asks_first_and_n_leaves_the_tab_open` | pass |
| Stop closes that one block and leaves a sibling | `stop_closes_only_that_pane_and_leaves_a_sibling` | pass |
| A replaced tmux pane is not closed, and the launch is retired | `stop_refuses_a_replaced_pane` | pass |
| A pane replaced between the check and the close is not closed (the close is conditional on the pid) | `stop_does_not_close_a_pane_replaced_after_the_check`; real tmux: `real_tmux_closes_a_pane_only_while_it_holds_the_expected_pid` (session.rs, ignored, run below) | pass |
| A tab closed by hand is retired, so Start runs again | `a_tab_closed_by_hand_is_retired_and_start_runs_again` | pass |
| A loop whose pane and process ended is retired on refresh; `X` then calls nothing | `a_loop_whose_process_ended_is_retired_on_refresh` | pass |
| A launch the terminal cannot place stays held: no Start, no close | `a_launch_the_terminal_cannot_place_stays_held` | pass |
| A close that fails says why | `stop_reports_a_close_that_fails` | pass |
| The noted driver alive 10 s later | `stop_says_when_the_driver_still_runs` | pass |
| A driver that ends in the wait | `stop_waits_out_a_driver_that_ends` | pass |
| A driver pid reused during the wait is not ours | `stop_does_not_mistake_a_reused_driver_pid_for_ours` | pass |
| Driver line: ours, other, open with no driver yet, open with the driver ended, LOOP DONE | `driver_line_names_ours_the_other_and_the_open_states` | pass |
| A driver of ours seen by a refresh is recorded, so its end shows `driver ended` | `a_driver_seen_by_a_refresh_is_recorded` | pass |
| An open orchestrator with another live driver shows that driver | `an_open_orchestrator_with_another_live_driver_shows_that_driver` | pass |
| `orchestrator starting` while reserved | `the_driver_line_shows_a_start_in_progress` | pass |
| The three config sources recorded at start | `config_source_is_the_copy_then_the_kit_file_then_defaults` | pass |
| Real tmux, driven by keys on its own socket: `S` opens the window, the driver under it counts as ours, stale server values do not reach it, `X` and `y` close only that window | `real_tmux_starts_and_stops_a_loop_on_a_private_server` (ignored by default, run below) | pass |
| `TestBackend` screens of each new line and the stop prompt | `screens_for_the_pr` | pass |

The Config line and `o` are TK-2 and TK-3.

## Green run

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text
running 67 tests
test result: ok. 65 passed; 0 failed; 2 ignored; 0 measured; 0 filtered out; finished in 0.49s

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

The `env -u` is there because `scripts/test-board.sh` fails 10 of its checks when `BOARD_*` is set in the caller's shell, as it is on this Mac. The same 10 fail on `origin/main` in a clean worktree, and none fail with the three unset. This PR does not touch it.

## Real tmux run

Each test runs its own tmux server on a socket in a temp dir, detached, so no window reaches the desktop, and kills that server at the end.

`real_tmux_closes_a_pane_only_while_it_holds_the_expected_pid` opens a pane, respawns it (the same pane id with a new pid), and asks `RealSys` to close it expecting the old pid: the pane stays. Expecting the new pid closes it, and the `base` window is left alone. Once the server is gone, the pane reads as gone.

`real_tmux_starts_and_stops_a_loop_on_a_private_server` drives the app by keys. The server's global environment holds a stale `BOARD_JSON` and `RUN_TICKETS_MODEL`. The kit's `orchestrator.sh` and `loop.py` are replaced by a script that records its environment and a `loop.py` that sleeps, so the driver is a real python process under the pane. The test presses `S`, polls until the start is done, refreshes until the driver counts as ours, reads the Overview line, then presses `X` and `y` and lists the server's windows.

Command: cargo test --manifest-path apps/foreman/Cargo.toml real_tmux -- --ignored --nocapture --test-threads=1
Exit: 0
Output:
```text
running 2 tests
test session::tests::real_tmux_closes_a_pane_only_while_it_holds_the_expected_pid ... pane %1 pid 59752 respawned as 59759
close expecting 59752: Here(Some(59759))
close expecting 59759: Gone
windows: base:zsh
no server: Gone
ok
test tests::real_tmux_starts_and_stops_a_loop_on_a_private_server ... launch Some(Launch { project: "demo", terminal: Tmux { socket: "/var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-tk1-59741-real-tmux/tmux.sock" }, pane: "%1", pid: 59799, start_time: "Sun Dec  6 10:00:47 2026", config_source: "built-in defaults", ours_seen: true })
ours Some(59808)
stop: tab closed
windows before stop:
base:zsh
base:demo orchestrator
windows after stop:
base:zsh

ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 65 filtered out; finished in 0.31s
```
Verdict: GREEN

The test also asserts the line `orchestrator open, driver pid <n>` with the driver's pid, `BOARD_OWNER=acme` and `RUN_TICKETS_STATE_DIR` in the recorded environment, no `BOARD_JSON` and no `stale-model` there, the window `base:demo orchestrator` before the stop, the message `tab closed`, and after it a server that still answers with only the `base` window.

## Negative control

Break: start drops `RUN_TICKETS_CONFIG` (the line that adds it to the tab's variables is deleted). The copy says `copy-model`, the kit's `agents.toml` says `repo-model`; the fake claude under the real `orchestrator.sh` records `repo-model` and the test fails.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml start_uses_the_owner_copy
Exit: 101
Output:
```text
thread 'tests::start_uses_the_owner_copy_for_the_orchestrator_model' (60399856) panicked at src/main.rs:1849:9:
claude got: --model
repo-model
/run-tickets

note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::start_uses_the_owner_copy_for_the_orchestrator_model

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 66 filtered out; finished in 0.32s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak '/vars.insert("RUN_TICKETS_CONFIG"/d' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Screens

`TestBackend` at 110 by 30, written as SVG by `FOREMAN_SHOTS=docs/verification/foreman-start-stop cargo test --manifest-path apps/foreman/Cargo.toml screens_for_the_pr`. Each file is checked for its line before it is written.

| File | Shows |
|---|---|
| [1-starting.svg](foreman-start-stop/1-starting.svg) | `orchestrator starting` |
| [2-open-no-driver.svg](foreman-start-stop/2-open-no-driver.svg) | `orchestrator open, no driver yet` |
| [3-open-driver-pid.svg](foreman-start-stop/3-open-driver-pid.svg) | `orchestrator open, driver pid 5000` |
| [4-open-driver-ended.svg](foreman-start-stop/4-open-driver-ended.svg) | `orchestrator open, driver ended` |
| [5-open-other-driver.svg](foreman-start-stop/5-open-other-driver.svg) | an open orchestrator beside another live driver: `driver running (pid 6000)` |
| [6-stop-prompt.svg](foreman-start-stop/6-stop-prompt.svg) | `stop the loop of demo? y/n` |
| [7-stop-tab-closed.svg](foreman-start-stop/7-stop-tab-closed.svg) | `tab closed; no driver of ours was seen` |
| [8-stop-driver-still-runs.svg](foreman-start-stop/8-stop-driver-still-runs.svg) | `driver pid 5000 still runs: stop it from a terminal` |
| [9-start-held.svg](foreman-start-stop/9-start-held.svg) | `start failed: cannot confirm the tab is gone` |
| [10-start-not-bound.svg](foreman-start-stop/10-start-not-bound.svg) | `acme/demo is not the board's repo (FOREMAN_BOARD_REPO)` |
| [11-keys.svg](foreman-start-stop/11-keys.svg) | the keys list with `S, X` |
| [12-stop-no-record.svg](foreman-start-stop/12-stop-no-record.svg) | `cannot confirm the tab this app started: nothing stopped` |
| [13-stop-close-fails.svg](foreman-start-stop/13-stop-close-fails.svg) | `could not close the tab: the terminal refused` |

## Not covered

- No real Rex tab was opened: Rex has no private detached server, so a tab would reach the desktop of a machine a person is using. The `rex` arguments are checked with a fake `rex` that logs them, and the reply shapes come from the real `rex block inspect --json` and the kit's own reply. Still untested here: the real `rex window new`, `rex block inspect -s` and `rex block close` against a live session. See "Needs a human" in the PR.
- Whether the started driver counts as ours, and whether closing the tab ends it, are the spec's open questions for TK-4.

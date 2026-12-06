# foreman: start and stop a project's loop from the Overview

Spec: `docs/specs/SPEC-001-steer-loop-from-app.md`, ticket TK-1 (Bind, Start, Stop, driver line).

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0. Fakes stand in for `rex`, `tmux`, `ps` and claude (`FakeSys` in `apps/foreman/src/session.rs`). Three tests used real tmux, each on its own private, detached server, and one used real python processes (below); no real Rex tab was opened: see "Not covered".

| Contract bullet (SPEC-001 Verification) | Test in `apps/foreman/src/main.rs` | Result |
|---|---|---|
| `S` opens one tab `<project> orchestrator` in the repo running `orchestrator.sh "/run-tickets"`, with only the allowed environment; stale `BOARD_JSON`, `RUN_TICKETS_CONFIG` and a model override (`RUN_TICKETS_MODEL`) do not reach it; the script itself unsets `RUN_TICKETS_*` and `BOARD_*` and exports the allowed values | `start_opens_one_tab_with_only_the_allowed_environment` | pass |
| `RUN_TICKETS_CONFIG` only when the owner's copy exists | `start_passes_the_owner_copy_only_when_it_exists` | pass |
| The real `orchestrator.sh` and `agents.py`, run by the launch script under a terminal environment that holds stale values, start claude on the copy's model | `start_uses_the_owner_copy_for_the_orchestrator_model` | pass |
| `BOARD_OWNER_KIND=orgs` reaches the real `loop.py` `add_to_board` as `orgs/<owner>/projectsV2/<n>/items`, over a stale `users` value in the terminal's environment | `an_organization_board_reaches_the_loop_as_orgs` | pass |
| Each refusal opens nothing: open or starting in this run, a driver runs, unsaved Config, no repo, no `orchestrator.sh`, no Rex and no tmux, board empty or `your-login`, slug not `FOREMAN_BOARD_REPO`, no slug | `start_refuses_each_condition_and_opens_nothing` | pass |
| One slot for the board: another project cannot start while one is starting, open or held, and the first record is kept | `a_second_project_on_the_same_board_cannot_take_the_slot` | pass |
| The driver check at Start looks at the processes now, not at the last refresh; another repo's driver does not count | `start_checks_the_repo_driver_now_and_not_the_last_refresh` | pass |
| A driver counts only when python runs an existing `run-tickets/loop.py` script: not `bash`, not `python -c ... run-tickets/loop.py`, not `python other.py run-tickets/loop.py`, not `-m`, not `-`, not a path that does not exist; options such as `-u` and `-X dev` are skipped, `--` ends the options so `python3 -- <path>/run-tickets/loop.py` counts, and a relative path is taken from the process's working directory | `only_python_running_the_loop_script_counts_as_a_driver` (session.rs); real processes: `real_processes_count_only_when_python_runs_the_loop_script` (session.rs, ignored, run below) | pass |
| Overview, Start and Stop share one driver check (`session::repo_driver`): a decoy that only names the path is not shown or matched for the repo, and the `--` form is | `the_shared_driver_check_matches_the_repo_and_skips_decoys` (session.rs, fake `pgrep`, `ps`, `lsof`); the Overview's `data::driver_for` on real processes: `real_processes_count_only_when_python_runs_the_loop_script` | pass |
| Relative roots: the tab's directory, script path, state dir and config path are absolute | `start_resolves_relative_roots_against_the_working_directory` | pass |
| Two repos with the same issue number keep their own PR state; only the bound repo starts | `two_repos_with_the_same_issue_number_keep_apart` | pass |
| A non-GitHub origin at the bound path: its slug is still shown, but there is no `github` slug and no Start | `a_non_github_origin_at_the_bound_path_has_no_start` | pass |
| Only a `github.com` origin counts, `.git` optional; two repos keep their own slug | `only_a_github_origin_counts_and_two_repos_keep_their_own_slug` | pass |
| A second `S` before handoff is refused | `a_second_start_before_handoff_is_refused` | pass |
| The pid file is read once and deleted; the start time is kept | `the_pid_file_is_read_once_and_the_start_time_is_kept` | pass |
| An old token file is not read | `an_old_token_file_is_not_read` | pass |
| A handoff file already there is never reused: each start reserves a new name | `a_handoff_file_already_there_is_never_reused` (session.rs) | pass |
| Next `S` allowed after (a): the terminal refused, no pane | `a_start_the_terminal_refused_is_allowed_again` | pass |
| Next `S` allowed after (a): the terminal command ran but refused before creating anything (no tmux server at the socket, no Rex server) | `a_start_the_terminal_refused_before_creating_anything_is_allowed_again` | pass |
| The adapters tell a refusal before creation from an uncertain error: tmux `error connecting to` and Rex `no Rex server is running at` are refusals of a new tab, other errors are unknown; a dead tmux pane is exited, a missing row is gone, a malformed row is unknown; for a recorded pane, a tmux socket that cannot be reached (`error connecting to` or `no server running on`) is unknown, not gone | `a_terminal_that_refused_before_creating_anything_is_told_apart` (session.rs, fake `tmux` and `rex`); real tmux: `real_tmux_refusal_and_an_exited_pane_are_told_apart` (session.rs, ignored, run below) | pass |
| A launch is published only once its pid has a start time and holds the pane; a failed process lookup with the pane present closes the pane and frees the slot | `a_start_whose_process_cannot_be_looked_up_is_not_published` | pass |
| The same, when the pane cannot be confirmed gone: held | `a_start_whose_process_and_pane_cannot_be_settled_stays_held` | pass |
| A process that shows up before the deadline is published with its start time | `a_process_seen_before_the_deadline_is_published_with_its_start_time` | pass |
| A start whose pane the terminal cannot list is not published, and is held | `a_start_whose_pane_is_not_listed_is_not_published` | pass |
| The pid file is checked against the deadline after it is read: a reserved empty file filled late is not taken | `a_pid_file_filled_after_the_deadline_is_not_read` | pass |
| Next `S` allowed after (b): the app closed the pane and it is gone | `a_start_whose_pane_the_app_closed_is_allowed_again` | pass |
| Held after a failed cleanup | `a_failed_cleanup_holds_the_reservation` | pass |
| Held after a late pane id | `a_late_pane_id_holds_the_reservation` | pass |
| Held when the terminal says it opened something but names no pane | `a_start_with_no_pane_id_is_held` | pass |
| Held when the terminal's reply is inconclusive (non-zero exit or an unparsed reply) | `an_inconclusive_reply_holds_the_reservation`, `an_unparsed_rex_reply_is_not_a_refusal` (session.rs) | pass |
| Held when the cleanup query cannot say the pane is gone | `an_inconclusive_cleanup_query_holds_the_reservation` | pass |
| Held when the pane id is queued after the deadline but before the next poll | `a_late_pane_id_queued_before_the_next_poll_holds_the_reservation` | pass |
| Published when the pane id and the pid file both arrived before the deadline but the poll comes after it (the inverse of the two rows above and below) | `a_start_whose_handoffs_arrived_in_time_is_published_after_a_late_poll` | pass |
| A pid file written after the deadline is not taken; the pane is closed | `a_pid_written_after_the_deadline_is_not_taken` | pass |
| The Rex reply names the new block, including the kit's `block_ids` shape | `rex_json_names_the_new_block`, `the_kit_rex_reply_names_its_block` (session.rs) | pass |
| Rex: the session is resolved from `REX_BLOCK` with `block inspect`, and every call targets `REX_SERVER` (a fake `rex` that logs its arguments); a block is present when `block ls -s <session> --json` lists it, gone when the list parses without it, and unknown on an error such as a bad session scope or an unparsed list | `rex_is_found_from_the_pane_and_targets_its_server` (session.rs) | pass |
| `X` with no record: the line, no close, no signal | `stop_with_no_record_says_so_and_calls_nothing` | pass |
| `X` after an app restart: the same, the tab stays | `stop_after_a_restart_calls_nothing` | pass |
| `X` asks first; `n` leaves the tab | `stop_asks_first_and_n_leaves_the_tab_open` | pass |
| Stop closes that one block and leaves a sibling | `stop_closes_only_that_pane_and_leaves_a_sibling` | pass |
| A replaced tmux pane is not closed, and the launch is retired | `stop_refuses_a_replaced_pane` | pass |
| A pane replaced between the check and the close is not closed (the close is conditional on the pid) | `stop_does_not_close_a_pane_replaced_after_the_check`; real tmux: `real_tmux_closes_a_pane_only_while_it_holds_the_expected_pid` (session.rs, ignored, run below) | pass |
| A tab closed by hand is retired, so Start runs again | `a_tab_closed_by_hand_is_retired_and_start_runs_again` | pass |
| A loop whose pane and process ended is retired on refresh; `X` then calls nothing | `a_loop_whose_process_ended_is_retired_on_refresh` | pass |
| A launch the terminal cannot place stays held: no Start, no close | `a_launch_the_terminal_cannot_place_stays_held` | pass |
| A retained tmux pane whose orchestrator exited with our pid is kept, distinct from a missing pane, and shown as `orchestrator ended, tab left open`; `X` closes it against that pid | `an_exited_orchestrator_shows_as_ended_and_x_closes_its_retained_pane` | pass |
| `X` leaves a retained pane alone once it no longer holds the recorded pid | `x_leaves_a_retained_pane_that_no_longer_holds_the_recorded_pid` | pass |
| `S` treats an exited orchestrator as ended and starts | `start_treats_an_exited_orchestrator_as_ended` | pass |
| A tmux server that cannot be reached keeps the launch while its orchestrator pid still has its recorded start time, and Start stays refused | `an_unreachable_tmux_server_keeps_a_launch_whose_orchestrator_still_runs` | pass |
| A tmux server that cannot be reached, with `ps` giving no answer at all, keeps the launch | `an_unreachable_tmux_server_with_no_answer_from_ps_keeps_the_launch` | pass |
| A tmux server that cannot be reached retires the launch only on independent evidence: its orchestrator pid is gone, or now has another start time | `an_unreachable_tmux_server_retires_a_launch_whose_orchestrator_is_gone` | pass |
| An exited tmux pane with another pid is retired | `an_exited_tmux_pane_with_another_pid_is_retired` | pass |
| A close that fails says why | `stop_reports_a_close_that_fails` | pass |
| The noted driver alive 10 s later | `stop_says_when_the_driver_still_runs` | pass |
| A driver that ends in the wait | `stop_waits_out_a_driver_that_ends` | pass |
| A driver pid reused during the wait is not ours | `stop_does_not_mistake_a_reused_driver_pid_for_ours` | pass |
| Driver line: ours, other, open with no driver yet, open with the driver ended, unconfirmed when the terminal does not answer, LOOP DONE | `driver_line_names_ours_the_other_and_the_open_states` | pass |
| A driver of ours seen by a refresh is recorded, so its end shows `driver ended` | `a_driver_seen_by_a_refresh_is_recorded` | pass |
| An open orchestrator with another live driver shows that driver | `an_open_orchestrator_with_another_live_driver_shows_that_driver` | pass |
| `orchestrator starting` while reserved | `the_driver_line_shows_a_start_in_progress` | pass |
| The three config sources recorded at start | `config_source_is_the_copy_then_the_kit_file_then_defaults` | pass |
| Real tmux, driven by keys on its own socket: `S` opens the window, the driver under it counts as ours, stale server values do not reach it, `X` and `y` close only that window | `real_tmux_starts_and_stops_a_loop_on_a_private_server` (ignored by default, run below) | pass |
| `TestBackend` screens of each new line, each new Start and Stop message, and the stop prompt | `screens_for_the_pr` | pass |

The Config line and `o` are TK-2 and TK-3.

## Green run

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text
running 85 tests
test result: ok. 81 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.07s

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

## Real tmux and python run

Each tmux test runs its own tmux server on a socket in a temp dir, detached, so no window reaches the desktop, and kills that server at the end.

`real_tmux_closes_a_pane_only_while_it_holds_the_expected_pid` opens a pane, respawns it (the same pane id with a new pid), and asks `RealSys` to close it expecting the old pid: the pane stays. Expecting the new pid closes it, and the `base` window is left alone. Once the server is killed, the pane reads as unknown, not gone: the tmux error alone is not evidence.

`real_tmux_refusal_and_an_exited_pane_are_told_apart` calls `RealSys::open_tab` against a socket with no server: tmux refuses before creating anything, and the start reads as refused. It then runs `sleep 1` in a pane with `remain-on-exit` on. While it runs the pane is here with its pid. With the socket moved aside the pane is unknown, not gone. With a non-listening Unix socket left at the recorded path, tmux says `no server running on ...` and the pane is still unknown, while the live server on the moved socket still lists the same pane and pid. Once the socket is put back the same pane answers. Once the command exits the pane is exited with the same pid, not gone; a close against another pid leaves it, and a close against its pid leaves it gone. After the server is killed with its socket left, and with the socket removed too, the pane is unknown.

`real_tmux_starts_and_stops_a_loop_on_a_private_server` drives the app by keys. The server's global environment holds a stale `BOARD_JSON` and `RUN_TICKETS_MODEL`. The kit's `orchestrator.sh` and `loop.py` are replaced by a script that records its environment and a `loop.py` that sleeps, so the driver is a real python process under the pane. The test presses `S`, polls until the start is done, refreshes until the driver counts as ours, reads the Overview line, then presses `X` and `y` and lists the server's windows.

`real_processes_count_only_when_python_runs_the_loop_script` starts four real `python3` processes from a temp repo: `.agents/skills/run-tickets/loop.py` (the loop), `-- .agents/skills/run-tickets/loop.py` (the `--` form), and `-c ... run-tickets/loop.py` and `-c ... .agents/skills/run-tickets/loop.py` (decoys that only name the path). `RealSys::loop_pids` lists the loop and the `--` form and neither decoy. The Overview's `data::driver_for`, which goes through the same check, finds nothing for the repo while only the decoys run, and the `--` form once it runs. The other pid in `found` is a loop already running on this machine, outside the test.

Command: cargo test --manifest-path apps/foreman/Cargo.toml -- --ignored --nocapture --test-threads=1
Exit: 0
Output:
```text
running 4 tests
test session::tests::real_processes_count_only_when_python_runs_the_loop_script ... loop 22940 dashed 22913 decoy 22893 other 22895 found [12308, 22913, 22940]
overview with decoys only: None
overview with the -- form: Some(22913)
ok
test session::tests::real_tmux_closes_a_pane_only_while_it_holds_the_expected_pid ... pane %1 pid 22969 respawned as 22977
close expecting 22969: Here(Some(22977))
close expecting 22977: Gone
windows: base:zsh
no server: Unknown
ok
test session::tests::real_tmux_refusal_and_an_exited_pane_are_told_apart ... missing socket: Refused("error connecting to /var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-sess-22771-tmux-states/none.sock (No such file or directory)")
pane %1 running: Here(Some(23004))
socket moved aside: Unknown
stale socket at the path: Unknown (no server running on /var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-sess-22771-tmux-states/t.sock)
the live server on the moved socket: Here(Some(23004))
socket put back: Here(Some(23004))
after its command exited: Exited(23004)
closed against pid 23005: Ok(Exited(23004))
closed against pid 23004: Ok(Gone)
server killed, socket left: Unknown
socket removed: Unknown
ok
test tests::real_tmux_starts_and_stops_a_loop_on_a_private_server ... launch Some(Launch { project: "demo", terminal: Tmux { socket: "/var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-tk1-22771-real-tmux/tmux.sock" }, pane: "%1", pid: 23409, start_time: "Sun Dec  6 10:50:27 2026", config_source: "built-in defaults", ours_seen: true })
ours Some(23419)
stop: tab closed
windows before stop:
base:zsh
base:demo orchestrator
windows after stop:
base:zsh

ok

test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 81 filtered out; finished in 4.43s
```
Verdict: GREEN

The key-driven test also asserts the line `orchestrator open, driver pid <n>` with the driver's pid, `BOARD_OWNER=acme` and `RUN_TICKETS_STATE_DIR` in the recorded environment, no `BOARD_JSON` and no `stale-model` there, the window `base:demo orchestrator` before the stop, the message `tab closed`, and after it a server that still answers with only the `base` window.

## Negative control

Break: start drops `RUN_TICKETS_CONFIG` (the line that adds it to the tab's variables is deleted). The copy says `copy-model`, the kit's `agents.toml` says `repo-model`; the fake claude under the real `orchestrator.sh` records `repo-model` and the test fails.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml start_uses_the_owner_copy
Exit: 101
Output:
```text
thread 'tests::start_uses_the_owner_copy_for_the_orchestrator_model' (60898006) panicked at src/main.rs:2020:9:
claude got: --model
repo-model
/run-tickets

note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::start_uses_the_owner_copy_for_the_orchestrator_model

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 77 filtered out; finished in 0.45s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak '/vars.insert("RUN_TICKETS_CONFIG"/d' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Screens

`TestBackend` at 110 by 30, written as SVG by `FOREMAN_SHOTS=docs/verification/foreman-start-stop cargo test --manifest-path apps/foreman/Cargo.toml screens_for_the_pr`. The test checks each file for its line before writing it. Each message in the table below was also found whole in its SVG's text, so none is cut off at the screen's edge. Shots 14 to 38 cover the other new Start and Stop messages and the unconfirmed line, each made by the scenario that produces it.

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
| [9-start-held.svg](foreman-start-stop/9-start-held.svg) | `start failed: cannot confirm the tab is gone` (the reply named no pane) |
| [10-start-not-bound.svg](foreman-start-stop/10-start-not-bound.svg) | `acme/demo is not the board's repo (FOREMAN_BOARD_REPO)` |
| [11-keys.svg](foreman-start-stop/11-keys.svg) | the keys list with `S, X` |
| [12-stop-no-record.svg](foreman-start-stop/12-stop-no-record.svg) | `cannot confirm the tab this app started: nothing stopped` |
| [13-stop-close-fails.svg](foreman-start-stop/13-stop-close-fails.svg) | `could not close the tab: the terminal refused` (a representative close error) |
| [14-start-refused-open.svg](foreman-start-stop/14-start-refused-open.svg) | `the project is starting or open in this run` |
| [15-start-refused-driver.svg](foreman-start-stop/15-start-refused-driver.svg) | `a driver runs for this repo (pid 9)` |
| [16-start-refused-unsaved.svg](foreman-start-stop/16-start-refused-unsaved.svg) | `the config is not saved: s saves it, u drops it` |
| [17-start-refused-no-repo.svg](foreman-start-stop/17-start-refused-no-repo.svg) | `no repo found for this project, so no loop can start` |
| [18-start-refused-no-orchestrator.svg](foreman-start-stop/18-start-refused-no-orchestrator.svg) | `no orchestrator.sh in this repo, so no loop can start` |
| [19-start-refused-no-terminal.svg](foreman-start-stop/19-start-refused-no-terminal.svg) | `no Rex and no tmux, so there is no tab to open` |
| [20-start-refused-board-empty.svg](foreman-start-stop/20-start-refused-board-empty.svg) | `the board is not set: BOARD_OWNER is empty or your-login` |
| [21-start-refused-board-placeholder.svg](foreman-start-stop/21-start-refused-board-placeholder.svg) | `the board is not set: BOARD_OWNER is empty or your-login` |
| [22-start-refused-no-slug.svg](foreman-start-stop/22-start-refused-no-slug.svg) | `no GitHub repo known for this project, so it is not the board's repo` |
| [23-started.svg](foreman-start-stop/23-started.svg) | `started the loop for demo` |
| [24-start-no-pid-tab-closed.svg](foreman-start-stop/24-start-no-pid-tab-closed.svg) | `start failed: no pid within 10 s, the tab is closed` |
| [25-start-process-unconfirmed.svg](foreman-start-stop/25-start-process-unconfirmed.svg) | `start failed: no process confirmed, the tab is closed` |
| [26-start-terminal-refused.svg](foreman-start-stop/26-start-terminal-refused.svg) | `start failed: error connecting to /tmp/t (No such file or directory)` (a representative refusal: no tmux server at the socket) |
| [27-start-reply-unknown-held.svg](foreman-start-stop/27-start-reply-unknown-held.svg) | `start failed: cannot confirm the tab is gone` (the terminal exited non-zero with `Error: request timed out`) |
| [28-start-other-project-open.svg](foreman-start-stop/28-start-other-project-open.svg) | `demo is starting or open in this run, on the same board` |
| [29-start-other-project-held.svg](foreman-start-stop/29-start-other-project-held.svg) | `start failed for demo: cannot confirm the tab is gone` |
| [30-start-outside-overview.svg](foreman-start-stop/30-start-outside-overview.svg) | `S starts a loop from the Overview` |
| [31-stop-outside-overview.svg](foreman-start-stop/31-stop-outside-overview.svg) | `X stops a loop from the Overview` |
| [32-stop-answered-no.svg](foreman-start-stop/32-stop-answered-no.svg) | `nothing stopped` |
| [33-start-no-project.svg](foreman-start-stop/33-start-no-project.svg) | `no project to start` |
| [34-stop-no-project.svg](foreman-start-stop/34-stop-no-project.svg) | `no project to stop` |
| [35-stop-tab-closed-driver-ended.svg](foreman-start-stop/35-stop-tab-closed-driver-ended.svg) | `tab closed` (a driver of ours was seen and ended during the wait) |
| [36-stop-still-open.svg](foreman-start-stop/36-stop-still-open.svg) | `could not close the tab: it is still open` (tmux still lists the pane with our pid after the close) |
| [37-stop-no-answer.svg](foreman-start-stop/37-stop-no-answer.svg) | `could not close the tab: the terminal did not say it is gone` (the presence query after the close has no answer) |
| [38-open-unconfirmed.svg](foreman-start-stop/38-open-unconfirmed.svg) | `orchestrator unconfirmed: no reply` |
| [39-orchestrator-ended-tab-left-open.svg](foreman-start-stop/39-orchestrator-ended-tab-left-open.svg) | `orchestrator ended, tab left open` (the orchestrator exited and tmux keeps its pane with our pid) |

## Not covered

- No real Rex tab was opened: Rex has no private detached server, so a tab would reach the desktop of a machine a person is using. The `rex` arguments are checked with a fake `rex` that logs them, and the reply shapes come from the real `rex block inspect --json` and the kit's own reply. Still untested here: the real `rex window new`, `rex block ls -s` and `rex block close` against a live session. See "Needs a human" in the PR.
- Whether the started driver counts as ours, and whether closing the tab ends it, are the spec's open questions for TK-4.

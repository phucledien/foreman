# foreman: a live run beside a real loop

Spec: `docs/specs/SPEC-001-steer-loop-from-app.md`, section "Tickets", TK-4; ticket #22.

Machine: macOS 27.0 (build 26A428), arm64, rustc 1.100.0, cargo 1.100.0.

A real ticket loop was already running for this repo when the run started: state folder `$TMPDIR/foreman-loop`, driver `.agents/skills/run-tickets/loop.py` (python) pid 2243, two tickets in flight (TK-4 and TK-8) and no row waiting on the owner. The app was built from this branch and run in its own detached tmux server (`tmux -S <socket> -f /dev/null new-session -d`), with `REX_SESSION`, `REX_BLOCK`, `REX_SERVER` and `TMUX` unset so it could not open a Rex tab. No desktop input was sent and no window was brought forward.

## What the live run could and could not show

The real loop owns this repo, so `S` refuses with `a driver runs for this repo (pid 2243)` and nothing is opened. A second loop could not be started on the same board without taking work from the running one, and the ticket's Scope says the live run needs a board set up for the bound repo. So the Start, the copy's model, the real browser and the Stop below are a recorded fallback from the app's tests, not a second live run; the Config line and the `S` refusal are live.

| TK-4 Done when | Evidence | Result |
|---|---|---|
| `S` starting the loop | Live: `S` refused with `a driver runs for this repo (pid 2243)` (shot 2). Success not observed. Fallback: `real_tmux_starts_and_stops_a_loop_on_a_private_server` opens `base:demo orchestrator` on its own tmux server and counts a real python driver under it as ours | refused live; success unverified |
| The agents run the copy's model | Not observed with a real claude. Fallback: `start_uses_the_owner_copy_for_the_orchestrator_model` runs the real `orchestrator.sh` and `agents.py` with a stand-in `claude`: the copy says `copy-model`, the kit says `repo-model`, and the recorded arguments are `--model copy-model /run-tickets` | unverified |
| Config naming that copy's exact path, or the not-known line | Live: the loop was not started here, so Config says `which file this driver reads is not known` (shot 3), beside `On screen: your own file, ~/.config/foreman/foreman/agents.toml`. The exact path of a loop started here is not observed; its test is `config_names_each_of_the_three_sources_of_a_loop_started_here` | not known observed live; exact path unverified |
| `o` brings the browser to that PR | Not observed: `Needs you (0)`, and a person may be using the machine, so no browser was opened. Fallback: `o_opens_the_pr_of_a_waiting_row_else_its_issue` records the URL instead of opening it | unverified |
| The driver pid before and after Stop | Not observed: this app started no loop, so `X` would have no launch record and stop nothing. Expected for that case, per the Stop contract: `cannot confirm the tab this app started: nothing stopped`, with no close or signal call. Fallback: the real tmux test records our driver pid 84749 under orchestrator 84745, then `X` `y` says `tab closed` and the server lists only `base:zsh` | unverified |
| The same agent pids alive after Stop | Not observed. The tests cited (`stop_closes_only_that_pane_and_leaves_a_sibling`, `a_driver_of_ours_that_outlives_stop_still_names_its_file`) keep a fake sibling pane and a fake driver, and neither checks an agent pid, so agent survival is unverified. What the code does: `X` closes the tab and never signals the driver or its agents | unverified |
| README and roadmap updated | This PR (see "README and roadmap") | done |

None of the `S`-started items above was observed live. A genuine run needs a prepared board for the bound repo with one ticket waiting on an owner-path PR and one in flight, and no driver for the repo; the running loop that dispatched this ticket owns the repo, and a second loop on the same board would take its work. Because of that, the roadmap boxes "Start and stop a project's loop", "The loop reads your copy without a line typed by hand", "Answer from Needs you" and "Proven beside a real loop" stay open. "Proven beside a real loop" stays open after TK-4 until a full batch is checked against GitHub (ROADMAP group 1).

## Live run beside the real loop

Command:

```sh
SOCK="$TMPDIR/foreman-live-cap.sock"
tmux -S "$SOCK" -f /dev/null new-session -d -s live -x 120 -y 34 \
  "exec env -u REX_SESSION -u REX_BLOCK -u REX_SERVER -u TMUX \
  '$PWD/apps/foreman/target/release/foreman' --state-root '$TMPDIR' --projects '$HOME/Projects'"
```

The text form against the same state root:

```text
foreman: 0 need you, 2 in flight, driver pid 2243
slate: 6 need you, 0 in flight, no driver
  SL-02 pr #29 needs you: escalate
  SL-20 pr #99 waits for your merge: AGENTS.md, scripts/test-test.sh, scripts/test.sh
  SL-51 pr #121 needs you: escalate
  SL-52 pr #124 needs you: escalate
  SL-60 pr #127 needs you: escalate
  SL-49 pr #131 needs you: escalate
```

The app read the live driver and its two in-flight tickets. The live loop also started this ticket's own implementer with `RUN_TICKETS_CONFIG` set to the owner's copy, and that agent runs `opencode/deepseek-v4.1-flash-free`, the copy's implementer model; the kit's `agents.toml` names `claude`/`claude-opus-5-5` for the implementer. So a live agent reads the copy. This loop was started by the orchestrator, not by `S`, so it does not stand in for the `S`-started check above.

The Overview and the two key results are saved whole:

| Shot | File | Shows |
|---|---|---|
| 1 | [1-overview.txt](foreman-live-run/1-overview.txt) | `driver running (pid 2243)`, `In flight (2)` TK-4 and TK-8, `Needs you (0)` |
| 2 | [2-start-refused.txt](foreman-live-run/2-start-refused.txt) | the bottom line `a driver runs for this repo (pid 2243)` |
| 3 | [3-config-not-known.txt](foreman-live-run/3-config-not-known.txt) | `which file this driver reads is not known`, and `On screen: your own file, ~/.config/foreman/foreman/agents.toml` |
| 4 | [4-status.txt](foreman-live-run/4-status.txt) | the text form above |

## Recorded fallback

The real tmux test starts the loop through the app with `S`, finds the driver under the tab as ours, reads the Overview line, then stops it with `X` and `y` on a private, detached server. The kit's `orchestrator.sh` is replaced by a recorder and its `loop.py` by a `sleep`, so the driver is a real python process but not claude. This shows the app's own Start and Stop bookkeeping, not agent survival: no agent pid is checked.

Command: cargo test --manifest-path apps/foreman/Cargo.toml -- --ignored --nocapture --test-threads=1 real_tmux_starts_and_stops
Exit: 0
Output:
```text
running 1 test
test tests::real_tmux_starts_and_stops_a_loop_on_a_private_server ... launch Some(Launch { project: "demo", terminal: Tmux { socket: "/var/folders/4d/v0l0kswj3275f4kcb5ybpbv80000gp/T/foreman-tk1-84695-real-tmux/tmux.sock" }, pane: "%1", pid: 84745, start_time: "Sun Dec  6 14:14:25 2026", config_source: "built-in defaults", ours_seen: true })
ours Some(84749)
stop: tab closed
windows before stop:
base:zsh
base:demo orchestrator
windows after stop:
base:zsh

ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 113 filtered out; finished in 0.44s
```
Verdict: GREEN

The copy's model: the copy says `copy-model`, the kit says `repo-model`, and the real `orchestrator.sh` plus `agents.py` start the stand-in claude on the copy's model.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml start_uses_the_owner_copy_for_the_orchestrator_model
Exit: 0
Output:
```text

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 113 filtered out; finished in 0.41s
```
Verdict: GREEN

## Green run

`BOARD_OWNER`, `BOARD_OWNER_KIND` and `BOARD_NUMBER` are cleared, as in the earlier foreman proofs, so `scripts/test-board.sh` does not read this shell's board.

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text

running 114 tests
.....iii................................................................i.............. 87/114
...........................
test result: ok. 110 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.59s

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

Break: Start drops `RUN_TICKETS_CONFIG` (the line that adds it to the tab's variables is deleted). The copy says `copy-model`, the kit says `repo-model`; the stand-in claude under the real `orchestrator.sh` records `repo-model` and the test fails.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml start_uses_the_owner_copy_for_the_orchestrator_model
Exit: 101
Output:
```text
running 1 test
tests::start_uses_the_owner_copy_for_the_orchestrator_model --- FAILED

failures:

---- tests::start_uses_the_owner_copy_for_the_orchestrator_model stdout ----

thread 'tests::start_uses_the_owner_copy_for_the_orchestrator_model' (64438414) panicked at src/main.rs:2217:9:
claude got: --model
repo-model
/run-tickets

note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::start_uses_the_owner_copy_for_the_orchestrator_model

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 113 filtered out; finished in 0.36s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak '/vars.insert("RUN_TICKETS_CONFIG"/d' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## README and roadmap

`apps/foreman/README.md` now says which of `S`, `X` and `o` are built and what each does, that `S` names your saved copy for the tab while the manual export is for a terminal launch, that the app writes a temporary pid handoff file when it starts a loop, and that it has run beside a live loop started from a terminal but not yet a loop it started with `S`. `apps/foreman/ROADMAP.md` moves "nothing in this group is built" to what is built, marks the date it was checked, and leaves these boxes open because this run did not show them on the bound board: "The loop reads your copy without a line typed by hand", "Start and stop a project's loop", "Answer from Needs you", and "Proven beside a real loop".

## Not covered, and what a human still has to run

- No real claude agent was started and no real loop was started from the app: the running loop holds the repo, and a second one would take its work from the same board.
- Agent survival after Stop was not checked with a real agent: no agent was started, and the tests cited keep a fake sibling pane and a fake driver and check no agent pid.
- No real browser was opened and the `o` key was not pressed against a real waiting row: `Needs you (0)`, and a person may be using the machine.
- To finish the live run: prepare a board bound to the repo (`FOREMAN_BOARD_REPO`, `BOARD_*`) with one ticket whose PR touches `scripts/`, `.github/` or `.githooks/` (it waits for the owner) and another ticket in flight, stop any driver for the repo, run `cargo run --release` from `apps/foreman`, press `S`, read the agents' model in the tab, press `o` on the waiting row, note the driver pid, press `X` and `y`, and check the driver and agent pids again. Tick those boxes, except "Proven beside a real loop", when it matches. That box stays open until a full batch is checked against GitHub.

## Final green run

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text

running 114 tests
.....iii................................................................i.............. 87/114
...........................
test result: ok. 110 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.71s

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

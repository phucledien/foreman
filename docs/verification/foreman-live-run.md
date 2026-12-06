# foreman: a live run beside a real loop

Spec: `docs/specs/SPEC-001-steer-loop-from-app.md`, section "Tickets", TK-4; ticket #22.

Machine: macOS 27.0 (build 26A428), arm64, rustc 1.100.0, cargo 1.100.0.

A real ticket loop was already running for this repo when the run started: state folder `$TMPDIR/foreman-loop`, driver `.agents/skills/run-tickets/loop.py` (python) pid 2243, two tickets in flight (TK-4 and TK-8) and no row waiting on the owner. The app was built from this branch and run in its own detached tmux server (`tmux -S <socket> -f /dev/null new-session -d`), with `REX_SESSION`, `REX_BLOCK`, `REX_SERVER` and `TMUX` unset so it could not open a Rex tab. No desktop input was sent and no window was brought forward.

## What ran, and on which repo

The `S`, `o` and `X` run below was done by the orchestrator session on a separate private test repo, `phucledien/foreman-live-test` (board `phucledien` project 5), not on this repo, so the loop running this repo was never stopped. Foreman ran in its own Rex tab from commit `a33e916`, with `FOREMAN_BOARD_REPO=phucledien/foreman-live-test`, `BOARD_OWNER=phucledien`, `BOARD_OWNER_KIND=users`, `BOARD_NUMBER=5` and `RUN_TICKETS_FLAGS=--dangerously-skip-permissions` (`live-test-repo/00-env.txt`). The orchestrator sent `S`, `o`, `X` and `y` with `rex send`. `o` opened a real browser tab on the owner's machine, with the owner's agreement; the URL read-back timed out, so the owner saw the tab rather than the run reading it back. The raw captures, `ps` output and test loop log are under `live-test-repo/`.

Separately, this implementer ran the app in a private tmux server beside the loop already running for this repo, read its driver and the `not known` Config line, and saw `S` refuse; that is "Beside this repo" below.

| TK-4 Done when | Observed in | Result |
|---|---|---|
| `S` starting the loop | [03](foreman-live-run/live-test-repo/03-overview-after-S-3s.txt) and [04](foreman-live-run/live-test-repo/04-overview-after-S-12s.txt) show `orchestrator open, no driv` (cut by the pane width); [06](foreman-live-run/live-test-repo/06-overview-running.txt) shows `orchestrator open, driver` and [09](foreman-live-run/live-test-repo/09-status-running.txt) gives `driver pid 28295`; the bottom line says `started the loop for foreman-live-test` | observed |
| The agents run the copy's model | [00](foreman-live-run/live-test-repo/00-env.txt) gives the copy `claude-sonnet-5-5` and the kit default `claude-opus-5-5`; [07](foreman-live-run/live-test-repo/07-agents-after-start.txt) shows the orchestrator `27016` and implementers `28455`/`28606`/`29180` all `claude --model claude-sonnet-5-5` | observed |
| Config naming that copy's exact path, or the not-known line | [05](foreman-live-run/live-test-repo/05-config-after-start.txt) shows `The running loop reads: ~/.config/foreman/foreman-live-test/agents.toml`. Beside this repo, whose loop was not started here, the app showed `which file this driver reads is not known` ([3](foreman-live-run/3-config-not-known.txt)) | observed |
| `o` brings the browser to that PR | [11](foreman-live-run/live-test-repo/11-overview-needs-you.txt) shows `FL-01 #4 waits for your merge ... AGENTS.md`; [12](foreman-live-run/live-test-repo/12-after-o.txt) ends `opened https://github.com/phucledien/foreman-live-test/pull/4`. The browser read-back in [13](foreman-live-run/live-test-repo/13-browser-url.txt) timed out; the owner saw the tab | observed |
| The driver pid before and after Stop | [14](foreman-live-run/live-test-repo/14-before-stop.txt) shows driver `28294`/`28295` and orchestrator `27016`; [15](foreman-live-run/live-test-repo/15-stop-prompt.txt) asks `stop the loop of foreman-live-test? y/n`; [16](foreman-live-run/live-test-repo/16-after-y-2s.txt) and [17](foreman-live-run/live-test-repo/17-after-y-14s.txt) say `tab closed`; [18](foreman-live-run/live-test-repo/18-after-stop.txt) no longer lists the driver or the orchestrator | observed |
| The same agent pids alive after Stop | [18](foreman-live-run/live-test-repo/18-after-stop.txt) lists implementers `28455` and `29180` and reviewers `41770` and `42531` alive with the same start times as [14](foreman-live-run/live-test-repo/14-before-stop.txt) | observed |
| README and roadmap updated | This PR (see "README and roadmap") | done |

This proves `S`, `X` and `o` on a board bound to `phucledien/foreman-live-test`. Because that is a test repo and not a full batch beside this repo, "Proven beside a real loop" stays open (ROADMAP group 1).

## Beside this repo (the loop not started here)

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

The app read the live driver and its two in-flight tickets. The live loop also started this ticket's own implementer with `RUN_TICKETS_CONFIG` set to the owner's copy, and that agent runs `opencode/deepseek-v4.1-flash-free`, the copy's implementer model; the kit's `agents.toml` names `claude`/`claude-opus-5-5` for the implementer. So a live agent reads the copy. This loop was started by the orchestrator, not by `S`; it is the beside-this-repo observation, separate from the test-repo `S` run above.

The Overview and the two key results are saved whole:

| Shot | File | Shows |
|---|---|---|
| 1 | [1-overview.txt](foreman-live-run/1-overview.txt) | `driver running (pid 2243)`, `In flight (2)` TK-4 and TK-8, `Needs you (0)` |
| 2 | [2-start-refused.txt](foreman-live-run/2-start-refused.txt) | the bottom line `a driver runs for this repo (pid 2243)` |
| 3 | [3-config-not-known.txt](foreman-live-run/3-config-not-known.txt) | `which file this driver reads is not known`, and `On screen: your own file, ~/.config/foreman/foreman/agents.toml` |
| 4 | [4-status.txt](foreman-live-run/4-status.txt) | the text form above |

## Tests behind the behaviour

The app's own tests still start and stop a loop on a private tmux server and check the copy's model with a stand-in `claude`. They stay green and are the base for the negative control. The real tmux test starts the loop through the app with `S`, finds the driver under the tab as ours, reads the Overview line, then stops it with `X` and `y` on a private, detached server. The kit's `orchestrator.sh` is replaced by a recorder and its `loop.py` by a `sleep`, so the driver is a real python process but not claude. This shows the app's own Start and Stop bookkeeping, not agent survival: no agent pid is checked.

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

`apps/foreman/README.md` now says which of `S`, `X` and `o` are built and what each does, that `S` names your saved copy for the tab while the manual export is for a terminal launch, that the app writes a temporary pid handoff file when it starts a loop, and that it has run beside a live loop started from a terminal and, on a separate test repo bound with `FOREMAN_BOARD_REPO`, a loop it started with `S`. `apps/foreman/ROADMAP.md` ticks "The loop reads your copy without a line typed by hand", "Start and stop a project's loop", and "Answer from Needs you" (opened in the browser from its row), and leaves "The app can pass a line down" and "Proven beside a real loop" open.

## Not covered, and what a human still has to run

- The `S`, `o` and `X` run was on `phucledien/foreman-live-test`, not on this repo; no loop was started or stopped on this repo, whose driver was left running.
- The browser URL read-back timed out (`live-test-repo/13-browser-url.txt`); the owner saw the opened tab.
- "Proven beside a real loop" stays open: the app has not yet run beside a live loop on this repo for a full batch and matched what it showed to GitHub (ROADMAP group 1).

## Final green run

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text

running 114 tests
......iii...............................................................i.............. 87/114
...........................
test result: ok. 110 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.86s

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

# foreman: open a "Needs you" row in the browser

Spec: `docs/specs/SPEC-001-steer-loop-from-app.md`, section "Pinned contract", **Open**; ticket TK-3.

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0. Each test loads its project through `Project::load` from a real temporary git repo with an `origin` set by `git remote add`. `No Open test presses `r` or otherwise starts the GitHub status lookup, so none reaches GitHub. `FakeSys` (`apps/foreman/src/session.rs`) records each URL the app asks to open, so no test opens a browser. The real opener (`/usr/bin/open` on macOS) is tested with a fake `open` script in its place.

| SPEC-001 Open, and the ticket's Done when | Test | Result |
|---|---|---|
| `o` on a selected waiting row opens its PR on `github.com/<slug>`, else its issue | `o_opens_the_pr_of_a_waiting_row_else_its_issue` (main.rs) | pass |
| No number: `no PR or issue known for <id>`, no browser call | `o_on_a_row_with_no_number_calls_no_browser` (main.rs) | pass |
| Non-GitHub origin: `no GitHub repo known for <project>`, no browser call, though the broad slug is still shown | `o_with_a_non_github_origin_calls_no_browser` (main.rs) | pass |
| The origin is read when `o` is pressed: an origin moved from github.com to gitlab.com opens nothing and says `no GitHub repo known for demo`, both on the next `o` and after the project is read again (`Project::refresh` called directly, not the `r` key, which also asks GitHub) then `o`; moved back to github.com, it opens the new slug | `o_follows_an_origin_changed_after_start` (main.rs) | pass |
| Failure: `could not open <url>` | `o_reports_a_failed_open` (main.rs) | pass |
| An in-flight row selected: no browser call | `o_on_an_in_flight_row_calls_no_browser` (main.rs) | pass |
| Outside the Overview, with nothing waiting, or with no project: no browser call | `o_outside_the_overview_or_with_nothing_waiting_calls_no_browser` (main.rs) | pass |
| Two repos with the same PR number each open their own slug | `o_opens_each_repo_with_its_own_slug_for_the_same_number` (main.rs) | pass |
| The real opener gets the URL as one argument; its error, or an opener that does not run, is a failure | `the_opener_gets_the_url_and_its_failure_is_reported` (session.rs, fake `open`) | pass |
| At 80 columns the whole `could not open <url>` line shows, with only the current view's tab beside it; with no message all four tabs show; a line too long even for that shows alone at 100 columns, and at 80 columns wraps onto two lines that hold all of `could not open https://github.com/an-organization-name/a-rather-long-repository/pull/12345` | `the_open_lines_fit_at_80_columns` (main.rs) | pass |
| In an 80 by 8 terminal a failed Open with a long URL wraps the footer to two rows; the Overview draws in what is left without a panic, and the last two rows hold the whole `could not open <url>` line | `a_failed_open_stays_visible_in_a_short_overview` (main.rs) | pass |
| Each line on screen, and `o` in the keys list | `screens_for_open` (main.rs) | pass |

## Green run

`BOARD_OWNER`, `BOARD_OWNER_KIND` and `BOARD_NUMBER` were set in the shell that ran this; with them set `scripts/test-board.sh` fails 10 of its checks before and after this change, which does not touch `scripts/`. The run below clears them.

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text
running 97 tests
.....iii....................................................i.......................... 87/97
..........
test result: ok. 93 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.08s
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

Break: Open uses the broad `slug` captured at start (any origin) instead of reading the strict GitHub origin when `o` is pressed, so a gitlab.com origin reaches the browser. The test's first check, that no browser call was made, fails.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml o_with_a_non_github_origin
Exit: 101
Output:
```text
failures:

---- tests::o_with_a_non_github_origin_calls_no_browser stdout ----

thread 'tests::o_with_a_non_github_origin_calls_no_browser' (62394141) panicked at src/main.rs:2281:9:
assertion failed: opened(&sys).is_empty()
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::o_with_a_non_github_origin_calls_no_browser

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 95 filtered out; finished in 0.13s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/p\.github_now()/p.slug.clone()/' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

### Negative control: a long line at 80 columns

Break: the bottom bar is held to one line, so a message wider than the screen is cut, as before round 2. The test's check that the last two rows hold the whole long line fails, showing the row that ends at `a-rather-long-repositor`.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml the_open_lines_fit_at_80_columns
Exit: 101
Output:
```text
failures:

---- tests::the_open_lines_fit_at_80_columns stdout ----

thread 'tests::the_open_lines_fit_at_80_columns' (62551095) panicked at src/main.rs:2382:9:
                                                  │                               could not open https://github.com/an-organization-name/a-rather-long-repositor
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::the_open_lines_fit_at_80_columns

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 95 filtered out; finished in 0.14s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/clamp(1, 3)/clamp(1, 1)/' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

### Negative control: a short Overview

Break: the Needs you height goes back to `clamp(3, left.height / 2)`, which panics when the Overview is under six rows tall, as it is at 80 by 8 with a two row footer.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_failed_open_stays_visible_in_a_short_overview
Exit: 101
Output:
```text
failures:

---- tests::a_failed_open_stays_visible_in_a_short_overview stdout ----

thread 'tests::a_failed_open_stays_visible_in_a_short_overview' (62731179) panicked at src/ui.rs:155:45:
min > max. min = 3, max = 2
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_failed_open_stays_visible_in_a_short_overview

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 96 filtered out; finished in 0.08s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/(waiting.len() as u16 + 2).max(3).min(left.height \/ 2)/(waiting.len() as u16 + 2).clamp(3, left.height \/ 2)/' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Screens

`TestBackend` at 110 by 30 (shots 8 and 11 at 80 by 30), written as SVG by `FOREMAN_OPEN_SHOTS=<abs path>/docs/verification/foreman-open cargo test --manifest-path apps/foreman/Cargo.toml screens_for_open`. The test checks each screen for its line before writing it.

| Shot | Line |
|---|---|
| [1-opened-pr](foreman-open/1-opened-pr.svg) | `opened https://github.com/acme/demo/pull/365` |
| [2-opened-issue](foreman-open/2-opened-issue.svg) | `opened https://github.com/acme/demo/issues/12` |
| [3-no-number](foreman-open/3-no-number.svg) | `no PR or issue known for TK-9` |
| [4-in-flight-row](foreman-open/4-in-flight-row.svg) | `o opens a row of Needs you` |
| [5-could-not-open](foreman-open/5-could-not-open.svg) | `could not open https://github.com/acme/demo/pull/365` |
| [6-no-github-repo](foreman-open/6-no-github-repo.svg) | `no GitHub repo known for demo` |
| [7-keys](foreman-open/7-keys.svg) | `o` in the keys list |
| [8-could-not-open-80-columns](foreman-open/8-could-not-open-80-columns.svg) | `could not open https://github.com/acme/demo/pull/365` at 80 columns |
| [9-outside-overview](foreman-open/9-outside-overview.svg) | `o opens a row from the Overview` |
| [10-no-project](foreman-open/10-no-project.svg) | `no project to open` |
| [11-long-url-80-columns](foreman-open/11-long-url-80-columns.svg) | `could not open https://github.com/an-organization-name/a-rather-long-repository/pull/12345` wrapped onto two lines at 80 columns |

## Not covered

No real browser was opened: a person may be using this machine, and the ticket's tests do not need one. TK-4's live run covers `o` bringing the browser to a real PR.

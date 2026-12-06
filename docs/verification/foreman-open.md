# foreman: open a "Needs you" row in the browser

Spec: `docs/specs/SPEC-001-steer-loop-from-app.md`, section "Pinned contract", **Open**; ticket TK-3.

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0. `FakeSys` (`apps/foreman/src/session.rs`) records each URL the app asks to open, so no test opens a browser. The real opener (`/usr/bin/open` on macOS) is tested with a fake `open` script in its place.

| SPEC-001 Open, and the ticket's Done when | Test | Result |
|---|---|---|
| `o` on a selected waiting row opens its PR on `github.com/<slug>`, else its issue | `o_opens_the_pr_of_a_waiting_row_else_its_issue` (main.rs) | pass |
| No number: `no PR or issue known for <id>`, no browser call | `o_on_a_row_with_no_number_calls_no_browser` (main.rs) | pass |
| Non-GitHub origin: `no GitHub repo known for <project>`, no browser call, though the broad slug is still shown | `o_with_a_non_github_origin_calls_no_browser` (main.rs) | pass |
| Failure: `could not open <url>` | `o_reports_a_failed_open` (main.rs) | pass |
| An in-flight row selected: no browser call | `o_on_an_in_flight_row_calls_no_browser` (main.rs) | pass |
| Outside the Overview, with nothing waiting, or with no project: no browser call | `o_outside_the_overview_or_with_nothing_waiting_calls_no_browser` (main.rs) | pass |
| Two repos with the same PR number each open their own slug | `o_opens_each_repo_with_its_own_slug_for_the_same_number` (main.rs) | pass |
| The real opener gets the URL as one argument; its error, or an opener that does not run, is a failure | `the_opener_gets_the_url_and_its_failure_is_reported` (session.rs, fake `open`) | pass |
| Each line on screen, and `o` in the keys list | `screens_for_open` (main.rs) | pass |

## Green run

`BOARD_OWNER`, `BOARD_OWNER_KIND` and `BOARD_NUMBER` were set in the shell that ran this; with them set `scripts/test-board.sh` fails 10 of its checks before and after this change, which does not touch `scripts/`. The run below clears them.

Command: env -u BOARD_OWNER -u BOARD_OWNER_KIND -u BOARD_NUMBER scripts/test.sh
Exit: 0
Output:
```text
running 94 tests
.....iii..................................................i............................ 87/94
.......
test result: ok. 90 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.15s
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

Break: the Open check uses the broad `slug` (any origin) instead of the strict `github` one, so a non-GitHub origin would reach the browser. The test sees a browser call and the wrong line.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml o_with_a_non_github_origin
Exit: 101
Output:
```text
---- tests::o_with_a_non_github_origin_calls_no_browser stdout ----

thread 'tests::o_with_a_non_github_origin_calls_no_browser' (62009772) panicked at src/main.rs:2260:9:
assertion `left == right` failed
  left: "opened https://github.com/acme/demo/pull/365"
 right: "no GitHub repo known for demo"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::o_with_a_non_github_origin_calls_no_browser

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 93 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: perl -0pi -e 's/let Some\(slug\) = p\.github\.clone\(\) else \{\n(\s+)self\.message = format!\("no GitHub repo known for \{\}", p\.name\)/let Some(slug) = p.slug.clone() else {\n$1self.message = format!("no GitHub repo known for {}", p.name)/' apps/foreman/src/main.rs (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Screens

`TestBackend` at 110 by 30, written as SVG by `FOREMAN_OPEN_SHOTS=<abs path>/docs/verification/foreman-open cargo test --manifest-path apps/foreman/Cargo.toml screens_for_open`. The test checks each screen for its line before writing it.

| Shot | Line |
|---|---|
| [1-opened-pr](foreman-open/1-opened-pr.svg) | `opened https://github.com/acme/demo/pull/365` |
| [2-opened-issue](foreman-open/2-opened-issue.svg) | `opened https://github.com/acme/demo/issues/12` |
| [3-no-number](foreman-open/3-no-number.svg) | `no PR or issue known for TK-9` |
| [4-in-flight-row](foreman-open/4-in-flight-row.svg) | `o opens a row of Needs you` |
| [5-could-not-open](foreman-open/5-could-not-open.svg) | `could not open https://github.com/acme/demo/pull/365` |
| [6-no-github-repo](foreman-open/6-no-github-repo.svg) | `no GitHub repo known for demo` |
| [7-keys](foreman-open/7-keys.svg) | `o` in the keys list |

## Not covered

No real browser was opened: a person may be using this machine, and the ticket's tests do not need one. TK-4's live run covers `o` bringing the browser to a real PR.

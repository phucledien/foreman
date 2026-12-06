# foreman: a settled PR shows as merged or closed in Tickets

Ticket: TK-11 (issue #31). No spec.

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0. The GitHub lookup now goes through `Sys::github` (`apps/foreman/src/session.rs`). In tests `FakeSys` answers from a map and records each path it was asked, so no test calls `gh`. The real lookup is tested with a fake `gh` script in its place.

| Check | Test | Result |
|---|---|---|
| A row whose PR GitHub reports merged shows `merged`; closed unmerged shows `closed`; same lookup (`Project::check_open`) and `settled` rule as the Overview | `the_tickets_view_shows_what_github_says_of_each_pr_and_issue`, `the_overview_and_the_tickets_view_agree_on_what_is_settled` (main.rs) | pass |
| A row with no GitHub answer keeps its log state (`#34` stays `review round 2`; `TK-10`, whose issue is open, stays `seen`) | `the_tickets_view_shows_what_github_says_of_each_pr_and_issue` | pass |
| A ticket that only ever had `WAIT <id>` lines is looked up by its issue title; when the issue is closed its row is **dimmed** and reads `closed` (it stays in the list) | `the_tickets_view_shows_what_github_says_of_each_pr_and_issue` (row colour checked), `only_a_ticket_with_nothing_but_wait_lines_is_looked_up_by_its_title` | pass |
| A reopened PR or issue goes back to its log state on the next lookup: `#25` reads `needs you` and is in Needs you again, TK-3 reads `seen` and is no longer dimmed | `a_reopened_pr_or_issue_goes_back_to_its_log_state` | pass |
| Only a `merged` answer is left out of the next lookup; `closed` and unanswered keys are asked again; a ticket the log shows `MERGED` is never asked | `a_merged_answer_is_not_asked_again_and_a_closed_or_missing_one_is`, `the_tickets_view_shows_what_github_says_of_each_pr_and_issue` | pass |
| A `MERGED` line in the log wins over an older `closed` answer | `a_merged_line_in_the_log_wins_over_an_older_closed_answer` | pass |
| The Overview's In flight rows keep the log label (driver handles decide that list); the same ticket reads `merged` in Tickets | `the_overview_in_flight_rows_keep_the_driver_label` | pass |
| The real lookup runs `gh api <path> --jq <filter>` and a failed `gh` gives no answer | `the_github_lookup_hands_gh_the_path_and_the_filter` (session.rs, fake `gh`) | pass |
| Screens before, after and after a reopen | `screens_for_settled_rows` (main.rs) | pass |

Each negative control below was also run by hand with the break in place to read the failing line: the line named in each section is the assertion that failed. negctl restored each break with git checkout and ran the test green again (exit 0).

## Negative control: the Tickets view ignores GitHub

Break: `draw_tickets` passes `None` instead of the settled state, so the rows go back to the log label. Fails at main.rs:3003, `row(&s, "TK-7").contains("#18    merged ")`.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml the_tickets_view_shows_what_github_says
Exit: 101
Output:
```text
                                                                │                                             
                                                                │                                             
                                                                │                                             
                                                                │                                             
                                                                │                                             
 1 Overview  2 Tickets  3 Log  4 Config   h/l view · j/k move · tab project · S start · X stop · r read again 
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::the_tickets_view_shows_what_github_says_of_each_pr_and_issue

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 113 filtered out; finished in 0.03s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/ticket_line(t, crate::settled_as(app.pr_state.get(&p.name), t), i == app.row/ticket_line(t, None, i == app.row/' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Negative control: a WAIT-only ticket is never looked up

Break: `github_key` no longer returns the ticket id for a ticket with only `WAIT` lines, so TK-3 is never asked about. Fails at main.rs:3006, `row(&s, "TK-3").contains("closed ")`.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml the_tickets_view_shows_what_github_says
Exit: 101
Output:
```text
                                                                │                                             
                                                                │                                             
                                                                │                                             
                                                                │                                             
                                                                │                                             
 1 Overview  2 Tickets  3 Log  4 Config   h/l view · j/k move · tab project · S start · X stop · r read again 
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::the_tickets_view_shows_what_github_says_of_each_pr_and_issue

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 113 filtered out; finished in 0.03s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/} else if self.only_waits() {/} else if false \&\& self.only_waits() {/' apps/foreman/src/data.rs && rm apps/foreman/src/data.rs.bak (changed: apps/foreman/src/data.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Negative control: a closed answer is never asked again

Break: the lookup asks only keys whose cached answer is `open` or missing, as in round 1. Fails at main.rs:3079, `row(&s, "TK-1").contains("#25    needs you ")`.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_reopened_pr_or_issue_goes_back
Exit: 101
Output:
```text
                                                                │                                             
                                                                │                                             
                                                                │                                             
                                                                │                                             
                                                                │                                             
 1 Overview  2 Tickets  3 Log  4 Config   h/l view · j/k move · tab project · S start · X stop · r read again 
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_reopened_pr_or_issue_goes_back_to_its_log_state

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 113 filtered out; finished in 0.04s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/is_none_or(|s| s != "merged")/is_none_or(|s| s == "open")/' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Negative control: an older closed answer beats the log

Break: `settled_as` no longer checks for a `MERGED` log line first. Fails at main.rs:3099, the TK-1 row does not read `#25    merged`.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml a_merged_line_in_the_log_wins
Exit: 101
Output:
```text
                                                                │                                             
                                                                │                                             
                                                                │                                             
                                                                │                                             
                                                                │                                             
 1 Overview  2 Tickets  3 Log  4 Config   h/l view · j/k move · tab project · S start · X stop · r read again 
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_merged_line_in_the_log_wins_over_an_older_closed_answer

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 113 filtered out; finished in 0.03s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/if t.phase == data::Phase::Merged || !settled(known, t) {/if !settled(known, t) {/' apps/foreman/src/main.rs && rm apps/foreman/src/main.rs.bak (changed: apps/foreman/src/main.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Negative control: the In flight rows take the GitHub label

Break: the Overview passes the settled state to its In flight rows. Fails at main.rs:3112, `row(&s, "TK-12").contains("review round 2")`.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml the_overview_in_flight_rows_keep
Exit: 101
Output:
```text
                                                                    │                                         
                                                                    │                                         
                                                                    │                                         
                                                                    │                                         
                                                                    │                                         
 1 Overview  2 Tickets  3 Log  4 Config   h/l view · j/k move · tab project · S start · X stop · r read again 
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::the_overview_in_flight_rows_keep_the_driver_label

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 113 filtered out; finished in 0.03s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/map(|(i, t)| ticket_line(t, None, app.row == waiting.len() + i, body.width))/map(|(i, t)| ticket_line(t, crate::settled_as(app.pr_state.get(\&p.name), t), app.row == waiting.len() + i, body.width))/' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Screens

`TestBackend` at 110 by 30, written as SVG by `FOREMAN_SETTLED_SHOTS=<abs path>/docs/verification/foreman-settled cargo test --manifest-path apps/foreman/Cargo.toml screens_for_settled_rows`. The test checks each screen for its line before writing it.

| Shot | Line |
|---|---|
| [1-tickets-before](foreman-settled/1-tickets-before.svg) | Before GitHub answers: TK-7 `waits for your merge`, TK-1 `needs you`, TK-9 `review round 1`, TK-3 `seen` |
| [2-tickets-after](foreman-settled/2-tickets-after.svg) | After: TK-7 and TK-9 `merged`, TK-1 `closed` (dimmed), TK-3 `closed` (dimmed), TK-10 and TK-12 keep their log state |
| [3-overview-after](foreman-settled/3-overview-after.svg) | The Overview with the same answers: `Needs you (0)`, TK-12 In flight with `review round 2` |
| [4-tickets-reopened](foreman-settled/4-tickets-reopened.svg) | After #25 and TK-3's issue reopen: TK-1 `needs you`, TK-3 `seen` |

## Not covered

No test calls the real GitHub. The issue title search (`search/issues?q=repo:<slug>+is:issue+in:title+<id>` with the filter in `Project::check_open`) was run once by hand against this repo for TK-3 and printed `closed`.

## Final green run

`BOARD_OWNER`, `BOARD_OWNER_KIND` and `BOARD_NUMBER` were set in the shell that ran this; `scripts/test-board.sh` clears them itself. Run after every break above was restored.

Command: scripts/test.sh
Exit: 0
Output:
```text
running 114 tests
.....iii................................................................i.............. 87/114
...........................
test result: ok. 110 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.53s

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

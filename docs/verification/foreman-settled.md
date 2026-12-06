# foreman: a settled PR shows as merged or closed in Tickets

Ticket: TK-11 (issue #31). No spec.

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0. The GitHub lookup now goes through `Sys::github` (`apps/foreman/src/session.rs`). In tests `FakeSys` answers from a map and records each path it was asked, so no test calls `gh`. The real lookup is tested with a fake `gh` script in its place.

| Done when | Test | Result |
|---|---|---|
| A row whose PR GitHub reports merged shows `merged`; closed unmerged shows `closed`; same lookup (`Project::check_open`) and `settled` rule as the Overview | `the_tickets_view_shows_what_github_says_of_each_pr_and_issue`, `the_overview_and_the_tickets_view_agree_on_what_is_settled` (main.rs) | pass |
| A row with no GitHub answer keeps its log state (`#34` stays `review round 2`; `TK-10`, whose issue is open, stays `seen`) | `the_tickets_view_shows_what_github_says_of_each_pr_and_issue` | pass |
| A ticket that only ever had `WAIT <id>` lines is looked up by its issue title; when the issue is closed its row is **dimmed** and reads `closed` (it stays in the list) | `the_tickets_view_shows_what_github_says_of_each_pr_and_issue` (row colour checked), `only_a_ticket_with_nothing_but_wait_lines_is_looked_up_by_its_title` | pass |
| A ticket the log already shows `MERGED` is not asked; an answer that settled a row is not asked again; one without an answer is | `the_tickets_view_shows_what_github_says_of_each_pr_and_issue`, `a_settled_answer_is_not_asked_again_and_a_missing_one_is` | pass |
| The real lookup runs `gh api <path> --jq <filter>` and a failed `gh` gives no answer | `the_github_lookup_hands_gh_the_path_and_the_filter` (session.rs, fake `gh`) | pass |
| Screens before and after | `screens_for_settled_rows` (main.rs) | pass |

## Green run

`BOARD_OWNER`, `BOARD_OWNER_KIND` and `BOARD_NUMBER` were set in the shell that ran this; `scripts/test-board.sh` clears them itself.

Command: scripts/test.sh
Exit: 0
Output:
```text
running 111 tests
.......i..ii..........................................................i................ 87/111
........................
test result: ok. 107 passed; 0 failed; 4 ignored; 0 measured; 0 filtered out; finished in 3.58s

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

## Negative control: the Tickets view ignores GitHub

Break: `draw_tickets` passes `None` instead of the settled state, so the rows go back to the log label. The test fails on its first check after the answers, at `row(&s, "TK-7").contains("#18    merged ")` (main.rs line 3003 in this run).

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

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 110 filtered out; finished in 0.03s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/ticket_line(t, crate::settled_as(app.pr_state.get(&p.name), t), i == app.row/ticket_line(t, None, i == app.row/' apps/foreman/src/ui.rs && rm apps/foreman/src/ui.rs.bak (changed: apps/foreman/src/ui.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Negative control: a WAIT-only ticket is never looked up

Break: `github_key` no longer returns the ticket id for a ticket with only `WAIT` lines, so TK-3 is never asked about. The test fails at `row(&s, "TK-3").contains("closed ")` (main.rs line 3006 in this run).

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

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 110 filtered out; finished in 0.03s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

Broke: sed -i.bak 's/} else if self.only_waits() {/} else if false \&\& self.only_waits() {/' apps/foreman/src/data.rs && rm apps/foreman/src/data.rs.bak (changed: apps/foreman/src/data.rs). Restored with git checkout; the tree is clean and the test is green again (exit 0).

## Screens

`TestBackend` at 110 by 30, written as SVG by `FOREMAN_SETTLED_SHOTS=<abs path>/docs/verification/foreman-settled cargo test --manifest-path apps/foreman/Cargo.toml screens_for_settled_rows`. The test checks each screen for its line before writing it.

| Shot | Line |
|---|---|
| [1-tickets-before](foreman-settled/1-tickets-before.svg) | Before GitHub answers: TK-7 `waits for your merge`, TK-1 `needs you`, TK-9 `review round 1`, TK-3 `seen` |
| [2-tickets-after](foreman-settled/2-tickets-after.svg) | After: TK-7 and TK-9 `merged`, TK-1 `closed` (dimmed), TK-3 `closed` (dimmed), TK-10 and TK-12 keep their log state |
| [3-overview-after](foreman-settled/3-overview-after.svg) | The Overview with the same answers: `Needs you (0)` |

## Not covered

No test calls the real GitHub. The issue title search (`search/issues?q=repo:<slug>+is:issue+in:title+<id>` with the filter in `Project::check_open`) was run once by hand against this repo for TK-3 and printed `closed`.

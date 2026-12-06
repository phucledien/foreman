# States

Every screen state, the code that owns it and the test that proves it. Add a row when a spec lands. A project with no UI can delete this file and its row in `README.md`.

| Screen | Empty | Loading | Ready | Error | Design file | Owner in code | Test |
|---|---|---|---|---|---|---|---|
| foreman Overview, Open (`o`) status lines | `no project to open` | none: Open is one synchronous call | `opened <url>` | `no PR or issue known for <id>`, `no GitHub repo known for <project>`, `could not open <url>`, `o opens a row of Needs you`, `o opens a row from the Overview` | SPEC-001 Open; shots in `docs/verification/foreman-open/` | `App::open_row` (`apps/foreman/src/main.rs`), `draw_bottom` (`apps/foreman/src/ui.rs`) | `screens_for_open`, `the_open_lines_fit_at_80_columns` (`apps/foreman/src/main.rs`) |
| foreman Tickets rows | `Tickets (0)`, no rows | rows keep their log label until GitHub answers | `merged` (from the log or GitHub), `closed` (dimmed), a reopened PR or issue back to its log label; Overview In flight rows keep the log label | no GitHub answer: the row keeps its log label | shots in `docs/verification/foreman-settled/` | `settled_as`, `App::ask_github` (`apps/foreman/src/main.rs`), `ticket_line`, `draw_tickets` (`apps/foreman/src/ui.rs`) | `the_tickets_view_shows_what_github_says_of_each_pr_and_issue`, `a_reopened_pr_or_issue_goes_back_to_its_log_state`, `a_merged_line_in_the_log_wins_over_an_older_closed_answer`, `the_overview_in_flight_rows_keep_the_driver_label`, `screens_for_settled_rows` (`apps/foreman/src/main.rs`) |
| foreman keys help (`?`) | | | the `o` row | | shot `7-keys` | `draw_help` (`apps/foreman/src/ui.rs`) | `screens_for_open` (`apps/foreman/src/main.rs`) |

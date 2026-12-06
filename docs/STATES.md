# States

Every screen state, the code that owns it and the test that proves it. Add a row when a spec lands. A project with no UI can delete this file and its row in `README.md`.

| Screen | Empty | Loading | Ready | Error | Design file | Owner in code | Test |
|---|---|---|---|---|---|---|---|
| foreman Overview, Open (`o`) status lines | `no project to open` | none: Open is one synchronous call | `opened <url>` | `no PR or issue known for <id>`, `no GitHub repo known for <project>`, `could not open <url>`, `o opens a row of Needs you`, `o opens a row from the Overview` | SPEC-001 Open; shots in `docs/verification/foreman-open/` | `App::open_row` (`apps/foreman/src/main.rs`), `draw_bottom` (`apps/foreman/src/ui.rs`) | `screens_for_open`, `the_open_lines_fit_at_80_columns` (`apps/foreman/src/main.rs`) |
| foreman keys help (`?`) | | | the `o` row | | shot `7-keys` | `draw_help` (`apps/foreman/src/ui.rs`) | `screens_for_open` (`apps/foreman/src/main.rs`) |

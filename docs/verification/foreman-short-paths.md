# foreman: a path under home is shown with a tilde

Machine: macOS 27.0, rustc 1.100.0, cargo 1.100.0.

The Log and Config titles showed the full path of the log and of the repo. They now use the same short form as the saved config's path.

| Check | How | Result |
|---|---|---|
| A path under the home folder starts with `~`; a path outside it is unchanged | `a_path_under_home_is_shown_short` | pass |
| The two titles in the real app | the recording in the README: `~/Projects/notes-app` in Config, `~/loop-state/notes-app-loop/loop.log` in Log | pass |

## Negative control

Break: the short form returns the full path.

Command: cargo test --quiet --manifest-path apps/foreman/Cargo.toml
Exit: 101
Output:
```text
---- data::tests::a_path_under_home_is_shown_short stdout ----

thread 'data::tests::a_path_under_home_is_shown_short' (56209507) panicked at src/data.rs:514:9:
assertion `left == right` failed
  left: "<home>/Projects/demo"
 right: "~/Projects/demo"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    data::tests::a_path_under_home_is_shown_short

test result: FAILED. 15 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.17s

error: test failed, to rerun pass `--bin foreman`
```
Verdict: RED, as expected

The home folder in the output above is written as `<home>`. negctl restored the file with git checkout and the test went green again (exit 0).

## Final green run

Command: cargo test --manifest-path apps/foreman/Cargo.toml
Exit: 0
Output:
```text
test result: ok. 16 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out
```
Verdict: GREEN

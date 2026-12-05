# loop-tui

A terminal app that shows what the ticket loop is doing on every project on this machine, and what waits on you. It reads the files the driver already writes. It writes nothing and needs no service.

It is a first cut: a viewer. Editing the config, starting the loop and sending a message to an agent are not built.

## Run

Needs [Rust](https://rustup.rs) 1.85 or later.

```sh
cd apps/loop-tui
cargo run --release              # the app; ? shows the keys, q quits
cargo run --release -- --status  # the same overview as text, for a script or an agent
cargo test
```

It lists every `<name>-loop` folder under `$TMPDIR` that holds a `loop.log`, and pairs it with the repo `~/Projects/<name>`. `--state-root` and `--projects` change the two folders. A copy of the kit that kept the placeholder names writes to `ticket-loop`, which shows up as the project `ticket`.

## Views

| Key | View | Shows |
|---|---|---|
| `1` | Overview | "Needs you" first (an owner merge, an escalation, a stall), then the tickets the driver holds now, the driver's pid or its absence, and the tail of the log |
| `2` | Tickets | Every ticket in the log with its PR and state, and the selected one's own log lines |
| `3` | Log | The whole log, the three alert lines in red |
| `4` | Config | Which harness and model run each role, read from `.claude/skills/run-tickets/agents.toml` when the repo has one |

`h` and `l` change the view, `j` and `k` move, `p` or tab changes the project, `r` asks GitHub again.

The text form, on a made-up log:

```text
demo: 2 need you, 0 in flight, no driver (not checked against GitHub)
  TK-1 pr #21 waits for your merge: docs/specs/SPEC-001.md
  TK-2 pr #22 needs you: three review rounds
```

## What "needs you" means

The log said so (`OWNER MERGE`, `NEED HUMAN` or `STALL`) and GitHub says the PR or issue is still open. The log has no line for a PR you merged by hand, so each waiting ticket is checked with one read-only `gh api` call at start, every 90 seconds and on `r`. The app does not read the board.

## Limits

- The kit has no `agents.toml` yet, so the Config view says that every role runs on the loop's default.
- The log has times and no dates, so the app cannot say how long something has waited.
- A failed GitHub check leaves the ticket in the list with no mark that it was not checked.
- No mouse and no search.
- Run on macOS only.

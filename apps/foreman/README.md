# foreman

A terminal app that shows what the ticket loop is doing on every project on this machine, and what waits on you. It reads the files the driver already writes and needs no service. It writes one file, and only when you save in the Config view: a repo's `agents.toml`.

It is a first cut. Starting the loop and sending a message to an agent are not built.

## Run

Needs [Rust](https://rustup.rs) 1.85 or later.

```sh
cd apps/foreman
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
| `4` | Config | Which harness and model run each role, and the two limits for Claude agents, from `.claude/skills/run-tickets/agents.toml`. You can change them here |

`h` and `l` change the view, `j` and `k` move, `p` or tab changes the project, `r` asks GitHub again.

The text form, on a made-up log:

```text
demo: 2 need you, 0 in flight, no driver (not checked against GitHub)
  TK-1 pr #21 waits for your merge: docs/specs/SPEC-001.md
  TK-2 pr #22 needs you: three review rounds
```

## Changing who runs a role

In the Config view, `j` and `k` pick a row. Space moves a role to the next harness (claude, codex, opencode) or flips a limit; `e` types a model name or a size; `s` saves and `u` drops the changes.

- A save rewrites only the values you changed. Comments, spacing and the rest of the file stay.
- The file is written in the repo's main checkout and is not committed. Agents started after the save use it; running agents keep what they started with.
- Changing the harness clears the model, since each harness has its own model names. No model means the harness's default.
- The orchestrator stays on claude. A size is a token count of 100000 or more, or `off`.
- A repo is only written when its loop can read the file, that is when `agents.py` sits beside `agent.sh`. Otherwise the view shows what it finds and changes nothing.
- With unsaved changes, `q` and the project switch wait until you save or drop them.

## What "needs you" means

The log said so (`OWNER MERGE`, `NEED HUMAN` or `STALL`) and GitHub says the PR or issue is still open. The log has no line for a PR you merged by hand, so each waiting ticket is checked with one read-only `gh api` call at start, every 90 seconds and on `r`. The app does not read the board.

## Limits

- The kit has no `agents.toml` and no `agents.py` yet, so on a stock copy the Config view has nothing to set.
- A saved file is an uncommitted change in the main checkout. The driver pulls `main` there after each merge; the pull keeps your change, and it fails if a merged PR also changed `agents.toml`, until you commit or drop yours.
- Not yet run against a live loop: no agent has been started from a file this app saved.
- Model names are free text: the app does not ask a harness which models it has.
- Permission flags and the per-run environment overrides are not shown.
- The log has times and no dates, so the app cannot say how long something has waited.
- A failed GitHub check leaves the ticket in the list with no mark that it was not checked.
- No mouse and no search.
- Run on macOS only.

# foreman

A terminal app that shows what the ticket loop is doing on every project on this machine, and what waits on you. It reads the files the driver already writes and needs no service. It writes one file, and only when you save in the Config view: your own copy of a repo's `agents.toml`, kept outside the repo.

It is a first cut. Starting the loop and sending a message to an agent are not built. [ROADMAP.md](ROADMAP.md) lists what has to work and what is done.

## Run

Needs [Rust](https://rustup.rs) 1.85 or later.

```sh
cd apps/foreman
cargo run --release              # the app; ? shows the keys, q quits
cargo run --release -- --status  # the same overview as text, for a script or an agent
cargo test
```

It lists every `<name>-loop` folder under `$TMPDIR` that holds a `loop.log`, and pairs it with the repo `~/Projects/<name>`. `--state-root` and `--projects` change the two folders, and `--config-root` the folder your saved configs go to. A copy of the kit that kept the placeholder names writes to `ticket-loop`, which shows up as the project `ticket`.

## Views

| Key | View | Shows |
|---|---|---|
| `1` | Overview | "Needs you" first (an owner merge, an escalation, a stall), then the tickets the driver holds now, the driver's pid or its absence, and the tail of the log |
| `2` | Tickets | Every ticket in the log with its PR and state, and the selected one's own log lines |
| `3` | Log | The whole log, the three alert lines in red |
| `4` | Config | Which harness and model run each role, and the two limits for Claude agents, from your own copy if you saved one, else from the repo's `.agents/skills/run-tickets/agents.toml`. You can change them here |

`h` and `l` change the view, `j` and `k` move, `p` or tab changes the project, `r` asks GitHub again.

The text form, on a made-up log:

```text
demo: 2 need you, 0 in flight, no driver (not checked against GitHub)
  TK-1 pr #21 waits for your merge: docs/specs/SPEC-001.md
  TK-2 pr #22 needs you: three review rounds
```

## Changing who runs a role

In the Config view, `j` and `k` pick a row. Space moves a role to the next harness (claude, codex, opencode) or flips a limit; `e` types a model name or a size; `s` saves and `u` drops the changes.

- A save never writes the repo. It writes your own copy, `~/.config/foreman/<project>/agents.toml` (under `$XDG_CONFIG_HOME` when that is set). The first save starts from the repo's file, so its comments and extra roles come along.
- A save rewrites only the values you changed. Comments, spacing and the rest of the file stay.
- The loop reads your copy only when the orchestrator is started in a shell that names it. The view prints the line to use once the copy exists:

  ```sh
  export RUN_TICKETS_CONFIG="$HOME/.config/foreman/<project>/agents.toml"
  ```

  Set it after the first save, not before: the loader stops on a named file that is missing. The line names one project's file, so set it in the shell that starts that project's orchestrator and not in a shell profile, where every project's loop would read it. Agents already running keep what they started with.
- Once your copy exists, the view shows it and not the repo's file. Delete the copy to go back.
- Changing the harness clears the model, since each harness has its own model names. No model means the harness's default.
- The orchestrator stays on claude. A size is a token count of 100000 or more, or `off`.
- You can only save for a repo whose loop can read such a file, that is when `agents.py` sits beside `agent.sh`. Otherwise the view shows what it finds and changes nothing.
- With unsaved changes, `q` and the project switch wait until you save or drop them.

## What "needs you" means

The log said so (`OWNER MERGE`, `NEED HUMAN` or `STALL`) and GitHub says the PR or issue is still open. The log has no line for a PR you merged by hand, so each waiting ticket is checked with one read-only `gh api` call at start, every 90 seconds and on `r`. The app does not read the board.

## Limits

- A repo set up from a copy of the kit older than `agents.py` has nothing to set in the Config view until it takes that file, `agents.toml` and the newer `agent.sh`.
- The app does not read the loop's environment, so it does not say whether a running loop reads your copy. Setting `RUN_TICKETS_CONFIG` is by hand until the app starts the loop itself.
- Your copy is whole, not a set of overrides: a later change to the repo's `agents.toml` does not reach it. It is also per machine.
- Not yet run against a live loop: no agent has been started from a file this app saved.
- "In flight" is the tickets in the driver's `loop-handles.json`, read from each entry's `tid`. A driver that saves the ticket id under another name shows none in flight.
- Model names are free text: the app does not ask a harness which models it has.
- Permission flags and the per-run environment overrides are not shown.
- The log has times and no dates, so the app cannot say how long something has waited.
- A failed GitHub check leaves the ticket in the list with no mark that it was not checked.
- No mouse and no search.
- Run on macOS only.

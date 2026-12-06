# foreman

A terminal app that shows what the ticket loop is doing on every project on this machine, and what waits on you. It reads the files the driver already writes and needs no service. It writes two things and nothing else: your own copy of a repo's `agents.toml` when you save in the Config view, kept outside the repo, and a temporary `$TMPDIR/foreman/<token>.pid` when it starts a loop, which the tab fills with its pid and the app reads once and deletes.

It is a first cut. It can start and stop a project's loop from the Overview, open a waiting row in your browser, and name the file a loop it started reads. Sending a message to an agent, a chat and filtering are not built. [ROADMAP.md](ROADMAP.md) lists what has to work and what is done.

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

`h` and `l` change the view, `j` and `k` move, `p` or tab changes the project, `r` asks GitHub again. From the Overview, `S` starts the selected project's loop, `X` stops the loop this app started, and `o` opens the selected "Needs you" row's PR or issue in your browser.

The text form, on a made-up log:

```text
demo: 2 need you, 0 in flight, no driver (not checked against GitHub)
  TK-1 pr #21 waits for your merge: docs/specs/SPEC-001.md
  TK-2 pr #22 needs you: three review rounds
```

## Starting, stopping, and opening a row

`S` starts the project's loop in a Rex or tmux tab running the kit's `orchestrator.sh "/run-tickets"`, with the board names and your saved Config. It refuses with one line when a driver already runs for the repo, a loop is already starting or open in this run, the Config has unsaved changes, the repo or its `orchestrator.sh` is missing, there is no Rex and no tmux, the board is not set, or the repo's origin is not `FOREMAN_BOARD_REPO`.

`X` asks first, then closes only the tab this app opened. It never signals the driver or its agents: a driver still alive after the close is reported, and its agents keep running. After an app restart it has no record of the tab and stops nothing.

`o` opens the selected "Needs you" row's PR, else its issue, on GitHub.

## Changing who runs a role

In the Config view, `j` and `k` pick a row. Space moves a role to the next harness (claude, codex, opencode) or flips a limit; `e` types a model name or a size; `s` saves and `u` drops the changes.

- A save never writes the repo. It writes your own copy, `~/.config/foreman/<project>/agents.toml` (under `$XDG_CONFIG_HOME` when that is set). The first save starts from the repo's file, so its comments and extra roles come along.
- A save rewrites only the values you changed. Comments, spacing and the rest of the file stay.
- The loop reads your copy only when the orchestrator is started in a shell that names it. When you start the loop from the Overview (`S`), the app names your copy for that tab, so there is no line to type. When you start the orchestrator yourself from a terminal, export the line the view prints once the copy exists:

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
- The Config view names the file only for a loop this app started. For any other driver it says `which file this driver reads is not known`.
- One driver per repo: `S` refuses while a driver runs for the repo, so stop that loop before starting one from the app.
- Your copy is whole, not a set of overrides: a later change to the repo's `agents.toml` does not reach it. It is also per machine.
- Run beside a live loop started from a terminal (that driver, its in-flight tickets, the `not known` Config line) and, on a separate test repo bound with `FOREMAN_BOARD_REPO=phucledien/foreman-live-test`, a loop this app started with `S`: the agents ran the saved copy's model, `o` opened the waiting PR, and `X` stopped the loop. Not yet beside a live loop on this repo.
- "In flight" is the tickets in the driver's `loop-handles.json`, read from each entry's `tid`. A driver that saves the ticket id under another name shows none in flight.
- Model names are free text: the app does not ask a harness which models it has.
- Permission flags and the per-run environment overrides are not shown.
- The log has times and no dates, so the app cannot say how long something has waited.
- A failed GitHub check leaves the ticket in the list with no mark that it was not checked.
- No mouse and no search.
- Run on macOS only.

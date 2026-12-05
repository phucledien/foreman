<h1 align="center">Foreman</h1>

<p align="center">
  <b>Coding agents build your project from a ticket board. You approve specs and make the calls.</b><br>
  A workflow kit for the ticket loop, and a terminal app to watch it.
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#the-terminal-app">The terminal app</a> ·
  <a href="#how-the-loop-works">How the loop works</a> ·
  <a href="#who-runs-each-role">Who runs each role</a> ·
  <a href="#status-and-limits">Limits</a>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-c4a7e7"></a>
  <img alt="Platform: macOS" src="https://img.shields.io/badge/platform-macOS-9ccfd8">
  <img alt="Terminal app: Rust" src="https://img.shields.io/badge/terminal%20app-Rust-f6c177">
</p>

<p align="center">
  <img src="docs/images/foreman-overview.svg" alt="The foreman terminal app: two tickets that need the owner, two in flight, the driver running and the tail of the log" width="900">
</p>

<p align="center"><sub>The terminal app on made-up data: two projects, and what waits on you first.</sub></p>

## What you get

| | |
|---|---|
| **The ticket loop** | Agents implement each ticket in its own worktree, a fresh agent reviews every PR, and a script merges what they settle. What they cannot settle comes back to you with the open point named. |
| **The terminal app** | One screen for every project's loop on your machine: what needs you, what is in flight, the log, and who runs each role. |
| **The guard rails** | A merge gate, proof files with a negative control, git hooks and a secret scan, so fast agents do not mean unchecked merges. |

![The agent ticket loop: board, implementer, pull request, fresh reviewer, merge gate, main, with unresolved work going to the owner](docs/images/overview.svg)

## Quick start

**1. Set the loop up in your repo.** Open your coding agent in the repo that should run the loop (an empty folder works too) and paste this:

```text
Set up the agent ticket loop in this repo.

1. Get the kit: gh repo clone phucledien/foreman "${TMPDIR:-/tmp}/ticket-loop-kit"
2. Read docs/SETUP.md in that clone and follow it step by step, here.
3. Start with its step 0: ask me those questions all at once, and wait for my answers.
4. Ask me before anything that creates or changes something on GitHub (a repo, a board,
   labels, issues), and show the exact command first.
5. Run every script test and tell me each exit code.
6. Do not start the loop. Stop when the guide's "Done when" holds and give me one list
   of what is mine to do.
```

The guide is [docs/SETUP.md](docs/SETUP.md). It copies the kit, creates the board, renames the placeholders (ticket prefix, board owner and number, state folders), fits `scripts/test.sh` to your build, and ends with the prompt that starts the orchestrator.

**2. Turn the git hooks on,** once per clone:

```sh
git config core.hooksPath .githooks
```

**3. Start the orchestrator** from the repo's main checkout, and give it the start prompt at the end of the setup guide:

```sh
bash .agents/skills/run-tickets/orchestrator.sh
```

**4. Watch it** from a clone of this repo:

```sh
cd apps/foreman && cargo run --release
```

## The terminal app

Foreman reads the files the loop's driver already writes, so it needs no service. To drop a waiting PR you already merged, it asks GitHub through your own `gh` sign-in. It lists every project that has run a loop on this machine and leads with what is yours to do.

```sh
cd apps/foreman
cargo run --release              # the app; ? shows the keys, q quits
cargo run --release -- --status  # the same overview as text, for a script or an agent
```

| Key | View | What it shows |
|---|---|---|
| `1` | **Overview** | "Needs you" first (a PR only you may merge, an escalation, a stall), then the tickets in flight, the driver, and the tail of the log |
| `2` | **Tickets** | Every ticket in the log with its PR and state, and the selected ticket's own log lines |
| `3` | **Log** | The whole log, with the three alert lines in red |
| `4` | **Config** | Which harness and model run each role. You can change them here |

| Key | Does |
|---|---|
| `h` `l` or `1` to `4` | change the view |
| `j` `k`, `g` `G` | move, or scroll the log |
| `tab` or `p` | next project |
| `r` | read the files again and ask GitHub |
| `space`, `e`, `s`, `u` | in Config: change a row, type a value, save, drop the changes |
| `?`, `q` | the keys, quit |

<details>
<summary><b>Tickets view</b></summary>
<br>
<img src="docs/images/foreman-tickets.svg" alt="The Tickets view: five tickets with their PR and state, and the log lines of the selected one" width="900">
</details>

<details>
<summary><b>Config view</b>, after moving the reviewer to another harness and saving</summary>
<br>
<img src="docs/images/foreman-config.svg" alt="The Config view: the reviewer on codex, and the line that tells the loop to read the saved file" width="900">
</details>

The text form, for a script or another agent:

```text
notes-app: 2 need you, 2 in flight, driver pid 4242 (not checked against GitHub)
  TK-21 pr #52 waits for your merge: docs/specs/SPEC-004.md
  TK-19 pr #48 needs you: three review rounds
shop-api: 0 need you, 1 in flight, no driver (not checked against GitHub)
```

All three pictures and the text are made-up data. [apps/foreman/README.md](apps/foreman/README.md) has the details: what "needs you" means, where a saved config goes, and the app's limits.

## How the loop works

1. **You approve a spec.** Its tickets move to Ready on a GitHub Project board.
2. **The driver takes a Ready ticket.** It makes a git worktree and a branch, and starts one implementer agent there.
3. **The implementer builds it.** Code, tests, a proof file with a negative control, then a PR.
4. **A fresh reviewer judges the PR.** It is a second agent that never saw the implementer's reasoning. It reruns the proof and posts findings.
5. **The two settle it in PR comments,** in at most three rounds.
6. **The merge gate runs the checks and squash merges.** Then the driver closes both agents and takes the next ticket.
7. **Anything else goes to you:** three rounds with a finding still open, a blocked agent, or a PR that touches specs, the merge scripts or CI.

Up to three tickets run at once by default. All loop state lives in PR comments and on the board, so a new session can pick the loop up where it stood.

```mermaid
flowchart LR
    owner(["You"]) -->|"approve specs,<br/>decide"| orch["Orchestrator<br/>Claude Code session"]
    orch -->|"holds and watches"| driver["Driver<br/>loop.py"]
    driver -->|"starts, messages, closes"| impl["Implementer"]
    driver -->|"starts, messages, closes"| rev["Fresh reviewer"]
    impl -->|"PR and markers"| gh[("GitHub")]
    rev -->|"review markers"| gh
    driver -->|"reads state,<br/>merges"| gh
    driver -.->|"needs you"| orch
    orch -.->|"only what is yours"| owner
```

[docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md) has the full picture: the life of a ticket as a state diagram, one ticket as a sequence, the merge gate, the board, and every limit.

## Who runs each role

[`agents.toml`](.agents/skills/run-tickets/agents.toml) names the harness and the model of each role. As shipped, every role is Claude Code on Opus 5.5. This example moves the reviewer to codex:

```toml
[roles.orchestrator]
harness = "claude"
model = "claude-opus-5-5"

[roles.implementer]
harness = "claude"
model = "claude-opus-5-5"

[roles.reviewer]
harness = "codex"          # or "claude", or "opencode"
model = "gpt-6.2-sol"

[harness.claude]
advisor = false            # each advisor call sends the whole session again
compact_at = 200000        # summarize a Claude agent's context past this many tokens
```

Edit the file, or change a role in Foreman's Config view. Foreman never writes your repo: it saves your own copy under `~/.config/foreman/` and prints the one line that tells the loop to read it.

| Role | Claude Code | codex | opencode |
|---|---|---|---|
| Orchestrator | yes | no | no |
| Implementer | yes, in a tab, a pane or headless | yes, headless | yes, headless |
| Reviewer | yes, in a tab, a pane or headless | yes, headless | yes, headless |

The skills live in `.agents/skills/` as plain markdown and scripts, and `.claude/skills` is a link to that folder so Claude Code reads the same files. What is still tied to Claude Code: the orchestrator (it needs the skill, a background task for the driver and a watch on its log) and the guard hook in `.claude/settings.json`. The git hooks in `.githooks/` bind every tool and person.

## What you do, what agents do

| You | Agents |
|---|---|
| Approve each spec by merging its PR | Draft the specs and review the drafts |
| Answer a blocked agent's question | Build each ticket in its own worktree |
| Merge PRs that touch specs, `scripts/`, `.github/`, `.githooks/`, `AGENTS.md` or the hook settings | Review each PR with an agent that did not write it |
| Decide what three rounds could not settle | Merge everything else through the merge gate |
| Do the checks that need hands or a device | Open a "Check" ticket for each of those and keep going |

## What is in the box

| Path | What it is |
|---|---|
| [`.agents/skills/run-tickets/`](.agents/skills/run-tickets/SKILL.md) | The orchestrator playbook, the driver (`loop.py`), the agent starter (`agent.sh`), who runs each role (`agents.toml`), the state reader (`state.sh`), the four agent prompts and a recovery guide. |
| [`.claude/`](.claude/settings.json) | Claude Code's own files: the two hooks, the lessons folder, and `skills`, a link to `.agents/skills` so Claude Code finds the same skills. |
| [`.agents/skills/ship-pr/`](.agents/skills/ship-pr/SKILL.md) | How one change goes from a ticket to a merged PR. |
| [`scripts/pr-merge.sh`](scripts/pr-merge.sh) | The merge gate: the only way to merge. |
| [`scripts/board.sh`](scripts/board.sh) | Reads and moves tickets on the GitHub Project board. |
| [`scripts/check.sh`](scripts/check.sh), [`pr-shape.sh`](scripts/pr-shape.sh), [`check-doc-links.sh`](scripts/check-doc-links.sh) | The checks before a push and before a merge. |
| [`scripts/negctl.sh`](scripts/negctl.sh) | Runs a negative control and prints the proof block. |
| [`scripts/agent-guard.sh`](scripts/agent-guard.sh) | A Claude Code hook that blocks a bare `gh pr merge`, a push to `main` and a commit on `main`. |
| [`.githooks/`](.githooks/pre-push) | Git hooks for every tool and person: no commit on `main`, no push to `main`, no push that adds a secret. Turned on once per clone. |
| [`scripts/secret-scan.sh`](scripts/secret-scan.sh) | Fails a branch that adds a line shaped like a key or a token. |
| [`apps/foreman/`](apps/foreman/README.md) | The terminal app: every project's loop, what waits on you, and who runs each role. Built with Rust. Not copied into a project: run it from the kit. |
| [`scripts/test.sh`](scripts/test.sh) | A stub. Your build and test commands go here. |
| `scripts/test-*.sh`, `run-tickets/test-*.sh` | One test per script, with fake `gh`, `git` and agents. No network. |
| [`AGENTS.md`](AGENTS.md), [`CONTRIBUTING.md`](CONTRIBUTING.md), [`docs/`](docs/README.md) | The rules agents work by, and templates for the plan, specs, proof files and tracking. |
| [`setup/rename.pl`](setup/rename.pl) | Gives a copy its own names. Used once, by the setup guide. |

## Requirements

- `git`, `bash`, `python3` and `perl`. Built and run on macOS only; Linux is untested.
- [GitHub CLI](https://cli.github.com) signed in with the `project` scope, and a GitHub Project board.
- [Claude Code](https://claude.com/claude-code) for the orchestrator. `codex` or `opencode` only when `agents.toml` gives one of them a role.
- A terminal tool for the agents: a tab per agent in Rex, a window per agent in tmux, or neither (headless background sessions with a log file each).
- [Rust](https://rustup.rs) 1.85 or later, for the terminal app only.

## Running it day to day

```sh
(cd apps/foreman && cargo run --release)           # every project and what waits on you, in one screen
bash scripts/board.sh list                          # the board, grouped by status
tail -f "${TMPDIR:-/tmp}/ticket-loop/loop.log"      # what the driver did, one line per step
bash scripts/pr-merge.sh --dry-run --all            # a verdict for every open PR, merges nothing
bash scripts/pr-merge.sh --wait <number>            # merge one yourself
```

Three log lines mean something is yours: `OWNER MERGE`, `NEED HUMAN` and `STALL`. The orchestrator watches for them and tells you, and Foreman lists them under "Needs you".

## Status and limits

I built this loop for my own projects and run it on them. It is a working kit, not a product. What to expect:

- **You become the queue.** Once agents move fast, most waiting work is yours: hands-on checks and decisions. The loop keeps dependent tickets moving by closing a merged ticket and filing its human check separately.
- **One GitHub login.** Agents post as you, so a review is a PR comment, not a GitHub approval, and many agents share one rate limit. The scripts use REST and retry, and a busy hour can still stall a merge for minutes.
- **Merges are one at a time.** With no CI, the gate runs the full checks locally for each PR, and each merge can put other open PRs behind `main`.
- **Design by ticket is weak.** Agents build to the written ask. Visual work needs a design file to cite and your eye before the merge.
- **Not yet proven:** running the driver as a background task of the orchestrator, with the log watch, is the newest instruction in the playbook and has not been through a long run.
- **The tests cover the scripts**, with fakes. Starting and messaging a real agent in a real terminal is proven by use only.
- **A codex or opencode agent is tested with fakes only.** No real session of either has been started or resumed by the loop, and the two token limits for Claude agents have not been checked on a real agent.
- **Foreman watches and configures; it does not steer.** Starting the loop and sending a message to an agent from the app are not built.
- The merge gate, the dash rule and the source paths (`apps/`, `packages/`) carry my own conventions. [docs/SETUP.md](docs/SETUP.md), step 5, says where to change them.

## License

[MIT](LICENSE).

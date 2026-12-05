# Ticket loop

A workflow kit that lets coding agents build a project from a ticket board while you stay out of the way. You approve specs and make decisions. Agents implement each ticket, a fresh agent reviews every PR, and a script merges what they settle. What they cannot settle comes back to you with the open point named.

![The agent ticket loop: board, implementer, pull request, fresh reviewer, merge gate, main, with unresolved work going to the owner](docs/images/overview.svg)

## How it works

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

## Set it up with your agent

Open your coding agent in the repo that should run the loop (an empty folder works too) and paste this:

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
| [`.claude/skills/run-tickets/`](.claude/skills/run-tickets/SKILL.md) | The orchestrator playbook, the driver (`loop.py`), the agent starter (`agent.sh`), who runs each role (`agents.toml`), the state reader (`state.sh`), the four agent prompts and a recovery guide. |
| [`.claude/skills/ship-pr/`](.claude/skills/ship-pr/SKILL.md) | How one change goes from a ticket to a merged PR. |
| [`scripts/pr-merge.sh`](scripts/pr-merge.sh) | The merge gate: the only way to merge. |
| [`scripts/board.sh`](scripts/board.sh) | Reads and moves tickets on the GitHub Project board. |
| [`scripts/check.sh`](scripts/check.sh), [`pr-shape.sh`](scripts/pr-shape.sh), [`check-doc-links.sh`](scripts/check-doc-links.sh) | The checks before a push and before a merge. |
| [`scripts/negctl.sh`](scripts/negctl.sh) | Runs a negative control and prints the proof block. |
| [`scripts/agent-guard.sh`](scripts/agent-guard.sh) | A Claude Code hook that blocks a bare `gh pr merge`, a push to `main` and a commit on `main`. |
| [`.githooks/`](.githooks/pre-push) | Git hooks for every tool and person: no commit on `main`, no push to `main`, no push that adds a secret. Turned on once per clone. |
| [`scripts/secret-scan.sh`](scripts/secret-scan.sh) | Fails a branch that adds a line shaped like a key or a token. |
| [`apps/foreman/`](apps/foreman/README.md) | A terminal app that shows every project's loop and what waits on you. Read-only, built with Rust. Not copied into a project: run it from the kit. |
| [`scripts/test.sh`](scripts/test.sh) | A stub. Your build and test commands go here. |
| `scripts/test-*.sh`, `run-tickets/test-*.sh` | One test per script, with fake `gh`, `git` and agents. No network. |
| [`AGENTS.md`](AGENTS.md), [`CONTRIBUTING.md`](CONTRIBUTING.md), [`docs/`](docs/README.md) | The rules agents work by, and templates for the plan, specs, proof files and tracking. |
| [`setup/rename.pl`](setup/rename.pl) | Gives a copy its own names. Used once, by the setup guide. |

## Requirements

- `git`, `bash`, `python3` and `perl`. Built and run on macOS only; Linux is untested.
- [GitHub CLI](https://cli.github.com) signed in with the `project` scope, and a GitHub Project board.
- [Claude Code](https://claude.com/claude-code): the loop starts its agents with the `claude` command.
- A terminal tool for the agents: a tab per agent in Rex, a window per agent in tmux, or neither (headless background sessions with a log file each).

## Running it day to day

```sh
bash scripts/board.sh list                          # the board, grouped by status
tail -f "${TMPDIR:-/tmp}/ticket-loop/loop.log"      # what the driver did, one line per step
bash scripts/pr-merge.sh --dry-run --all            # a verdict for every open PR, merges nothing
bash scripts/pr-merge.sh --wait <number>            # merge one yourself
(cd apps/foreman && cargo run --release)           # every project and what waits on you, in one screen
```

Three log lines mean something is yours: `OWNER MERGE`, `NEED HUMAN` and `STALL`. The orchestrator watches for them and tells you.

## Status and limits

I built this loop for my own projects and run it on them. It is a working kit, not a product. What to expect:

- **You become the queue.** Once agents move fast, most waiting work is yours: hands-on checks and decisions. The loop keeps dependent tickets moving by closing a merged ticket and filing its human check separately.
- **One GitHub login.** Agents post as you, so a review is a PR comment, not a GitHub approval, and many agents share one rate limit. The scripts use REST and retry, and a busy hour can still stall a merge for minutes.
- **Merges are one at a time.** With no CI, the gate runs the full checks locally for each PR, and each merge can put other open PRs behind `main`.
- **Design by ticket is weak.** Agents build to the written ask. Visual work needs a design file to cite and your eye before the merge.
- **Not yet proven:** running the driver as a background task of the orchestrator, with the log watch, is the newest instruction in the playbook and has not been through a long run.
- **The tests cover the scripts**, with fakes. Starting and messaging a real agent in a real terminal is proven by use only.
- The merge gate, the dash rule and the source paths (`apps/`, `packages/`) carry my own conventions. [docs/SETUP.md](docs/SETUP.md), step 5, says where to change them.

## License

[MIT](LICENSE).

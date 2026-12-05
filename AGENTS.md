# AGENTS.md

This file is the repo's only instruction file for AI coding agents (`CLAUDE.md` only points here). It is plain Markdown and worth a read for a person too.

_Describe the project here in one paragraph: what it is, its stack, where the source lives and the default branch. The setup guide fills this in._

The repo runs on the agent ticket loop: the owner approves specs and makes decisions, agents build tickets from a board, a fresh agent reviews each PR, and a script merges what is settled. `docs/HOW-IT-WORKS.md` has the diagrams.

Everything you need is in this file and the files it names. Run each command from the repo root.

## Commands

| Task | Run | Notes |
|---|---|---|
| Build and test | `scripts/test.sh` | The project's own build and tests. Summary lines only, exits with the failing step's code. |
| Doc link check | `bash scripts/check-doc-links.sh` | Every relative link in a tracked doc must resolve. Exit 0 clean, 1 broken. |
| Board | `bash scripts/board.sh [list\|check\|promote [--dry-run]\|set <issue> <status>]` | Reads and moves tickets on the project board. Move your ticket with `set` when you start it, open its PR and finish it (`docs/TRACKING.md`). |
| Lessons | `bash scripts/agent-lessons.sh` | Prints `.claude/memory/MEMORY.md`. Claude Code runs it at session start. |
| Before a push | `bash scripts/check.sh` | Doc links, the secret scan, PR shape, the tests of the scripts you changed, and what else to run. `--all` runs every script test and `scripts/test.sh`. Commit first: it reads commits. |
| PR shape | `bash scripts/pr-shape.sh` | Title, proof file, dashes, shellcheck, evidence links. `check.sh` runs it with the right inputs. |
| Secret scan | `bash scripts/secret-scan.sh` | Fails when a line the branch adds is shaped like a key or a token. `--all` reads every tracked file. `check.sh` and the pre-push hook run it. |
| Negative control | `bash scripts/negctl.sh "<test command>" "<command that breaks one thing>"` | Green, break, red, restore, green. Prints the proof block for `docs/verification/<slug>.md`. |
| Merge | `bash scripts/pr-merge.sh --wait <number>` | The only way to merge: squash, pinned to the head it checked. `--dry-run` only reports. |
| Guard | `scripts/agent-guard.sh` | Claude Code runs it before every Bash call. It blocks a bare `gh pr merge`, a push to `main` and a commit on `main`. |
| Git hooks | `git config core.hooksPath .githooks` | Once per clone. `.githooks/pre-commit` refuses a commit on `main`; `.githooks/pre-push` refuses a push to `main` and a push that adds a secret. They bind every tool and person, not only Claude Code. |
| Ticket loop | `.agents/skills/run-tickets/SKILL.md` | The orchestrator playbook: Ready tickets, one worktree and implementer each, a fresh reviewer, three rounds, then merge or the owner. `python3 .agents/skills/run-tickets/loop.py` drives it. |
| Script tests | `bash scripts/test-<name>.sh`, `bash .agents/skills/run-tickets/test-<name>.sh` | One per script. Each exits 0 when green. |

CI is deferred until a ticket adds `.github/workflows/ci.yml`: nothing reports the `pr-shape` and `ci / test` checks yet, so `pr-merge.sh` runs the checks itself. For a PR that changes code it checks out the PR head in a throwaway worktree, runs `bash scripts/check.sh --all` there, and merges only when that exits 0. It turns itself off the day `ci.yml` is on `main`. Two merges stay with the owner: a PR that changes `scripts/`, `.github/` or `.githooks/` (the script refuses it without `--allow-ci-change=<sha>` from the owner's review) and a spec PR under `docs/specs/` (merging it is the approval; never merge a spec PR). A docs-only PR owes no checks and merges through `pr-merge.sh` as usual.

## Dev loop

1. Pick a ticket in **Ready** on the board (`bash scripts/board.sh list`). Move it: `bash scripts/board.sh set <issue> "In progress"`.
2. Read its spec in `docs/specs/` and the design files it cites in `docs/design/`.
3. Work in a worktree on branch `<type>/<short-slug>` from `main` (`.agents/skills/ship-pr/SKILL.md`). Never commit on `main`.
4. Build the change with its tests. Report only an exit code you saw.
5. Write the proof file `docs/verification/<slug>.md`: a green run and a negative control.
6. Open the PR from the template, with `Closes #<issue>` in the body.
7. A fresh agent that did not write the change reviews the PR and the two settle it in PR comments. After 3 review rounds with a finding still open, the PR and its issue get the `need-human` label, the ticket moves to **Need human** and work stops for the owner (`docs/TRACKING.md`).

## Rules

- Conventional commits (`feat`, `fix`, `refactor`, `docs`, `test`, `chore`, `ci`), one logical change each, subject 72 characters or fewer, no spec numbers or ticket ids in the subject. Branches are `<type>/<short-slug>`, two to five kebab-case words.
- A feature, or a change to behavior an earlier spec pinned, gets a spec in `docs/specs/` first, approved by the owner before any build ticket starts.
- A change in behavior comes with a test and a proof file with `Command:`, `Exit:`, `Output:` and `Verdict:` blocks for a green run plus a negative control that ends `Verdict: RED`. A change with no behavior effect puts `no-proof: <reason, 10+ characters>` on a line of the PR body. A docs-only change needs no proof.
- UI work matches its design file in `docs/design/` and shows every state it shows (empty, loading, ready, error). Attach shots to the PR. The owner judges UI by eye, so a screen without shots is not done.
- Squash merges only, through `bash scripts/pr-merge.sh --wait <number>`. Never push to `main`, never a bare `gh pr merge`.
- No em or en dash in a doc, script or workflow (source under `apps/` and `packages/` is not checked).
- No comments in code you write or change. Follow the spec; a departure from it goes in `docs/implementation-notes/`. Two exceptions: the usage header at the top of a script and tool directives such as `# shellcheck disable=`.
- Never commit keys, tokens, certificates, provisioning profiles or `.env` files. `scripts/secret-scan.sh` fails a branch that adds one by shape; a false match takes `secret-ok: <reason, 10+ characters>` on its line.
- A person may be using this machine. Do not post synthetic input, record the screen or bring windows to the front unless the ticket needs it, and say so in the PR.
- Stop and ask the owner before you change architecture, move which file is the source of truth, weaken or delete a test, or touch signing, licensing or secrets.

## Read next

- `CONTRIBUTING.md`: how work flows, branches, proof files.
- `docs/HOW-IT-WORKS.md`: the loop in diagrams.
- `docs/TRACKING.md`: the board, statuses, labels, and how a spec maps to tickets.
- `docs/SYSTEM-DESIGN.md`: the decisions already made, and the ones still open.
- `docs/plan.md`: milestones, specs and tickets.
- `docs/README.md`: the map of everything under `docs/`.

## Lessons

`.claude/memory/MEMORY.md` lists what past work already paid for, one line each. When your PR paid for a lesson, add `.claude/memory/<slug>.md` (`name` and `description` in the frontmatter, then the fact, why and how to apply, under 1,200 characters, no personal names or dates) and one line in `MEMORY.md`.

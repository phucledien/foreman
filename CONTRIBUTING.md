# Contributing

This is the path from a fresh clone to a merged change. If something here is wrong, fix it in the same pull request.

## 1. Prerequisites

| Need | Detail |
|---|---|
| `git`, `bash`, `python3` | The loop's scripts need nothing else. They run on the bash 3.2 that macOS ships. |
| `gh` | For issues, the board and pull requests, with the `project` scope (`gh auth refresh -s project`). |
| Claude Code | The loop starts its agents with the `claude` command. |
| `shellcheck` | Optional. `scripts/pr-shape.sh` runs it on a changed shell script when it is installed. |
| The project's own toolchain | Whatever `scripts/test.sh` calls. |

## 2. Build and test

```bash
scripts/test.sh
```

## 3. How work flows

```
spec -> approval -> ticket -> branch -> change + tests -> proof file -> pull request -> squash merge
```

1. **Spec.** A new feature, or a change to behavior an earlier spec pinned, gets a spec: `docs/specs/SPEC-NNN-<slug>.md`, numbered after the highest one there. Copy [`docs/specs/SPEC-000-template.md`](docs/specs/SPEC-000-template.md). It opens at `Status: draft`. Fixes and chores usually get no spec.
2. **Approval.** The owner reviews the spec PR. Merging it sets `Status: approved` and its tickets move to Ready on the board.
3. **Ticket.** One GitHub issue per unit of work, from the Task template: Spec, Goal, Done when, Depends on, Scope. "Done when" is a check someone can run.
4. **Branch and commits.** Section 4.
5. **Change and tests.** One logical change per commit. A new behavior comes with a test. Name the test in `docs/STATES.md` if it proves a screen state.
6. **Implementation notes.** If you departed from the spec or settled a question it left open, record only that delta in `docs/implementation-notes/SPEC-NNN-<slug>.md`. Do not copy the spec.
7. **Proof file.** For a change in behavior, write `docs/verification/<slug>.md`: a machine line, a table of checks, a **green run** (the command, its exit code, its output) and a **negative control**: break the thing on purpose, show the test go red, restore it, show it green. A proof that never failed proves nothing. A docs-only change needs no proof; a change with no behavior effect puts `no-proof: <reason, 10+ characters>` on a line of the PR body.
8. **Pull request.** From `.github/pull_request_template.md`, with `Closes #<issue>`. UI changes show the new states next to the design they follow.
9. **Merge.** Squash merge, one commit per pull request, with `bash scripts/pr-merge.sh --wait <number>`, the only way to merge. Until CI is added, the script runs the checks itself: `bash scripts/check.sh --all` on the PR head in a throwaway worktree, and it merges only when that passes. The owner still merges a spec PR (a rule for agents; the script does not enforce it), and reviews a PR that changes `scripts/`, `.github/` or `.githooks/` before it merges. A docs-only PR owes no checks and merges through the script.
10. **Ship the spec.** When a spec's last ticket closes, a docs PR sets `Status: shipped`.

Lanes size the ceremony:

| Lane | When | Needs |
|---|---|---|
| tiny | A fix or chore with no behavior change | An issue, a PR, `no-proof:` |
| normal | A feature inside an approved spec | A ticket, tests, a proof file |
| full | A new spec, or anything touching secrets, signing or licensing | A spec PR approved first, then normal tickets, plus a review pass before merge |

## 4. Branches and commits

Conventional commits, one logical change each: `feat`, `fix`, `refactor`, `docs`, `test`, `chore`, `ci`. A scope in parentheses is common: `feat(search): ...`. Keep the subject to 72 characters. Do not put spec numbers or ticket ids in the subject; the PR body links them.

Branches are `<type>/<short-slug>`, two to five words in kebab case, for example `feat/wire-protocol` or `docs/tracking`. No owner prefix, no dates.

## 5. Tracking

Ticket status lives on the project board, nowhere else. [`docs/TRACKING.md`](docs/TRACKING.md) has the statuses, labels and the rule that ties a spec's `Status:` line to its tickets.

## 6. CI

No workflow is added yet. Until one is, run `bash scripts/check.sh` before every push (and turn the git hooks on once per clone with `git config core.hooksPath .githooks`): it runs the same `scripts/pr-shape.sh` a `pr-shape` job would run, and `scripts/pr-merge.sh` runs the full checks before a merge.

## 7. Map of the docs

[`docs/README.md`](docs/README.md) says what each folder under `docs/` holds.

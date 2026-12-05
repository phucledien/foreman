---
name: ship-pr
description: Take a change in this repo from a ticket to a merged PR. Use when asked to build, fix or ship something, or when a change is ready to push.
---

# Ship a PR

Run every command from the repo root of your worktree. The rules behind each step are in `AGENTS.md`; the flow is in `CONTRIBUTING.md`, section 3.

## 1. Take the ticket

Move the issue to In progress on the board (`docs/TRACKING.md`).

## 2. Branch in a worktree

```sh
git fetch origin main
git worktree add .claude/worktrees/<slug> -b <type>/<slug> origin/main
cd .claude/worktrees/<slug>
```

`<type>` is feat, fix, refactor, docs, test, chore or ci. Never commit on `main`.

## 3. Build

Make the change and its test. One logical change per commit, message written to a file, `git commit -F <file>`. Subject `type(scope): subject`, 72 characters or less, no spec numbers or ticket ids. Stage explicit paths.

## 4. Proof

A change in behavior owes `docs/verification/<slug>.md` with a green run and a negative control. A change with no behavior effect puts `no-proof: <reason>` in the PR body.

## 5. Check and open the PR

Once per clone, turn the git hooks on: `git config core.hooksPath .githooks`. They refuse a commit on `main`, a push to `main` and a push that adds a secret, for every tool and person.

```sh
bash scripts/check.sh
git push -u origin <type>/<slug>
gh pr create --title "<type(scope): subject>" --body-file <file>
```

The body follows `.github/pull_request_template.md` and says `Closes #<issue>`. Move the issue to In review.

## 6. Merge

```sh
bash scripts/pr-merge.sh --wait <n>
```

Never a bare `gh pr merge`. Until CI is added, the script runs `bash scripts/check.sh --all` on the PR head itself and merges when it passes, so expect a few minutes. Do not merge a spec PR (`docs/specs/`): the owner's merge is the approval. A PR that changes `scripts/`, `.github/` or `.githooks/` waits for the owner's `--allow-ci-change=<sha>`.

## Done when

`gh pr view <n> --json state --jq .state` prints `MERGED`, the issue shows Done on the board, and your worktree is gone.

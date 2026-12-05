# Set up the ticket loop in a repo

Written for an agent to follow in the repo that will run the loop (the target). A person can follow it too. The kit is the clone of this repo you are reading from; `KIT` below is its path.

Creating a repo, a board, labels or issues changes things on GitHub. Ask the owner before each of those, showing the exact command, unless they already told you to go ahead.

## 0. Ask the owner, all at once

| Question | Used for |
|---|---|
| What is the project, in one paragraph, and what is its stack? | `AGENTS.md`, `README.md` |
| Ticket prefix: 2 to 5 capital letters (for example `AB`). | Ticket ids `AB-01` and the comment markers |
| Which GitHub account owns the repo and its board, and is it a user or an organization? | `OWNER`, `KIND` |
| Is the repo new (create it private?) or does it exist? | Step 7 |
| Which command builds and tests the project? | `scripts/test.sh` |
| Which permission flags do the worker agents run with, and how many tickets at once? | `RUN_TICKETS_FLAGS`, `RUN_TICKETS_MAX_ACTIVE` (default 3) |

Take decisions and descriptions from the owner's words. Do not invent them.

## 1. Check the tools

`git`, `bash`, `python3`, `perl`, `gh` signed in with the `project` scope (`gh auth status`; `gh auth refresh -s project` adds it) and `claude` on the PATH. `shellcheck` is optional.

## 2. Copy

In the target, on a branch (never on `main` when the repo already has commits). Copy each path to the same path:

- `.agents/skills/run-tickets/` and `.agents/skills/ship-pr/`
- the link `.claude/skills`, which is how Claude Code finds those two (`mkdir -p .claude && ln -s ../.agents/skills .claude/skills`; when the target already has a `.claude/skills` folder, link each skill inside it instead)
- `.claude/settings.json` (the lessons hook and the guard hook; merge it by hand when the target already has one)
- `.claude/memory/`
- `scripts/` (in a target that already has a `scripts/test.sh`, keep the target's)
- `.githooks/` (when the target already has git hooks, merge by hand)
- `.github/ISSUE_TEMPLATE/` and `.github/pull_request_template.md`
- `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md` (merge by hand when the target has its own)
- `docs/` except `docs/SETUP.md` and `docs/images/`
- `setup/rename.pl`, for the next step only
- the lines of `.gitignore` under "Local agent state" and "Secrets"

Do not copy the kit's `README.md`: the target gets its own.

## 3. Create the board

The rename in step 4 needs the board's number, so the board comes first. With the owner's yes:

```sh
gh project create --owner <owner> --title <Name> --format json     # note the number
```

## 4. Rename

The kit ships with placeholder names: prefix `TK`, owner `your-login`, board number `1`, state folders named `ticket-loop`. Give the copy its own, in one run:

```sh
rg -l -0 'your-login|your_login|ticket-loop|\bTK[-_]|tk-test-|BOARD_NUMBER|BOARD_OWNER_KIND' \
    scripts .agents .claude .github AGENTS.md CONTRIBUTING.md docs \
  | PREFIX=AB OWNER=my-login KIND=users NUMBER=3 SLUG=my-app xargs -0 perl -pi setup/rename.pl
```

- `KIND` is `users` for a personal account and `orgs` for an organization.
- `NUMBER` is the board number from step 3.
- `SLUG` is the repo name in lowercase. It names the driver's state folder under `TMPDIR`, so two repos on one machine never share state.
- Then search for leftovers: `rg -n 'your-login|\bTK[-_]|ticket-loop' . -g '!setup'` must print nothing.
- The script works once: after it the placeholders are gone. For a wrong value, copy the files again (step 2) and rerun it.
- Delete `setup/` when the tests of step 6 pass.

## 5. Fit it to the project

- **`scripts/test.sh`**: replace the body of `run_tests` with the project's build and test commands. It must exit 0 only when everything passes. `pr-merge.sh` runs it before every merge of a code change.
- **Source paths**: `scripts/check.sh` (`src_re`) and `scripts/pr-shape.sh` treat `apps/` and `packages/` as source. When the project keeps source elsewhere, change both and their tests (`test-check.sh`, `test-pr-shape.sh`) together.
- **`AGENTS.md`**: write the project paragraph, fix the Build and test row, and add the project's own rules. List only scripts that exist.
- **`docs/SYSTEM-DESIGN.md`**: the owner's decisions, and every open question as a research ticket, not a decision.
- **`docs/plan.md`**: milestones, specs and tickets. It stays a draft until the owner approves it.
- **`docs/design/`**: the design files, when the project has a UI.
- **Prompts** in `.agents/skills/run-tickets/prompts/`: add what an agent must stop and ask about in this project. An iOS project also sets `RUN_TICKETS_SIMS` (`loop.py --help`).
- **`README.md`**: the project's own.

## 6. Check

Run every one and report each exit code. Fix what fails before the first push.

```sh
for t in scripts/test-*.sh .agents/skills/run-tickets/test-*.sh; do bash "$t" >/dev/null 2>&1; echo "$? $t"; done
git add -A                        # check-doc-links reads tracked files
bash scripts/check-doc-links.sh
bash scripts/secret-scan.sh --all   # every tracked file, before anything is pushed
bash scripts/test.sh
git config core.hooksPath .githooks # after the first commit: the hooks refuse a commit on main from then on
```

The hooks path is per clone and shared by its worktrees, so every agent the loop starts gets the hooks too.

## 7. Repo and board settings

With the owner's yes for each:

```sh
gh repo create <owner>/<name> --private --source . --push          # a new repo only
gh project link <number> --owner <owner> --repo <name>
```

- **Status options**: Backlog, Ready, In progress, In review, Blocked, Need human, Done. Set them on the board's Status field with the GraphQL mutation `updateProjectV2Field`, or in the board's settings.
- **Fields**: `gh project field-create` for Spec (text), Lane (single select: tiny, normal, full) and Size (single select: S, M, L).
- **Labels**: `type:feat`, `type:fix`, `type:spike`, `type:spec`, `type:chore`, `type:docs`, the `area:` labels of `docs/TRACKING.md`, and `need-human`, over REST (`gh api repos/{owner}/{repo}/labels -f name=...`).
- **Read it back**: `bash scripts/board.sh list` must read the new board.
- **The owner's one manual step**: the board's built-in workflows (add new items from the repo, set Done when an item closes or its PR merges) have no API. Turn them on in the board's Workflows menu.

## 8. Seed

After the owner approves `docs/plan.md`:

- A ticket is an issue titled `<PREFIX>-NN <title>`, with the Task template's headings in the body. The driver only starts issues named this way.
- A spec issue is `SPEC-NNN <title>` with the label `type:spec`. The orchestrator has it drafted; the owner approves it by merging the spec PR.
- Add each issue to the board and set its Status and Spec, a second apart: GitHub refuses bursts.

## 9. Start

Open one Claude Code session in the main checkout, in the terminal tool the owner uses (`bash .agents/skills/run-tickets/orchestrator.sh` starts it on the model `agents.toml` names for the orchestrator), and give it this:

```text
Run the ticket loop for this repo: follow .agents/skills/run-tickets/SKILL.md.
Workers run with RUN_TICKETS_FLAGS=<the owner's flags> and RUN_TICKETS_MAX_ACTIVE=3.
Ready tickets: <ids>. Spec issues to draft: <ids>. PRs already waiting on me: <numbers or none>.
Tell me only when something is mine: a PR to merge, a ticket in Need human, a blocked agent.
```

The first run of an agent in the repo stops at Claude Code's "trust this folder" prompt, because the repo has hooks. That answer is the owner's.

## Done when

Every script test exits 0, `scripts/test.sh` exits 0 on the machine that will run the loop, `bash scripts/board.sh list` reads the board, the issues are on it, and the owner has one list of what is theirs: the plan to approve, the board workflows to turn on, the trust prompt, and the PRs only they merge.

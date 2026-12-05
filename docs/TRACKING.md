# Tracking

Ticket status lives in one place: the GitHub Project board of this repo. Specs, docs and the plan link to it and never copy a ticket's status.

## Items

- **Ticket**: one GitHub issue from the Task template, one unit of work for one agent run. Its title starts with its plan id, for example `TK-12 Sidebar and empty state`. Under `Touches` it can list the paths it changes; the loop does not run two tickets that list the same path at once.
- **Spec issue**: one GitHub issue from the Spec template per spec, `type:spec`. It closes when the spec merges with `Status: approved`.

## Board fields

| Field | Values |
|---|---|
| Status | Backlog, Ready, In progress, In review, Blocked, Need human, Done |
| Milestone | The milestones of `plan.md` (GitHub milestones) |
| Spec | SPEC-NNN, or none |
| Lane | tiny, normal, full |
| Size | S (under half a day), M (about a day), L (split it before starting) |

## Labels

- `type:` feat, fix, spike, spec, chore, docs
- `area:` one per part of the project, for example app, core, web, ci
- `need-human`: on a PR and its issue when agents could not settle it and the owner decides

## What moves a ticket

| Event | Status | Who moves it |
|---|---|---|
| Issue created | Backlog | Project auto-add |
| Its spec is approved and every dependency is Done | Ready | `bash scripts/board.sh promote` (run it after a merge) |
| Branch pushed or draft PR opened | In progress | The agent or person doing it |
| PR marked ready for review | In review | The agent or person doing it |
| PR merged with `Closes #N` | Done | Project workflow (item closed) |
| Waiting on the owner or another ticket | Blocked, with a comment naming the blocker | The agent or person doing it |
| 3 review rounds end with a finding still open, or the work needs hands or a device an agent does not have | Need human, with the `need-human` label and a comment naming what is open | The agent running the review loop |

From the command line:

```bash
bash scripts/board.sh                         # every item, grouped by status
bash scripts/board.sh set 12 "In progress"    # move issue #12
bash scripts/board.sh promote --dry-run       # what is ready to move to Ready
bash scripts/board.sh set 12 "Need human"     # hand issue #12 to the owner
bash scripts/board.sh check                   # spec Status lines against their tickets
```

The board is https://github.com/users/your-login/projects/1. `gh` needs the `project` scope (`gh auth refresh -s project`).

## How a spec's Status line maps to its tickets

| Spec `Status:` | Its tickets |
|---|---|
| draft | Spec issue In progress; build tickets in Backlog |
| approved | Spec issue Done; build tickets Ready once their dependencies are Done |
| executing | At least one build ticket In progress or later |
| shipped | Every ticket Done |

Specs open at `draft` and wait there for the owner.

`bash scripts/board.sh check` exits 1 when a spec's Status line and its tickets disagree, for example a spec marked shipped with an open ticket. Run it in the PR that changes a spec's Status.

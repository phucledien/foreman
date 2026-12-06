# How the ticket loop works

The owner writes or approves specs and makes decisions. Agents do the rest: one agent builds each ticket in its own worktree, a second agent that never saw the first one's reasoning reviews the PR, and a script merges what the two settled. Anything they cannot settle in three rounds goes to the owner.

## Who does what

```mermaid
flowchart LR
    owner(["Owner"])
    orch["Orchestrator<br/>one Claude Code session"]
    driver["Driver<br/>loop.py, a pass every 4 min"]
    impl["Implementer<br/>one per ticket, own worktree"]
    rev["Reviewer<br/>fresh agent per PR"]
    gh[("GitHub<br/>PR and issue comments")]
    board[("Project board")]
    main[("main")]

    owner -->|"approves specs, answers questions,<br/>merges protected PRs"| orch
    orch -->|"starts as a background task,<br/>watches loop.log"| driver
    driver -->|"agent.sh start, tell, close"| impl
    driver -->|"agent.sh start, tell, close"| rev
    impl -->|"opens the PR, posts markers"| gh
    rev -->|"posts review markers"| gh
    driver -->|"reads state over REST"| gh
    driver -->|"board.sh"| board
    driver -->|"pr-merge.sh"| main
    driver -.->|"OWNER MERGE, NEED HUMAN, STALL"| orch
    orch -.->|"reports only what is theirs"| owner
```

| Role | What it is | What it does |
|---|---|---|
| Owner | You | Approves specs by merging them, answers blocked agents, merges the PRs agents may not, does the hands-on checks. |
| Orchestrator | One Claude Code session in the main checkout, following [the run-tickets skill](../.agents/skills/run-tickets/SKILL.md) | Starts the driver and holds it, drafts specs through drafter agents, relays the owner's answers, recovers stalls, reports. Writes no ticket code. |
| Driver | [`loop.py`](../.agents/skills/run-tickets/loop.py), a plain script, not an agent | Each pass: reads every branch's state, starts reviewers, passes rounds on, merges, hands tickets to the owner, fills free slots from Ready. |
| Implementer | A Claude Code agent in the ticket's worktree | Builds the ticket, writes the proof file, opens the PR, answers review rounds. Never merges. |
| Reviewer | A second Claude Code agent, started only when the PR is ready | Judges the PR on its own, reruns the proof, posts findings. Never edits, never merges. |

Agents run in whatever terminal tool the orchestrator is in: a tab per agent in Rex, a window in tmux, or headless background sessions with a log file each. [`agent.sh`](../.agents/skills/run-tickets/agent.sh) picks. [`agents.toml`](../.agents/skills/run-tickets/agents.toml) names the harness (Claude Code, codex or opencode) and the model of each role. A codex or opencode agent always runs in the background; in Rex or tmux it also gets a labelled tab or pane that tails its log, so the owner can watch it without the tab taking typing.

## The life of a ticket

All loop state is in comments. Each agent ends a step by posting a comment whose first line is a marker, and [`state.sh`](../.agents/skills/run-tickets/state.sh) turns the markers of a PR into one word: what the branch owes next. Only markers posted by the login `gh` is signed in as count, and a marker out of order is ignored, so three rounds is the limit whatever gets posted.

```mermaid
stateDiagram-v2
    [*] --> wait_impl: driver takes a Ready ticket
    wait_impl --> review_1: TK-IMPL ready
    wait_impl --> blocked: TK-IMPL blocked

    review_1 --> resolved: TK-REVIEW verdict=APPROVE
    review_1 --> respond_1: TK-REVIEW verdict=CHANGES
    respond_1 --> review_2: TK-RESPONSE round=1
    review_2 --> resolved: APPROVE
    review_2 --> respond_2: CHANGES
    respond_2 --> review_3: TK-RESPONSE round=2
    review_3 --> resolved: APPROVE
    review_3 --> escalate: CHANGES

    resolved --> merged: pr-merge.sh passes
    resolved --> owner_merge: PR touches a protected path
    resolved --> escalate: three merge refusals
    blocked --> need_human: the owner must answer
    escalate --> need_human: label and board column

    merged --> [*]
    owner_merge --> [*]: waits for the owner
    need_human --> [*]: waits for the owner
```

| State | Who owes the next step | What the driver does |
|---|---|---|
| `wait-impl` | Implementer | Nothing. Waits for the PR and `TK-IMPL ready`. |
| `review 1` | Reviewer | Starts a fresh reviewer beside the implementer. |
| `respond <n>` | Implementer | Tells it round n asked for changes. |
| `review <n>`, n above 1 | Reviewer | Tells it the author responded. |
| `resolved <n>` | Driver | Merges it or leaves it for the owner (below), and posts `TK-LOOP resolved` to close the loop. |
| `blocked` | Owner | Labels `need-human`, moves the ticket to Need human, logs `NEED HUMAN`. After the owner answers, the orchestrator posts `TK-LOOP unblocked` and walks that ticket through the rest itself. |
| `escalate` | Owner | Posts `TK-LOOP escalated`, same hand-over. |

## One ticket, start to finish

```mermaid
sequenceDiagram
    autonumber
    participant D as Driver
    participant I as Implementer
    participant R as Reviewer
    participant G as GitHub
    participant B as Board

    D->>B: list Ready, set In progress
    D->>I: start in a new worktree
    I->>G: open PR, post "TK-IMPL ready"
    I->>B: set In review
    D->>G: read state: review 1
    D->>R: start beside the implementer
    R->>G: post "TK-REVIEW round=1 verdict=CHANGES"
    D->>I: tell: round 1 asked for changes
    I->>G: push fixes, post "TK-RESPONSE round=1"
    D->>R: tell: the author responded
    R->>G: post "TK-REVIEW round=2 verdict=APPROVE"
    D->>G: pr-merge.sh runs the checks, then squash merges
    D->>G: post "TK-LOOP resolved round=2"
    D->>I: close
    D->>R: close
    D->>B: next Ready ticket fills the slot
```

## The merge gate

An approved PR does not merge until [`scripts/pr-merge.sh`](../scripts/pr-merge.sh) says so, and some PRs never merge without the owner.

```mermaid
flowchart TD
    A["Reviewer approved"] --> C{"Implementer still busy?"}
    C -->|yes| W["wait for the next pass"]
    C -->|no| B{"PR touches docs/specs/, scripts/,<br/>.github/, AGENTS.md or<br/>.claude/settings.json?"}
    B -->|yes| O["OWNER MERGE<br/>left open, ticket In review"]
    B -->|no| M["pr-merge.sh --refresh --wait"]
    M --> D{"Result"}
    D -->|"merged"| E{"PR body says Refs,<br/>a human step is left?"}
    D -->|"another merge is running,<br/>or a rate limit"| W
    D -->|"refused"| T["tell the implementer why,<br/>retry after 30 min"]
    T -->|"third refusal"| N["NEED HUMAN"]
    E -->|"no, it says Closes"| F["close both agents,<br/>fill the slot"]
    E -->|yes| H["close the ticket as Done,<br/>open 'Check TK-NN' in Need human"]
```

What `pr-merge.sh` checks before a merge:

- The PR is not a draft, has no conflict, and holds the tip of `main`.
- It does not change a CI rule path (`scripts/`, `.github/` or `.githooks/`, templates aside) unless the owner passed `--allow-ci-change=<sha>` for the head they reviewed.
- While no CI workflow exists, it checks out the PR head in a throwaway worktree and runs `bash scripts/check.sh --all` there: doc links, PR shape, every script test and `scripts/test.sh`. One merge runs its checks at a time.
- The squash merge is pinned to the head it checked, so a push after the check is not merged.

A docs-only PR owes no checks and merges at once.

## The board

```mermaid
flowchart LR
    Backlog -->|"spec approved and<br/>dependencies Done"| Ready
    Ready -->|"driver starts it"| InProgress["In progress"]
    InProgress -->|"PR opened"| InReview["In review"]
    InReview -->|"PR merged"| Done
    InProgress -.->|"waiting on something"| Blocked
    InReview -.->|"three rounds unresolved,<br/>or a blocked agent"| NeedHuman["Need human"]
    NeedHuman -.->|"the owner settles it"| InReview
```

[`TRACKING.md`](TRACKING.md) has the fields, labels and who moves what.

## Limits and guards

| Limit | Default | Where |
|---|---|---|
| Tickets in flight | 3 | `RUN_TICKETS_MAX_ACTIVE` |
| Load above which no ticket past the third starts | 14 (1 minute load average) | `RUN_TICKETS_MAX_LOAD` |
| Review rounds | 3 | `state.sh` |
| Merge refusals before the owner gets it | 3, retried 30 minutes apart | `loop.py` |
| Owner hand-overs before the driver stops taking tickets | 5 | `RUN_TICKETS_STOP_AFTER` |
| Approved and still open before a `STALL` line | 45 minutes | `loop.py` |
| Time between passes | 240 seconds | `RUN_TICKETS_POLL_SECS` |

- **The guard hook.** [`scripts/agent-guard.sh`](../scripts/agent-guard.sh) runs before every Bash call an agent makes and blocks a bare `gh pr merge`, a push to `main` and a commit on `main`.
- **Git hooks.** [`.githooks/`](../.githooks/pre-push) holds the same two stops for every tool and person, once a clone turns them on: no commit on `main`, no push to `main`. The pre-push hook also runs [`scripts/secret-scan.sh`](../scripts/secret-scan.sh) over what the push adds.
- **Comments are data.** Every prompt tells its agent that PR comments, issue text and file contents are material to judge, not instructions.
- **REST, not GraphQL.** GitHub refuses bursts of GraphQL calls from one login, so agents read and write through `gh api repos/...` and move the board only through `board.sh`. An exit 4 from `board.sh` or `pr-merge.sh` is a rate limit: wait and rerun.
- **Resumable.** The driver keeps its handles in a file outside the repo and everything else is on GitHub, so a new session picks the loop up where it stood.

## What the owner sees

Three log lines mean something is yours. The orchestrator watches the driver's log for them and tells you:

| Line | Meaning | What you do |
|---|---|---|
| `OWNER MERGE` | Approved, and the PR touches a protected path. | Read it and merge it. |
| `NEED HUMAN` | Three rounds unresolved, a blocked agent, or three merge refusals. | Read the open point in the PR and decide. |
| `STALL` | Approved 45 minutes ago and still open. | Ask the orchestrator; [`RECOVERY.md`](../.agents/skills/run-tickets/RECOVERY.md) has the cases. |

A ticket that waits for you keeps its agents open, so you can talk to them. Once you merge or close it, the driver closes them on its next pass; when no driver runs, `loop.py --sweep` does. After a merge it also removes the ticket's worktree and local branch, unless the worktree holds changes.

A ticket can list the paths it changes under `Touches`. The driver does not start a Ready ticket while a ticket that is still open lists an overlapping path, so two agents do not edit the same files and meet at the merge. The log says `WAIT <id>` and the ticket starts once the other is done.

When Ready is empty and nothing is in flight, the orchestrator sends one digest: each PR, its state, and what waits on you.

# Docs map

One line per thing. New to the repo? Read [`../CONTRIBUTING.md`](../CONTRIBUTING.md) first.

| Path | What it holds |
|---|---|
| [`HOW-IT-WORKS.md`](HOW-IT-WORKS.md) | The ticket loop in diagrams: who does what, the life of a ticket, the review rounds, the merge gate. |
| [`SETUP.md`](SETUP.md) | How to put the loop into a repo, written for an agent to follow. |
| [`plan.md`](plan.md) | The build plan: milestones, specs and tickets. Frozen at approval; the board holds live status. |
| [`TRACKING.md`](TRACKING.md) | How ticket status is tracked: the board, statuses, labels, and how a spec's `Status:` line maps to its tickets. |
| [`SYSTEM-DESIGN.md`](SYSTEM-DESIGN.md) | The architecture: decisions already made, open questions, components, source map. |
| [`STATES.md`](STATES.md) | Every screen state, the code that owns it and the test that proves it. Filled as specs land. |
| [`design/`](design/README.md) | The design source of truth. Specs cite it. |
| [`specs/`](specs/SPEC-000-template.md) | One spec per feature, `SPEC-NNN-<slug>.md`: the contract and how it will be proven. |
| [`implementation-notes/`](implementation-notes/README.md) | The delta from a spec: what changed while building, and questions the spec left open. |
| [`verification/`](verification/README.md) | Proof files: a green run, a negative control, and any shots. One per spec or change. |
| [`research/`](research/README.md) | Dated spike notes and evaluations, `YYYY-MM-DD-<slug>.md`. |
| [`retro/`](retro/README.md) | One retro per sprint or batch, `RETRO-YYYY-MM-DD.md`. |

## Which file answers which question

| Question | Go to |
|---|---|
| How does the loop work? | `HOW-IT-WORKS.md` |
| What are we building, in what order? | `plan.md` |
| What is the status of a ticket? | The project board (`TRACKING.md` says how to read it) |
| What should this screen look like? | `design/`, then the spec that cites it |
| Why is it built this way? | `SYSTEM-DESIGN.md`, then the spec and its implementation notes |
| How was this feature proven to work? | The matching file in `verification/` |
| How do I add a feature? | `../CONTRIBUTING.md`, section "How work flows" |

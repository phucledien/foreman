# Plan

Status: draft, until the owner approves it. After approval this file is frozen: the board holds live status (`TRACKING.md`).

## Milestones

| Milestone | Goal | Holds |
|---|---|---|
| M0 Foundation | The loop running, the open questions answered | _specs and research tickets_ |

## Specs

Drafted in this order, each as a spec issue (`SPEC-NNN <title>`, label `type:spec`).

| Spec | Title | Depends on | Design files |
|---|---|---|---|
| SPEC-001 | Steer a loop from the app | none | none: no design file for foreman yet |

## Tickets

One row per ticket, `TK-NN`. A spec's build tickets are added by its drafter in the spec PR.

| Id | Title | Spec | Depends on | Size |
|---|---|---|---|---|
| TK-1 | Bind the board's repo, start and stop a project's loop from the Overview | SPEC-001 | SPEC-001 approved | M |
| TK-2 | Config view names the file the loop started here reads | SPEC-001 | TK-1 | S |
| TK-3 | Open a "Needs you" row in the browser | SPEC-001 | SPEC-001 approved | S |
| TK-4 | Live run beside a real loop, README and roadmap updated | SPEC-001 | TK-1, TK-2, TK-3 | M |
| TK-14 | Watch a ticket's agent: view, keys and plain handles | SPEC-002 | SPEC-002 approved | M |
| TK-15 | Watch a Rex or tmux agent with liveness from its process | SPEC-002 | TK-14, TK-8 | M |
| TK-16 | Live Watch of claude, codex and opencode agents, roadmap updated | SPEC-002 | TK-15, TK-4 | M |

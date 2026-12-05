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
| _none yet_ | | | |

## Tickets

One row per ticket, `TK-NN`. A spec's build tickets are added by its drafter in the spec PR.

| Id | Title | Spec | Depends on | Size |
|---|---|---|---|---|
| TK-1 | Start and stop a project's orchestrator, and say whose driver runs | SPEC-001 | SPEC-001 approved | M |
| TK-2 | Config view names the file the running loop reads, and saves the board | SPEC-001 | TK-1 | S |
| TK-3 | Send a line to a ticket's implementer or reviewer | SPEC-001 | SPEC-001 approved | M |
| TK-4 | Merge a waiting PR from "Needs you" at the confirmed head | SPEC-001 | SPEC-001 approved | M |
| TK-5 | Send back with a note and open in the browser from "Needs you" | SPEC-001 | TK-3 | S |
| TK-6 | Live run beside a real loop, and the README and roadmap updated | SPEC-001 | TK-1, TK-2, TK-3, TK-4, TK-5 | M |

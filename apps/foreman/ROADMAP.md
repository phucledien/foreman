# Foreman: what has to work

This is the list of what the terminal app must do before it matches what it was started for. A ticked box means it is on `main` today. Each open box says how to tell it is done.

Last checked against `main` on 2026-12-05.

## The goal

One place above the loop. You say what to build or fix and you decide what only you can decide. The app talks to the agents for you and comes back only when it needs you. You should not have to read an orchestrator's scroll to find out where things stand.

## Where it is today

Foreman watches a loop and edits who runs each role. It cannot start a loop, send a message, hold a chat or filter anything for a main session. Those are the next three groups below.

## 1. See the loop

- [x] Every project that ran a loop on this machine, in one app.
- [x] "Needs you" first: a PR only you may merge, an escalation, a stall.
- [x] Tickets in flight, each ticket's own log lines, the whole log.
- [x] The same overview as text (`--status`) for a script or an agent.
- [ ] How long each item has waited. Done when a waiting ticket shows its age. Blocked today: the log has times and no dates.
- [ ] Proven beside a real loop. Done when the app has run next to a live driver for a full batch and what it showed matched GitHub.

## 2. Choose who runs each role

- [x] Harness and model per role (claude, codex, opencode), and the two limits for Claude agents.
- [x] A save goes to your own copy outside the repo.
- [ ] The loop reads your copy without a line typed by hand. Done when a loop started from the app uses the saved file and the Config view says which file the running loop reads.
- [ ] A real codex and a real opencode agent started by the loop. Done when each has run one ticket to a merged PR. Today both are tested with fakes only.
- [ ] Most agents at once, review rounds before a person, and what counts as a one-way door, as settings. Done when they are rows in Config and the driver obeys them.

## 3. Steer from the app

Nothing in this group is built.

- [ ] Start and stop a project's loop. Done when one key starts the orchestrator through the kit's own start script, the Overview shows it running, and one key stops it.
- [ ] Send a message to an agent. Done when a line typed on a ticket reaches that ticket's agent through `agent.sh tell` and the send shows in the log.
- [ ] Answer from "Needs you". Done when a waiting item can be merged, sent back with a note, or opened in the browser from its row.

## 4. Main session and less noise

Nothing in this group is built. It is the part that makes the app more than a viewer.

- [ ] A chat pane. Done when there is a view where you type to one main session and read its answers, and it stays open while you move between projects.
- [ ] The main session sends work down. Done when "fix the tag filter in notes-app" typed in chat becomes a request to that project's orchestrator, with no terminal switch.
- [ ] Only what needs you comes up. Done when the main session is woken by the three alerts (owner merge, need human, stall) and the end of a batch, and by nothing else. Agent starts, review passes and merges stay in the project views.
- [ ] The main session does not poll. Done when it sits idle between wake-ups: the app filters the driver's files and hands it the alert.
- [ ] A count that proves the quiet. Done when the app shows, per day, how many times the main session was woken against how many lines the orchestrator logged.
- [ ] A cost that stays flat. Done when the main session runs on a chosen model with a fresh context each day, or another rule that keeps its context from growing.

## 5. From an idea to tickets

Nothing in this group is built in the app. The kit has prompts for drafting and reviewing a spec, and an orchestrator can run them today from its own session.

- [ ] Start a project from an idea. Done when the app takes a few lines of idea and returns a draft of the architecture and its decision records for you to accept or send back.
- [ ] Milestones and specs. Done when accepted architecture becomes milestones and specs, and you review the specs in one sitting from the app.
- [ ] Specs to tickets. Done when an approved spec is split into GitHub issues on the board, with what blocks what, after you confirm the list.
- [ ] A new bug or feature goes the same way. Done when a request typed in chat is planned, split and queued without a new setup.
- [ ] Start the loop from there. Done when the last step of the plan flow starts the loop on the new tickets.

## 6. More than one machine

Nothing in this group is built or designed in detail.

- [ ] See which machine each agent runs on, and its load.
- [ ] Run agents on another machine (a second Mac, a server, a sandbox). Done when a ticket is implemented on a machine other than the one the app runs on.

## Order

Group 3 first, since a main session needs a way to start a loop and to send a message. Then group 4, then group 5. The open boxes in groups 1 and 2 fit in beside them. Group 6 waits until one machine is not enough.

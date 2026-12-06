# Foreman: what has to work

This is the list of what the terminal app must do before it matches what it was started for. A ticked box means it is on `main` today. Each open box says how to tell it is done.

Last checked against `main` on 2026-12-06.

## The goal

One place above the loop. You say what to build or fix and you decide what only you can decide. The app talks to the agents for you and comes back only when it needs you. You should not have to read an orchestrator's scroll to find out where things stand.

Two things on screen carry that:

- **The overview** says what is happening at a high level.
- **The main session** is the one place you steer, chat and answer the loop's questions.

The orchestrator, the implementers and the reviewers are below that line. They are too low level to be your attention. You can open one to watch it work, and that is all: the app gives you no place to type to them.

## Where it is today

Foreman watches a loop, edits who runs each role, starts and stops a project's loop, opens a waiting row in the browser, and names the file a loop it started reads. It cannot send a message, hold a chat or filter anything for a main session. Those are the next groups below.

## 1. See the loop

- [x] Every project that ran a loop on this machine, in one app.
- [x] "Needs you" first: a PR only you may merge, an escalation, a stall.
- [x] Tickets in flight, each ticket's own log lines, the whole log.
- [x] The same overview as text (`--status`) for a script or an agent.
- [ ] Open an agent to watch it. Done when, from a ticket, one key shows that agent's session as it works, whichever harness runs it (claude, codex or opencode), and another key goes back. Read only: nothing typed in the app reaches the agent.
- [ ] How long each item has waited. Done when a waiting ticket shows its age. Blocked today: the log has times and no dates.
- [ ] Proven beside a real loop. Done when the app has run next to a live driver for a full batch and what it showed matched GitHub.

## 2. Choose who runs each role

- [x] Harness and model per role (claude, codex, opencode), and the two limits for Claude agents.
- [x] A save goes to your own copy outside the repo.
- [x] The loop reads your copy without a line typed by hand. Done when a loop started from the app uses the saved file and the Config view says which file the running loop reads.
- [ ] A real codex and a real opencode agent started by the loop. Done when each has run one ticket to a merged PR. Today both are started by `agent.sh` in a Rex tab in a smoke test (`docs/verification/open-tab-codex-opencode.md`); the loop has not run either to a merged PR.
- [ ] Most agents at once, review rounds before a person, and what counts as a one-way door, as settings. Done when they are rows in Config and the driver obeys them.

## 3. What the main session stands on

`S`, `X` and `o` are built and their tests pass; a live run on a board bound to the test repo `phucledien/foreman-live-test` showed them (`docs/verification/foreman-live-run.md`). The boxes that run proves are ticked; the rest stay open.

- [x] Start and stop a project's loop. Done when one key starts the orchestrator through the kit's own start script, the Overview shows it running, and one key stops it.
- [ ] The app can pass a line down. Done when the app can send a line to a project's orchestrator, or through it to a ticket's agent, with `agent.sh tell`, and the send shows in the log. The main session uses this. There is no box for you to type to an agent.
- [x] Answer from "Needs you". Done when a waiting item can be merged, sent back with a note, or opened in the browser from its row.

## 4. Main session and less noise

Nothing in this group is built. This is the main goal: with the overview, it is where your attention goes.

- [ ] A chat pane. Done when there is a view where you type to one main session and read its answers, and it stays open while you move between projects.
- [ ] The main session sends work down. Done when "fix the tag filter in notes-app" typed in chat becomes a request to that project's orchestrator, with no terminal switch.
- [ ] Only what needs you comes up. Done when the main session is woken by the three alerts (owner merge, need human, stall) and the end of a batch, and by nothing else. Agent starts, review passes and merges stay in the project views.
- [ ] The main session does not poll. Done when it sits idle between wake-ups: the app filters the driver's files and hands it the alert.
- [ ] A count that proves the quiet. Done when the app shows, per day, how many times the main session was woken against how many lines the orchestrator logged.
- [ ] A cost that stays flat. Done when the main session runs on a chosen model with a fresh context each day, or another rule that keeps its context from growing.

## 5. From an idea to tickets

Nothing in this group is built in the app. The kit has prompts for drafting and reviewing a spec, and an orchestrator can run them today from its own session.

There are two cases. Both end the same way: tickets on the board that the loop picks up.

### Case A: a new project

- [ ] Start from an idea. Done when the app takes a few lines of idea and returns a draft of the architecture and its decision records for you to accept or send back.
- [ ] Milestones and specs. Done when accepted architecture becomes milestones and specs, and you review the specs in one sitting from the app.
- [ ] Specs to tickets. Done when an approved spec is split into GitHub issues on the board, with what blocks what, after you confirm the list.
- [ ] Start the loop from there. Done when the last step of the plan flow starts the loop on the new tickets.

### Case B: a feature or a fix on a project that already runs

What you should have to do: pick the project, say what you want in a line or two, answer what only you can answer, approve the plan. Nothing else.

- [ ] Ask in one place. Done when "add share links to notes-app" or "the tag filter drops the last tag" typed in chat, with the project named or picked, starts the flow. No issue written by hand, no terminal switch.
- [ ] The app sorts it. Done when it says whether this is a small fix (one ticket, no spec) or a feature (a spec, then tickets), shows why, and lets you overrule it.
- [ ] A fix goes straight to a ticket. Done when a small fix becomes one GitHub issue with the steps to see the bug and the paths it touches, and you confirm it with one key.
- [ ] A feature gets a spec first. Done when the app drafts the spec against the code and the decision records that exist, asks you only the open questions, and you approve it or send it back from the app.
- [ ] It joins the running loop. Done when the new tickets land in Ready on the board and the driver takes them in its next pass, with no restart, and waits when a ticket in flight touches the same paths.
- [ ] You can follow it. Done when the request shows as one line in the app with its tickets under it, from "asked" to "merged", and comes back to "Needs you" only for a decision or a hands-on check.
- [ ] Urgent fixes go first. Done when a fix marked urgent is taken before the other Ready tickets.

Until this is built, the way to do it is by hand: tell the project's orchestrator what you want in its own session, or file the issue yourself. A feature needs a spec you approve before its tickets move to Ready.

## 6. Release a version

Nothing in this group is built, in the app or in the kit. The loop ends at a merge to `main`; it has no idea of a version, a staging site or production.

What you should have to do: say "release notes-app", read what is in it, try it on staging, and say yes to production. The yes to production is always yours.

- [ ] The project says how it ships. Done when a file in the repo names the steps for each place (staging, production, an app store build) as commands, set up once, and the app reads it. Every project ships its own way, so the app runs your commands and does not invent them.
- [ ] See what is in the release. Done when the app lists the merged tickets since the last release, any that are still in flight or waiting on you, and any hands-on check not yet done.
- [ ] Cut the version. Done when one request picks the next version number, writes the change notes from the merged tickets, and tags the commit, after you confirm the number and the notes.
- [ ] Ship to staging. Done when the app runs the staging steps, shows each step's result, and stops on the first failure with the output.
- [ ] Check staging. Done when the hands-on checks of the tickets in this release are one list you tick off, and a failed check becomes a fix ticket through group 5, case B.
- [ ] Ship to production. Done when production runs only after your explicit yes for this version, never from a message on the board or from an agent, and uses the commit that was on staging.
- [ ] Know what is live. Done when the Overview shows, per project, which version is on staging and which on production, and how many merged tickets are not yet released.
- [ ] Go back. Done when one request puts the previous version back on production, if the project's file says how.
- [ ] Keep building meanwhile. Done when the loop keeps merging to `main` during a release and none of it reaches the version already cut.

Until this is built, a release is by hand: stop merging what you do not want in it, tag the commit, and run your own deploy commands.

## 7. More than one machine

Nothing in this group is built or designed in detail.

- [ ] See which machine each agent runs on, and its load.
- [ ] Run agents on another machine (a second Mac, a server, a sandbox). Done when a ticket is implemented on a machine other than the one the app runs on.

## Order

Group 3 first, and only as far as group 4 needs it: a main session needs a way to start a loop and to pass a line down. Then group 4, which is the point of the app, then group 5. The open boxes in groups 1 and 2 fit in beside them. Group 6 can come any time after group 3, since it needs only a way to run a command from the app. Group 7 waits until one machine is not enough.

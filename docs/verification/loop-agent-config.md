# The harness and model of each role, the token limits and the driver notes

Machine: macOS 27.0, /bin/bash 3.2.57, python3 3.14.8 and /usr/bin/python3 3.9.6, tmux for the run by hand.

| Check | How | Result |
|---|---|---|
| A Claude agent starts with its advisor off and its context summarized at 200000 tokens, in plain, Rex and tmux; the two settings change it | `test-agent.sh` | pass |
| `agents.toml` picks the harness and model per role; codex and opencode run headless and are resumed by their own session ids; the environment wins over the file | `test-agent.sh` | pass |
| A bad harness, a file that does not parse, a named file that is missing and a harness that is not installed stop with exit 2 and start nothing | `test-agent.sh` | pass |
| `orchestrator.sh` starts claude on the orchestrator's model and refuses another harness | `test-agent.sh` | pass |
| The small TOML reader for Python before 3.11 reads the shipped file and two fixtures as `tomllib` does, and refuses what it does not know | `test-agent.sh` | pass |
| The whole of `test-agent.sh` with `python3` being 3.9.6 | by hand, below | pass |
| The watcher of `DRIVER.md` under /bin/bash 3.2 | by hand, below | pass |
| foreman saves a config for a copy of this kit and the kit's `agents.py` reads it | by hand, below | pass |

Not covered: no real agent was started. claude, codex and opencode are fakes in the test, so nothing here shows Claude Code honouring `CLAUDE_CODE_DISABLE_ADVISOR_TOOL` or `CLAUDE_CODE_AUTO_COMPACT_WINDOW`, or a real codex or opencode session being resumed. The driver notes are instructions for the orchestrator, and nothing checks that a session follows them.

## Negative control

Each break was made on a clean tree, the test run, and the file restored with git checkout.

Break 1: the advisor limit is written as 0 (`CLAUDE_CODE_DISABLE_ADVISOR_TOOL=0` in `agent.sh`).

Command: /bin/bash .claude/skills/run-tickets/test-agent.sh
Exit: 1
Output:
```text
FAIL  plain start: the advisor is off and the context is summarized at 200000
FAIL  plain: the resumed session has the same two limits
FAIL  RUN_TICKETS_COMPACT_AT=150000 reaches the agent
FAIL  rex start: the pane command carries the two limits
FAIL  the environment's harness wins, the file's model for the other harness is dropped, RUN_TICKETS_ADVISOR=0 turns the advisor off
FAIL  tmux start: the pane has the two limits
failures: 6
```
Verdict: RED, as expected

Break 2: the reviewer is looked up under the implementer's name (`agents.py`).

Command: /bin/bash .claude/skills/run-tickets/test-agent.sh
Exit: 1
Output:
```text
FAIL  a file with notes after its values is read: harness, model, advisor and size
failures: 1
```
Verdict: RED, as expected

Break 3: the small reader takes a table name that does not end and a number with a point (`agents.py`).

Command: /bin/bash .claude/skills/run-tickets/test-agent.sh
Exit: 1
Output:
```text
FAIL  the small TOML reader refuses what it does not know (a list, an inline table, an escape, a number with a point)
failures: 1
```
Verdict: RED, as expected

## By hand

### Python 3.9

A folder holding one link, `python3` to /usr/bin/python3 (3.9.6), put first on PATH.

Command: PATH=<that folder>:$PATH /bin/bash .claude/skills/run-tickets/test-agent.sh
Exit: 0
Output:
```text
98 lines PASS
failures: 0
```
Verdict: GREEN (on 3.9 every config in the test goes through the small reader)

### The watcher

A log of two lines, the second with "OWNER MERGE" in the middle of its text. The watcher was started with `last_line` 2, then three lines were added: a review line, an `OWNER MERGE` and a `NEED HUMAN`. It was run again with 4.

Command: the block under "Without Monitor" in DRIVER.md, through /bin/bash, twice
Exit: 0
Output:
```text
first: 4:10:03:00 OWNER MERGE TK-1 pr 2 (scripts/x.sh)
5:10:04:00 NEED HUMAN TK-2 pr 3: three review rounds
stray tails: 0
```
Verdict: GREEN (it ends on the first new alert, skips text that only mentions one, picks up the alert written meanwhile, and leaves no tail behind)

### foreman on a copy of the kit

The skill folder of this branch in a scratch repo named `ticket`, with a one-line `loop.log`. The release build of `apps/foreman` ran in a tmux pane with `HOME` set to an empty folder. Keys: `4`, `j`, `j`, space, `e`, the model name, enter, `s`.

```text
 role            harness     model
 orchestrator    claude      claude-opus-5-5
 implementer     claude      claude-opus-5-5
 reviewer        codex       gpt-6.2-sol
 On screen: your own file, ~/.config/foreman/ticket/agents.toml
 The loop reads it only when the orchestrator is started in a shell that has:
   export RUN_TICKETS_CONFIG="$HOME/.config/foreman/ticket/agents.toml"
 It is a copy: later changes to the repo's agents.toml do not reach it. Delete it to go back to the repo's file.
 1 Overview  2 Tickets  3 Log  4 Config   saved your copy for ticket; the repo is untouched
```

Command: git status --porcelain (in the scratch repo)
Exit: 0
Output:
```text
```
Verdict: GREEN (the repo is untouched)

Command: for p in python3 /usr/bin/python3; do RUN_TICKETS_CONFIG=~/.config/foreman/ticket/agents.toml $p -I -B .claude/skills/run-tickets/agents.py review | tr '\n' ' '; echo; $p -I -B .claude/skills/run-tickets/agents.py review | tr '\n' ' '; echo; done
Exit: 0
Output:
```text
codex gpt-6.2-sol 0 200000 
claude claude-opus-5-5 0 200000 
codex gpt-6.2-sol 0 200000 
claude claude-opus-5-5 0 200000 
```
Verdict: GREEN (with the variable both Pythons read the saved reviewer; without it both read the repo's file)

## Final green run

Command: /bin/bash .claude/skills/run-tickets/test-agent.sh
Exit: 0
Output:
```text
98 lines PASS
failures: 0
```
Verdict: GREEN

`test-loop.sh`, `test-state.sh` and `test-wait.sh` also end `failures: 0`.

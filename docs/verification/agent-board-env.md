# A Claude agent in a tab gets the board settings

Machine: macOS 27.0.

A repo can name its board with `BOARD_OWNER`, `BOARD_OWNER_KIND` and `BOARD_NUMBER` in the environment and keep the placeholder names in its files. An agent started in a rex or tmux tab does not inherit the environment of `agent.sh`, so `scripts/board.sh` in that agent read the placeholder board. `agent.sh` now passes the three names along with the two Claude limits.

Seen on the first run of the loop on this repo: the spec drafter could not move its issue (`board.sh set` exit 3, then "is not on the board" against board 1).

| Check | How | Result |
|---|---|---|
| The three names, when set, are on the pane's command | `test-agent.sh`: "rex start: the board settings go to the pane" | pass |
| Unset names add nothing | `test-agent.sh`: "rex start: no board setting, none passed" | pass |

## Negative control

Break: the loop over the three names reads a name that is never set.

Command: bash .agents/skills/run-tickets/test-agent.sh
Exit: 1
Output:
```text
FAIL  rex start: the board settings go to the pane
FAIL  rex start: no board setting, none passed
failures: 2
```
Verdict: RED, as expected

negctl restored the file with git checkout and the test went green again (exit 0).

## Final green run

Command: bash .agents/skills/run-tickets/test-agent.sh
Exit: 0
Output:
```text
failures: 0
```
Verdict: GREEN

Not proven: a real agent in a real tab reading the board after this change.

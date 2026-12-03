---
name: busy-is-not-a-refusal
description: A merge refused because another merge holds the checks means busy, not broken; a driver restart must reload its saved marks.
---

`scripts/pr-merge.sh` exits at once with "another pr-merge ... is running the local checks" when a second merge starts while one runs. A loop driver that counted it as a refusal waited for a new commit that never came, and two approved PRs sat unmerged for hours with nothing logged.

**Why:** the line reads like a refusal (it says "refused"), but nothing is wrong with the PR: it only has to wait its turn. The same goes for exit 4, a GitHub rate limit.

**How to apply:** in anything that drives `pr-merge.sh`, read the busy line and exit 4 as "wait and retry next pass", with no try counted and no message to the implementer. Count only other refusals, retry the same head after a pause even with no new commit, and log a line a person will see when an approved PR stays open too long. Keep the tries, refusal times and stall clocks in a saved file and reload it on restart, so a restart neither forgets a refusal nor blocks a try whose pause has passed. `run-tickets/loop.py` does this; `test-loop.sh` proves it.

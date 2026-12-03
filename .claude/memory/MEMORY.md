# Repo lessons

Each line is one lesson that cost time once. Read the note before you do the work it covers. Add a note in the PR that paid for it: `AGENTS.md`, section "Lessons".

- [GitHub GraphQL bursts](github-graphql-bursts.md): GitHub refuses bursts of GraphQL calls with points left; use `gh api repos/...` (REST) and `scripts/board.sh`, and rerun on exit 4.
- [Busy is not a refusal](busy-is-not-a-refusal.md): pr-merge's "another pr-merge is running" and exit 4 mean wait, not broken; count only other refusals and reload saved marks on restart.
- [Negative control must take effect](negctl-mutation-must-take-effect.md): a mutation that edits the file but not the behavior keeps a control green; read the computed result of the break first.

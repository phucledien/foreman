---
name: github-graphql-bursts
description: GitHub refuses bursts of GraphQL calls with hourly points left; gh project and most gh pr and gh issue commands are GraphQL, gh api repos/... is REST.
---

GitHub answers "GraphQL: API rate limit exceeded" in bursts while `gh api rate_limit` still shows thousands of GraphQL points left. A refusal can last from minutes to over half an hour. Every `gh project` command and most `gh pr` and `gh issue` commands call GraphQL, and a `gh project` command first probes whether the owner is a user, so one `gh project item-list` of this board was three GraphQL requests under `GH_DEBUG=api`. A refused probe prints only "unknown owner type".

**Why:** many agents share one login.

**How to apply:** read and write PRs, issues and comments with `gh api repos/{owner}/{repo}/...` (REST). Move the board only through `scripts/board.sh`, which caches the ids and makes one GraphQL call per move. When `board.sh` or `pr-merge.sh` exits 4, wait and rerun: it is a rate limit, not a refusal. Count requests with `GH_DEBUG=api` (lines `* Request to https://api.github.com/graphql`) or the scripts' `TK_GH_TRACE` file.

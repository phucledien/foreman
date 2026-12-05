# GitHub calls

GitHub refuses bursts of GraphQL calls from one login. Every `gh project` command and most `gh pr` and `gh issue` commands call GraphQL (`gh pr view`, `gh pr list`, `gh issue view` and `gh pr diff` did under `GH_DEBUG=api`; for a diff use the REST call below). The orchestrator and every agent it starts read and write PRs, issues and comments through the REST API, and move the board only through `bash scripts/board.sh` (it caches the board's ids and makes one GraphQL call per move). Run each from the repo; `gh` fills in `{owner}` and `{repo}`.

| Need | Call |
|---|---|
| Read an issue | `gh api repos/{owner}/{repo}/issues/<n> --jq .body` |
| Find a branch's PR | `gh api "repos/{owner}/{repo}/pulls?head={owner}:<branch>&state=open" --jq '.[].number'` |
| Read a PR, its head | `gh api repos/{owner}/{repo}/pulls/<n> --jq .head.sha` |
| Its diff | `gh api repos/{owner}/{repo}/pulls/<n> -H "Accept: application/vnd.github.diff"` |
| Its comments | `gh api repos/{owner}/{repo}/issues/<n>/comments --paginate --jq '.[] | "\(.user.login): \(.body)"'` |
| Post a comment | `gh api repos/{owner}/{repo}/issues/<n>/comments -F body=@<file>` |
| Open a PR | `gh api repos/{owner}/{repo}/pulls -f title=<title> -f head=<branch> -f base=main -F body=@<file>` |
| Add an issue to the board | `gh api -X POST users/your-login/projectsV2/1/items -f type=Issue -F id=<the issue's id>` (the numeric `id` from the issue, not its number) |
| Add a label | `gh api repos/{owner}/{repo}/issues/<n>/labels -f "labels[]=need-human"` |

`scripts/board.sh` and `scripts/pr-merge.sh` wait out a rate limit themselves and exit 4 when it outlasts their retries. Exit 4 is no refusal: wait a few minutes and run the same command again.

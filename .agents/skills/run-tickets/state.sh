#!/bin/bash
# state.sh - what the review loop owes next for one branch, read from PR comments only.
#
#   bash .agents/skills/run-tickets/state.sh <branch> [issue]
#   bash .agents/skills/run-tickets/state.sh --help
#
# Prints one line:
#   wait-impl         no open PR on the branch, or no "TK-IMPL ready" comment yet
#   blocked           the implementer asked the owner something ("TK-IMPL blocked")
#   review <n>        the reviewer owes round n
#   respond <n>       the implementer owes its answer to review round n
#   resolved <n>      the reviewer approved in round n
#   escalate          round 3 ended with changes still requested: Need human
#   done <word>       a "TK-LOOP <word>" comment closed the loop (resolved or escalated)
# then, when a PR exists, a second line "pr <number>".
# Only the first line of a comment counts, only from the login gh is signed in as (the
# agents post as the owner; anyone else's marker is ignored), and only these markers:
#   TK-IMPL ready done-when=MET|NEEDS-HUMAN
#   TK-IMPL blocked                          on the PR, or on the issue when [issue] is given
#   TK-LOOP unblocked                        the owner answered; clears every earlier blocked
#   TK-REVIEW round=<n> verdict=APPROVE|CHANGES
#   TK-RESPONSE round=<n>
#   TK-LOOP resolved|escalated ...
# Rounds count in order: review 1, response 1, review 2, response 2, review 3. A marker
# out of that order is ignored (a second round 1, a response before its review, a round
# above 3), so three rounds is the limit whatever gets posted.
# gh returns at most the newest 100 comments of a PR; a loop never comes near that.
# STATE_JSON names a file holding `gh pr list --head <branch> --state open --json
# number,comments` output, STATE_ISSUE_JSON one holding `gh issue view <issue> --json
# comments`, and STATE_LOGIN the login, to read instead of the network; the test uses them.
# Exit 0 ok, 2 usage, 3 gh failed. Needs gh and python3.
set -euo pipefail

case "${1:-}" in
"") sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
-h | --help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
branch=$1
issue="${2:-}"

if [ -n "${STATE_JSON:-}" ]; then
    json="$(cat "$STATE_JSON")" || { echo "state: cannot read STATE_JSON file $STATE_JSON" >&2; exit 3; }
else
    json="$(gh pr list --head "$branch" --state open --json number,comments)" || {
        echo "state: gh could not read the PR for $branch" >&2
        exit 3
    }
fi
issue_json='{"comments":[]}'
if [ -n "${STATE_ISSUE_JSON:-}" ]; then
    issue_json="$(cat "$STATE_ISSUE_JSON")" || { echo "state: cannot read STATE_ISSUE_JSON file $STATE_ISSUE_JSON" >&2; exit 3; }
elif [ -n "$issue" ] && [ -z "${STATE_JSON:-}" ]; then
    issue_json="$(gh issue view "$issue" --json comments)" || {
        echo "state: gh could not read issue $issue" >&2
        exit 3
    }
fi
login="${STATE_LOGIN:-}"
if [ -z "$login" ]; then
    login="$(gh api user --jq .login)" || { echo "state: gh could not read the signed-in login" >&2; exit 3; }
fi

printf '%s' "$json" | ISSUE_JSON="$issue_json" LOGIN="$login" python3 -I -c '
import json, os, re, sys
try:
    prs = json.load(sys.stdin)
    issue = json.loads(os.environ["ISSUE_JSON"])
except ValueError:
    sys.stderr.write("state: gh returned something that is not JSON\n")
    sys.exit(3)
login = os.environ["LOGIN"]
def firsts(comments):
    return [(c.get("body") or "").split("\n", 1)[0].strip() for c in comments or []
            if ((c.get("author") or {}).get("login") or "") == login]
blocked = False
for line in firsts(issue.get("comments")):
    if line.startswith("TK-IMPL blocked"):
        blocked = True
    if line.startswith("TK-LOOP unblocked"):
        blocked = False
if not prs:
    print("blocked" if blocked else "wait-impl")
    sys.exit(0)
pr = prs[0]
impl = False
closed = None
review_round, verdict, response_round = 0, None, 0
for line in firsts(pr.get("comments")):
    if line.startswith("TK-IMPL ready"):
        impl = True
    if line.startswith("TK-IMPL blocked"):
        blocked = True
    if line.startswith("TK-LOOP unblocked"):
        blocked = False
    m = re.match(r"TK-REVIEW round=(\d+) verdict=(APPROVE|CHANGES)$", line)
    if m and impl and verdict != "APPROVE":
        n = int(m.group(1))
        if n == review_round + 1 and n <= 3 and response_round == review_round:
            review_round, verdict = n, m.group(2)
    m = re.match(r"TK-RESPONSE round=(\d+)$", line)
    if m and int(m.group(1)) == review_round and verdict == "CHANGES" and response_round < review_round < 3:
        response_round = review_round
    m = re.match(r"TK-LOOP (resolved|escalated)\b", line)
    if m:
        closed = m.group(1)
if closed:
    out = "done " + closed
elif blocked:
    out = "blocked"
elif not impl:
    out = "wait-impl"
elif review_round == 0:
    out = "review 1"
elif verdict == "APPROVE":
    out = "resolved %d" % review_round
elif review_round >= 3:
    out = "escalate"
elif response_round < review_round:
    out = "respond %d" % review_round
else:
    out = "review %d" % (review_round + 1)
print(out)
print("pr %s" % pr.get("number"))
'

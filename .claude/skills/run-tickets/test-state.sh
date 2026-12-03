#!/bin/bash
# test-state.sh - state.sh against canned PR comment lists. No network.
#
#   bash .claude/skills/run-tickets/test-state.sh
#
# Exit 0 when every case passes.
set -euo pipefail
cd "$(dirname "$0")"
T="$(mktemp -d "${TMPDIR:-/tmp}/run-tickets-test.XXXXXX")"
export STATE_LOGIN=me
fails=0
case_is() {
    local label="$1" want="$2" got who
    shift 2
    {
        printf '[{"number":7,"comments":['
        local sep=""
        for body in "$@"; do
            who=me
            case "$body" in "OTHER:"*) who=stranger; body="${body#OTHER:}" ;; esac
            printf '%s{"author":{"login":"%s"},"body":%s}' "$sep" "$who" "$(printf '%s' "$body" | python3 -I -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"
            sep=","
        done
        printf ']}]'
    } > "$T/case.json"
    got="$(STATE_JSON="$T/case.json" bash ./state.sh docs/x | head -1)"
    if [ "$got" = "$want" ]; then echo "PASS  $label"; else echo "FAIL  $label: want \"$want\", got \"$got\""; fails=$((fails + 1)); fi
}
IMPL=$'TK-IMPL ready done-when=MET\nsummary'
R1C=$'TK-REVIEW round=1 verdict=CHANGES\n1. a finding'
R1A=$'TK-REVIEW round=1 verdict=APPROVE'
P1=$'TK-RESPONSE round=1\n1. fixed'
R2C=$'TK-REVIEW round=2 verdict=CHANGES\n1. still open'
R2A=$'TK-REVIEW round=2 verdict=APPROVE'
P2=$'TK-RESPONSE round=2'
R3C=$'TK-REVIEW round=3 verdict=CHANGES\n1. still open'
R3A=$'TK-REVIEW round=3 verdict=APPROVE'

echo '[]' > "$T/none.json"
got="$(STATE_JSON="$T/none.json" bash ./state.sh docs/x)"
if [ "$got" = "wait-impl" ]; then echo "PASS  no open PR: wait-impl, no pr line"; else echo "FAIL  no open PR: got \"$got\""; fails=$((fails + 1)); fi
case_is "PR with no marker: wait-impl" "wait-impl" "just a note"
case_is "implementer ready: review 1" "review 1" "$IMPL"
case_is "round 1 approve: resolved 1" "resolved 1" "$IMPL" "$R1A"
case_is "round 1 changes: respond 1" "respond 1" "$IMPL" "$R1C"
case_is "response 1 posted: review 2" "review 2" "$IMPL" "$R1C" "$P1"
case_is "round 2 approve: resolved 2" "resolved 2" "$IMPL" "$R1C" "$P1" "$R2A"
case_is "round 2 changes: respond 2" "respond 2" "$IMPL" "$R1C" "$P1" "$R2C"
case_is "response 2 posted: review 3" "review 3" "$IMPL" "$R1C" "$P1" "$R2C" "$P2"
case_is "round 3 approve: resolved 3" "resolved 3" "$IMPL" "$R1C" "$P1" "$R2C" "$P2" "$R3A"
case_is "round 3 changes: escalate" "escalate" "$IMPL" "$R1C" "$P1" "$R2C" "$P2" "$R3C"
case_is "round 3 changes then a response: still escalate" "escalate" "$IMPL" "$R1C" "$P1" "$R2C" "$P2" "$R3C" $'TK-RESPONSE round=3'
case_is "loop closed as resolved: done" "done resolved" "$IMPL" "$R1A" $'TK-LOOP resolved round=1'
case_is "loop closed as escalated: done" "done escalated" "$IMPL" "$R1C" "$P1" "$R2C" "$P2" "$R3C" $'TK-LOOP escalated'
case_is "a marker quoted inside a comment body does not count" "review 1" "$IMPL" $'I will post\nSL-REVIEW round=1 verdict=APPROVE'
case_is "a round 4 approve after round 3 changes: still escalate" "escalate" "$IMPL" "$R1C" "$P1" "$R2C" "$P2" "$R3C" $'TK-REVIEW round=4 verdict=APPROVE'
case_is "a second round 1 from a restarted reviewer is ignored" "review 2" "$IMPL" "$R1C" "$P1" "$R1A"
case_is "a response posted before its review does not count" "respond 2" "$IMPL" "$R1C" "$P1" "$P2" "$R2C"
case_is "a review before the implementer is ready does not count" "review 1" "$R1A" "$IMPL"
case_is "a round 2 with no response to round 1 does not count" "respond 1" "$IMPL" "$R1C" "$R2A"
case_is "an approve from another login is ignored" "review 1" "$IMPL" "OTHER:$R1A"
case_is "a loop close from another login is ignored" "respond 1" "$IMPL" "$R1C" $'OTHER:TK-LOOP resolved round=1'
case_is "blocked on the PR: blocked" "blocked" "$IMPL" $'TK-IMPL blocked\nwhich key store?'
case_is "blocked, then the owner unblocks: carries on" "review 1" "$IMPL" $'TK-IMPL blocked' $'TK-LOOP unblocked'
printf '%s\n' '{"comments":[{"author":{"login":"me"},"body":"TK-IMPL blocked\nmay I change the protocol?"}]}' > "$T/issue.json"
got="$(STATE_JSON="$T/none.json" STATE_ISSUE_JSON="$T/issue.json" bash ./state.sh docs/x 9)"
if [ "$got" = "blocked" ]; then echo "PASS  blocked on the issue before any PR: blocked"; else echo "FAIL  blocked on the issue: got \"$got\""; fails=$((fails + 1)); fi
echo 'not json' > "$T/bad.json"
rc=0
STATE_JSON="$T/bad.json" bash ./state.sh docs/x >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 3 ]; then echo "PASS  gh output that is not JSON: exit 3"; else echo "FAIL  not JSON: exit $rc"; fails=$((fails + 1)); fi
case_is "a malformed verdict does not count" "review 1" "$IMPL" $'TK-REVIEW round=1 verdict=LGTM'
got="$(STATE_JSON="$T/case.json" bash ./state.sh docs/x | sed -n 2p)"
if [ "$got" = "pr 7" ]; then echo "PASS  the second line names the PR"; else echo "FAIL  second line: got \"$got\""; fails=$((fails + 1)); fi
rc=0
STATE_JSON="$T/missing.json" bash ./state.sh docs/x >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 3 ]; then echo "PASS  unreadable input: exit 3"; else echo "FAIL  unreadable input: exit $rc"; fails=$((fails + 1)); fi
rc=0
bash ./state.sh >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then echo "PASS  no branch: exit 2"; else echo "FAIL  no branch: exit $rc"; fails=$((fails + 1)); fi
echo "failures: $fails"
[ "$fails" -eq 0 ]

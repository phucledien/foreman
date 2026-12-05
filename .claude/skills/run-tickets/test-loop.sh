#!/bin/bash
# test-loop.sh - loop.py against fake gh, git, xcrun, board.sh, agent.sh and pr-merge.sh
# and a fake clock (RUN_TICKETS_NOW). The real state.sh reads the fake comments. No
# network, no agents, no simulator.
#
#   bash .claude/skills/run-tickets/test-loop.sh
#
# Exit 0 when every case passes.
set -uo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
repo_scripts="$(cd "$src/../../../scripts" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/run-tickets-loop-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS  $1"; }
failc() { echo "FAIL  $1"; fails=$((fails + 1)); }
check() {
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then pass "$label"; else failc "$label"; fi
}

R="$T/repo" F="$T/fake" BIN="$T/bin"
mkdir -p "$R/.claude/skills/run-tickets" "$R/scripts" "$F/gh" "$BIN"
cp "$src/loop.py" "$src/state.sh" "$R/.claude/skills/run-tickets/"

cat >"$BIN/gh" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$FAKE/gh.calls"
[ "${1:-}" = api ] || exit 1
shift
path="" write=0
while [ $# -gt 0 ]; do
    case "$1" in
    -X | -f | -F) write=1; shift ;;
    -H | --jq) shift ;;
    -*) ;;
    *) [ -n "$path" ] || path=$1 ;;
    esac
    shift
done
key="$(printf '%s' "$path" | sed 's#^repos/{owner}/{repo}/##; s#[^A-Za-z0-9]#_#g')"
if [ -f "$FAKE/gh.fail.$key" ]; then echo "fake gh: refused $path" >&2; exit 1; fi
if [ -f "$FAKE/gh/$key" ]; then cat "$FAKE/gh/$key"; exit 0; fi
if [ "$write" -eq 1 ]; then echo '{}'; exit 0; fi
echo "fake gh: no fixture for $path" >&2
exit 1
EOF
cat >"$BIN/git" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$FAKE/git.calls"
case "$1 ${2-}" in
"rev-parse --verify") cat "$FAKE/git.head" 2>/dev/null ;;
"worktree remove") if [ -f "$FAKE/git.fail.worktree" ]; then echo "fatal: '$3' contains modified or untracked files, use --force to delete it" >&2; exit 128; fi ;;
esac
exit 0
EOF
cat >"$BIN/xcrun" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$FAKE/xcrun.calls"
EOF
cat >"$R/.claude/skills/run-tickets/agent.sh" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$FAKE/agent.calls"
case "$1" in
busy) exit "$(cat "$FAKE/busy" 2>/dev/null || echo 1)" ;;
start) echo "sim=$RUN_TICKETS_SIM" >>"$FAKE/agent.calls"; echo "fake:$3-$2" ;;
close) if [ -f "$FAKE/close.fail" ]; then echo "fake close: $2 is still there" >&2; exit 1; fi ;;
esac
exit 0
EOF
cat >"$R/scripts/board.sh" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$FAKE/board.calls"
if [ "${1:-list}" = list ]; then cat "$FAKE/board.list" 2>/dev/null || printf 'Ready (0)\n'; fi
if [ "${1:-}" = set ] && [ -f "$FAKE/board.fail.$2" ]; then exit 3; fi
if [ "${1:-}" = set ] && [ -f "$FAKE/board.off.$2" ] && { [ -f "$FAKE/gh.fail.users_your_login_projectsV2_1_items" ] || ! grep -qx "api -X POST users/your-login/projectsV2/1/items -f type=Issue -F id=9$2" "$FAKE/gh.calls" 2>/dev/null; }; then
    echo "board: issue #$2 is not on the board" >&2
    exit 2
fi
exit 0
EOF
cat >"$R/scripts/pr-merge.sh" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$FAKE/merge.calls"
cat "$FAKE/merge.out" >&2 2>/dev/null
rc="$(cat "$FAKE/merge.rc" 2>/dev/null || echo 1)"
if [ "$rc" = 0 ]; then cp "$FAKE/gh/pulls_7_merged" "$FAKE/gh/pulls_7"; fi
exit "$rc"
EOF
chmod +x "$BIN"/* "$R/scripts/"*.sh "$R/.claude/skills/run-tickets/agent.sh"

export FAKE="$F" PATH="$BIN:$PATH" RUN_TICKETS_STATE_DIR="$T/state" RUN_TICKETS_MERGE_SIM=none RUN_TICKETS_SIMS="Fake Phone"
unset RUN_TICKETS_NOW REX_SESSION TMUX BOARD_OWNER BOARD_NUMBER
S="$T/state"
HEAD_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
BUSY_LINE="pr-merge: refused #7: another pr-merge (pid 4242) is running the local checks in /tmp/pr-merge-local-checks; rerun when it ends"

serve() { printf '%s' "$2" >"$F/gh/$(printf '%s' "$1" | sed 's#[^A-Za-z0-9]#_#g')"; }
count() { local n; n="$(grep -c -- "$2" "$1" 2>/dev/null)"; echo "${n:-0}"; }

reset() {
    local body="${2:-Closes #41}"
    rm -rf "$S" "$F"/*.calls "$F/busy" "$F/close.fail" "$F/merge.out" "$F/merge.rc" "$F/gh" "$F"/board.* "$F"/gh.fail.* "$F"/git.head "$F"/git.fail.* "$R/.claude/worktrees"
    mkdir -p "$S" "$F/gh" "$R/.claude/worktrees/x"
    serve user '{"login":"owner"}'
    serve "pulls?state=open&head={owner}:feat/x" '[{"number":7}]'
    serve "issues/41/comments?per_page=100" '[]'
    serve "issues/7/comments?per_page=100" '[{"user":{"login":"owner"},"body":"TK-IMPL ready done-when=MET"},{"user":{"login":"owner"},"body":"TK-REVIEW round=1 verdict=APPROVE"}]'
    serve "pulls/7/files?per_page=100" "[{\"filename\":\"$1\"}]"
    serve "pulls/7" "{\"number\":7,\"merged\":false,\"head\":{\"sha\":\"$HEAD_A\"},\"body\":\"$body\"}"
    serve "pulls/7_merged" "{\"number\":7,\"merged\":true,\"head\":{\"sha\":\"$HEAD_A\"},\"body\":\"$body\"}"
    cat >"$S/loop-handles.json" <<JSON
{"feat/x": {"tid": "TK-99", "issue": 41, "impl": "fake:impl", "review": "fake:review", "acted": "review 1", "merge_tries": 0, "slot": 0}}
JSON
}
mark() {
    python3 -I - "$S/loop-handles.json" "$@" <<'PY'
import json, sys
h = json.load(open(sys.argv[1]))
h["feat/x"].update(merge_tries=1, refused_head=sys.argv[2])
if len(sys.argv) > 3:
    h["feat/x"]["refused_at"] = float(sys.argv[3])
json.dump(h, open(sys.argv[1], "w"))
PY
}
pass_at() { RUN_TICKETS_NOW="$1" python3 -I "$R/.claude/skills/run-tickets/loop.py" --once >>"$F/loop.out" 2>&1; }
sweep_at() { RUN_TICKETS_NOW="$1" python3 -I "$R/.claude/skills/run-tickets/loop.py" --sweep >>"$F/loop.out" 2>&1; }
hv() { python3 -I -c 'import json,sys; t=json.load(open(sys.argv[1])).get("feat/x"); print("gone" if t is None else t.get(sys.argv[2], ""))' "$S/loop-handles.json" "$1"; }
merges() { count "$F/merge.calls" ' 7$'; }
closes() { count "$F/agent.calls" '^close '; }

T0=1800000000

check "the matched not-on-the-board text is what scripts/board.sh prints" grep -q 'is not on the board' "$repo_scripts/board.sh"
check "the matched busy text is what scripts/pr-merge.sh prints" grep -q 'another pr-merge (pid' "$repo_scripts/pr-merge.sh"

reset src/a.swift
echo "$BUSY_LINE" >"$F/merge.out"
pass_at "$T0"
check "busy: logged as merge waits" grep -q "merge waits TK-99 pr 7: another pr-merge" "$S/loop.log"
check "busy: the waits line names the pid that holds the checks" grep -qF "merge waits TK-99 pr 7: another pr-merge (pid 4242) holds the checks" "$S/loop.log"
check "busy: no merge refused line" bash -c "! grep -q 'merge refused' '$S/loop.log'"
check "busy: no try counted" [ "$(hv merge_tries)" = 0 ]
check "busy: nothing sent to the implementer" [ "$(count "$F/agent.calls" '^tell')" = 0 ]
pass_at "$((T0 + 240))"
check "busy: tried again on the next pass" [ "$(merges)" = 2 ]

reset src/a.swift
echo "pr-merge: GitHub rate limit: every merge call for #7 was refused and the PR is not merged; rerun in a few minutes" >"$F/merge.out"
echo 4 >"$F/merge.rc"
pass_at "$T0"
check "rate limit (exit 4): logged as merge waits" grep -q "merge waits TK-99 pr 7: GitHub rate limit" "$S/loop.log"
check "rate limit (exit 4): no try counted" [ "$(hv merge_tries)" = 0 ]

reset src/a.swift
echo "pr-merge: refused #7: the local checks failed (bash scripts/check.sh --all, exit 1); fix the first FAIL above, push, rerun" >"$F/merge.out"
pass_at "$T0"
check "refusal: logged as merge refused with the reason" grep -q "merge refused TK-99 pr 7 (try 1): pr-merge: refused #7: the local checks failed" "$S/loop.log"
check "refusal: one try counted" [ "$(hv merge_tries)" = 1 ]
check "refusal: the implementer is told the reason" grep -q "^tell fake:impl .*the local checks failed" "$F/agent.calls"
pass_at "$((T0 + 240))"
pass_at "$((T0 + 1799))"
check "refusal: the same head is not retried inside 30 minutes" [ "$(merges)" = 1 ]
pass_at "$((T0 + 1801))"
check "refusal: retried after 30 minutes with no new commit" [ "$(merges)" = 2 ]
check "refusal: the implementer is told the same reason only once" [ "$(count "$F/agent.calls" '^tell')" = 1 ]
check "refusal: no need-human after 2 tries" bash -c "! grep -q 'need-human' '$F/gh.calls'"
pass_at "$((T0 + 3602))"
check "three refusals: NEED HUMAN logged" grep -q "NEED HUMAN TK-99 pr 7: merge refused 3 times" "$S/loop.log"
check "three refusals: need-human on the PR" grep -qF "issues/7/labels -f labels[]=need-human" "$F/gh.calls"
check "three refusals: need-human on the issue" grep -qF "issues/41/labels -f labels[]=need-human" "$F/gh.calls"
check "three refusals: the ticket moves to Need human" grep -qx "set 41 Need human" "$F/board.calls"
check "three refusals: the branch stays saved, marked owner" bash -c "[ -n '$(hv owner)' ] && [ '$(hv tid)' = TK-99 ]"
check "need human after three refusals: no agent is closed" [ "$(closes)" = 0 ]

reset src/a.swift
echo "pr-merge: refused #7: the local checks failed (bash scripts/check.sh --all, exit 1); fix the first FAIL above, push, rerun" >"$F/merge.out"
pass_at "$T0"
serve "pulls/7" "{\"number\":7,\"merged\":false,\"head\":{\"sha\":\"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\"},\"body\":\"Closes #41\"}"
pass_at "$((T0 + 240))"
check "refusal: a new head is tried at once" [ "$(merges)" = 2 ]
check "refusal: a new head refused for the same reason is told again" [ "$(count "$F/agent.calls" '^tell')" = 2 ]

reset src/a.swift
mark "$HEAD_A" "$((T0 - 1801))"
echo "pr-merge: refused #7: merge conflicts with the base branch" >"$F/merge.out"
pass_at "$T0"
check "restart: a refusal saved 30 minutes ago does not block the first try" [ "$(merges)" = 1 ]
check "restart: the saved try count carries on" [ "$(hv merge_tries)" = 2 ]

reset src/a.swift
mark "$HEAD_A" "$((T0 - 600))"
pass_at "$T0"
check "restart: a refusal saved 10 minutes ago still holds the same head" [ "$(merges)" = 0 ]

reset src/a.swift
mark "$HEAD_A"
pass_at "$T0"
check "restart: a saved mark with no refusal time does not block a try" [ "$(merges)" = 1 ]

for p in docs/specs/SPEC-001-x.md scripts/board.sh .github/workflows/ci.yml .githooks/pre-push AGENTS.md .claude/settings.json; do
    reset "$p"
    echo 0 >"$F/merge.rc"
    pass_at "$T0"
    check "owner path $p: never merged" [ "$(merges)" = 0 ]
    check "owner path $p: OWNER MERGE logged" grep -qF "OWNER MERGE TK-99 pr 7 ($p)" "$S/loop.log"
    check "owner path $p: no agent is closed" [ "$(closes)" = 0 ]
done

reset docs/specs/SPEC-001-x.md
printf 'Ready (1)\n  #50  TK-50 Add the thing to the deck\n' >"$F/board.list"
serve issues/50 '{"labels":[{"name":"type:chore"}]}'
RUN_TICKETS_MAX_ACTIVE=1 pass_at "$T0"
check "handed to the owner: the branch stays saved, marked owner" [ -n "$(hv owner)" ]
RUN_TICKETS_MAX_ACTIVE=1 pass_at "$((T0 + 240))"
check "handed to the owner: a read that fails closes no agent" [ "$(closes)" = 0 ]
check "handed to the owner: the ticket takes no slot, the next Ready ticket starts" grep -qx "start impl TK-50 50 chore/add-thing-deck implementer" "$F/agent.calls"
check "handed to the owner: the driver does not act on the ticket again" [ "$(count "$S/loop.log" 'OWNER MERGE TK-99')" = 1 ]
rm -f "$F/board.list"
serve issues/41 '{"state":"open"}'
serve "pulls?state=all&head={owner}:feat/x" '[{"number":7,"state":"open"}]'
pass_at "$((T0 + 480))"
check "handed to the owner: no agent is closed while the PR is open" bash -c "[ '$(closes)' = 0 ] && [ -n '$(hv owner)' ]"
serve "pulls?state=all&head={owner}:feat/x" '[{"number":7,"state":"closed"}]'
RUN_TICKETS_KEEP_TABS=1 pass_at "$((T0 + 720))"
check "handed to the owner: RUN_TICKETS_KEEP_TABS=1 closes no agent after the owner's merge" [ "$(closes)" = 0 ]
pass_at "$((T0 + 960))"
check "handed to the owner: both of its agents are closed once the PR is merged or closed" bash -c "grep -qx 'close fake:impl' '$F/agent.calls' && grep -qx 'close fake:review' '$F/agent.calls'"
check "handed to the owner: the closed line is logged and the branch leaves loop-handles.json" bash -c "grep -q 'closed TK-99 tabs' '$S/loop.log' && [ '$(hv tid)' = gone ]"

reset src/a.swift
serve "issues/7/comments?per_page=100" '[{"user":{"login":"owner"},"body":"TK-IMPL ready done-when=MET"},{"user":{"login":"owner"},"body":"TK-REVIEW round=1 verdict=CHANGES"},{"user":{"login":"owner"},"body":"TK-RESPONSE round=1"},{"user":{"login":"owner"},"body":"TK-REVIEW round=2 verdict=CHANGES"},{"user":{"login":"owner"},"body":"TK-RESPONSE round=2"},{"user":{"login":"owner"},"body":"TK-REVIEW round=3 verdict=CHANGES"}]'
pass_at "$T0"
serve issues/41 '{"state":"open"}'
serve "pulls?state=all&head={owner}:feat/x" '[{"number":7,"state":"closed"},{"number":8,"state":"open"}]'
sweep_at "$((T0 + 240))"
check "--sweep: a ticket in Need human with one PR still open keeps its agents" [ "$(closes)" = 0 ]
serve issues/41 '{"state":"closed"}'
: >"$F/board.calls"
: >"$F/merge.calls"
sweep_at "$((T0 + 480))"
check "--sweep: a ticket in Need human is closed once its issue is closed" bash -c "[ \"\$(grep -c '^close ' '$F/agent.calls')\" = 2 ] && grep -q 'closed TK-99 tabs' '$S/loop.log' && [ '$(hv tid)' = gone ]"
check "--sweep runs no pass: the board is not read and nothing is merged" bash -c "[ ! -s '$F/board.calls' ] && [ ! -s '$F/merge.calls' ]"

reset src/a.swift
serve "pulls?state=open&head={owner}:feat/x" '[]'
serve issues/41 '{"state":"open"}'
serve "pulls?state=all&head={owner}:feat/x" '[{"number":7,"state":"closed"}]'
python3 -I -c 'import json,sys; h=json.load(open(sys.argv[1])); h["feat/x"]["acted"]="wait-impl"; json.dump(h,open(sys.argv[1],"w"))' "$S/loop-handles.json"
pass_at "$T0"
check "a ticket that never showed a PR is not closed for an old closed PR on its branch" bash -c "[ '$(closes)' = 0 ] && [ '$(hv tid)' = TK-99 ]"
python3 -I -c 'import json,sys; h=json.load(open(sys.argv[1])); h["feat/x"]["acted"]="review 1"; json.dump(h,open(sys.argv[1],"w"))' "$S/loop-handles.json"
pass_at "$((T0 + 240))"
check "a PR merged by hand in review: ENDED logged, both agents closed, the branch leaves" bash -c "grep -q 'ENDED TK-99: its PR was merged or closed outside the loop' '$S/loop.log' && [ \"\$(grep -c '^close ' '$F/agent.calls')\" = 2 ] && [ '$(hv tid)' = gone ]"
check "a PR merged by hand in review: nothing is merged again" [ "$(merges)" = 0 ]

reset src/a.swift
echo 0 >"$F/merge.rc"
pass_at "$T0"
check "a plain approved PR is merged" grep -q "MERGED TK-99 pr 7" "$S/loop.log"
check "a merged PR that says Closes opens no follow-up" bash -c "! grep -q FOLLOW-UP '$S/loop.log'"
check "merged: the implementer and the reviewer are closed" bash -c "grep -qx 'close fake:impl' '$F/agent.calls' && grep -qx 'close fake:review' '$F/agent.calls' && [ \"\$(grep -c '^close ' '$F/agent.calls')\" = 2 ]"
check "merged: one closed line, after MERGED" bash -c "[ \"\$(grep -c 'closed TK-99 tabs' '$S/loop.log')\" = 1 ] && awk '/MERGED TK-99/ { m = NR } /closed TK-99 tabs$/ { c = NR } END { exit !(m && c > m) }' '$S/loop.log'"
check "merged: the closed branch leaves loop-handles.json" [ "$(hv tid)" = gone ]

reset src/a.swift "Refs #41"
echo 0 >"$F/merge.rc"
serve issues '{"number":500}'
serve issues/41 '{"body":"SPEC-009"}'
pass_at "$T0"
check "a merged Refs PR opens its follow-up" grep -q "FOLLOW-UP TK-99: TK-99 #41 closed, follow-up #500" "$S/loop.log"
check "the follow-up moves to Need human, the ticket to Done" bash -c "grep -qx 'set 500 Need human --fresh' '$F/board.calls' && grep -qx 'set 41 Done' '$F/board.calls'"
check "a merged Refs PR: the agents are closed after the follow-up is made" bash -c "[ \"\$(grep -c '^close ' '$F/agent.calls')\" = 2 ] && awk '/FOLLOW-UP TK-99/ { f = NR } /closed TK-99 tabs$/ { c = NR } END { exit !(f && c > f) }' '$S/loop.log'"

reset src/a.swift "Refs #41"
echo 0 >"$F/merge.rc"
serve issues/41 '{"body":"SPEC-009"}'
touch "$F/gh.fail.issues"
pass_at "$T0"
check "a follow-up that cannot be made is logged" grep -q "FOLLOW-UP TK-99: could not open the follow-up issue" "$S/loop.log"
check "a follow-up that cannot be made: no agent is closed, the ticket is still open" bash -c "[ \"\$(grep -c '^close ' '$F/agent.calls')\" = 0 ] && grep -q 'kept TK-99 tabs: the follow-up issue was not made' '$S/loop.log' && ! grep -q 'closed TK-99 tabs' '$S/loop.log'"
check "a follow-up that cannot be made: the branch stays saved, marked owner, not merged" bash -c "[ -n '$(hv owner)' ] && [ -z '$(hv merged)' ]"
serve "pulls?state=all&head={owner}:feat/x" '[{"number":7,"state":"closed"}]'
pass_at "$((T0 + 240))"
check "a follow-up that cannot be made: the merged PR alone closes no agent" [ "$(closes)" = 0 ]
serve issues/41 '{"body":"SPEC-009","state":"closed"}'
pass_at "$((T0 + 480))"
check "a follow-up that cannot be made: the agents are closed once the issue is closed" bash -c "[ \"\$(grep -c '^close ' '$F/agent.calls')\" = 2 ] && grep -q 'closed TK-99 tabs' '$S/loop.log'"

reset src/a.swift
echo 0 >"$F/merge.rc"
RUN_TICKETS_KEEP_TABS=1 pass_at "$T0"
check "RUN_TICKETS_KEEP_TABS=1: merged" grep -q "MERGED TK-99 pr 7" "$S/loop.log"
check "RUN_TICKETS_KEEP_TABS=1: no agent is closed" [ "$(closes)" = 0 ]
check "RUN_TICKETS_KEEP_TABS=1: no closed line" bash -c "! grep -q 'closed TK-99' '$S/loop.log'"
check "RUN_TICKETS_KEEP_TABS=1: the branch stays saved, marked merged" bash -c "[ \"\$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[\"feat/x\"][\"merged\"])' '$S/loop-handles.json')\" = '$T0.0' ]"
RUN_TICKETS_KEEP_TABS=1 pass_at "$((T0 + 240))"
check "RUN_TICKETS_KEEP_TABS=1: a restart closes nothing and merges nothing again" bash -c "[ \"\$(grep -c '^close ' '$F/agent.calls')\" = 0 ] && [ \"\$(grep -c ' 7\$' '$F/merge.calls')\" = 1 ]"
pass_at "$((T0 + 480))"
check "start: the agents of a branch an earlier run merged are closed" bash -c "grep -qx 'close fake:impl' '$F/agent.calls' && grep -qx 'close fake:review' '$F/agent.calls' && grep -q 'closed TK-99 tabs' '$S/loop.log'"
check "start: that branch leaves loop-handles.json, nothing is merged again" bash -c "[ \"\$(python3 -I -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' '$S/loop-handles.json')\" = 0 ] && [ \"\$(grep -c ' 7\$' '$F/merge.calls')\" = 1 ]"

reset src/a.swift
echo 0 >"$F/merge.rc"
touch "$F/close.fail"
printf 'Ready (1)\n  #50  TK-50 Add the thing to the deck\n' >"$F/board.list"
serve issues/50 '{"labels":[{"name":"type:chore"}]}'
pass_at "$T0"
check "a failing close is logged" grep -q "close failed TK-99 impl fake:impl: fake close: fake:impl is still there" "$S/loop.log"
check "a failing close: the other agent is still closed" grep -qx "close fake:review" "$F/agent.calls"
check "a failing close: no closed line" bash -c "! grep -q 'closed TK-99 tabs' '$S/loop.log'"
check "a failing close does not stop the pass: the next Ready ticket starts" grep -qx "start impl TK-50 50 chore/add-thing-deck implementer" "$F/agent.calls"
check "a failing close: the branch stays saved, marked merged" bash -c "python3 -I -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))[\"feat/x\"].get(\"merged\") else 1)' '$S/loop-handles.json'"
rm -f "$F/close.fail"
pass_at "$((T0 + 240))"
check "a failing close is tried again on the next start" bash -c "grep -q 'closed TK-99 tabs' '$S/loop.log' && [ \"\$(python3 -I -c 'import json,sys; print(\"feat/x\" in json.load(open(sys.argv[1])))' '$S/loop-handles.json')\" = False ]"

reset src/a.swift
serve "issues/7/comments?per_page=100" '[{"user":{"login":"owner"},"body":"TK-IMPL ready done-when=MET"},{"user":{"login":"owner"},"body":"TK-REVIEW round=1 verdict=CHANGES"},{"user":{"login":"owner"},"body":"TK-RESPONSE round=1"},{"user":{"login":"owner"},"body":"TK-REVIEW round=2 verdict=CHANGES"},{"user":{"login":"owner"},"body":"TK-RESPONSE round=2"},{"user":{"login":"owner"},"body":"TK-REVIEW round=3 verdict=CHANGES"}]'
pass_at "$T0"
check "need human after round 3: NEED HUMAN logged" grep -q "NEED HUMAN TK-99 pr 7: escalate" "$S/loop.log"
check "need human after round 3: no agent is closed" [ "$(closes)" = 0 ]

reset src/a.swift
serve "issues/7/comments?per_page=100" '[{"user":{"login":"owner"},"body":"TK-IMPL ready done-when=MET"},{"user":{"login":"owner"},"body":"TK-REVIEW round=1 verdict=CHANGES"}]'
pass_at "$T0"
pass_at "$((T0 + 240))"
check "a ticket still in review: no agent is closed" bash -c "[ \"\$(grep -c '^close ' '$F/agent.calls')\" = 0 ] && grep -q '^tell fake:impl Review round 1' '$F/agent.calls'"

reset src/a.swift "Refs #41"
echo 0 >"$F/merge.rc"
serve issues '{"number":500}'
serve issues/41 '{"body":"SPEC-009"}'
touch "$F/board.fail.500"
pass_at "$T0"
check "a follow-up the board will not take is tried 3 times" [ "$(count "$F/board.calls" '^set 500 Need human')" = 3 ]
check "a follow-up the board will not take logs NEED HUMAN" grep -q "NEED HUMAN TK-99: follow-up #500 is not in Need human" "$S/loop.log"
check "a follow-up the board will not take is not added to the project" [ "$(count "$F/gh.calls" 'projectsV2')" = 0 ]

reset src/a.swift "Refs #41"
echo 0 >"$F/merge.rc"
serve issues '{"number":500,"id":9500}'
serve issues/41 '{"body":"SPEC-009"}'
touch "$F/board.off.500"
pass_at "$T0"
check "a follow-up not on the board is added to the project once" [ "$(count "$F/gh.calls" '^api -X POST users/your-login/projectsV2/1/items -f type=Issue -F id=9500$')" = 1 ]
check "a follow-up not on the board is moved again after the add" [ "$(count "$F/board.calls" '^set 500 Need human --fresh$')" = 2 ]
check "a follow-up added to the board logs no NEED HUMAN" bash -c "! grep -q 'NEED HUMAN' '$S/loop.log'"
check "a follow-up added to the board ends moved" bash -c "grep -q 'FOLLOW-UP TK-99: TK-99 #41 closed, follow-up #500$' '$S/loop.log'"

reset src/a.swift "Refs #41"
echo 0 >"$F/merge.rc"
serve issues '{"number":500,"id":9500}'
serve issues/41 '{"body":"SPEC-009"}'
touch "$F/board.off.500" "$F/gh.fail.users_your_login_projectsV2_1_items"
pass_at "$T0"
check "a follow-up that cannot be added is added only once" [ "$(count "$F/gh.calls" 'projectsV2')" = 1 ]
check "a follow-up that cannot be added is still tried 3 times" [ "$(count "$F/board.calls" '^set 500 Need human')" = 3 ]
check "a follow-up that cannot be added logs NEED HUMAN" grep -q "NEED HUMAN TK-99: follow-up #500 is not in Need human" "$S/loop.log"

reset src/a.swift
echo '{}' >"$S/loop-handles.json"
printf 'Ready (2)\n  #50  TK-50 Add the thing to the deck\n  #51  TK-51 Fix the other part [SPEC-002]\n' >"$F/board.list"
serve issues/50 '{"labels":[{"name":"type:chore"}]}'
serve issues/51 '{"labels":[{"name":"type:fix"}]}'
RUN_TICKETS_SIMS="Sim A,Sim B" pass_at "$T0"
check "start: a Ready ticket gets its branch from its type label and title" grep -qx "start impl TK-50 50 chore/add-thing-deck implementer" "$F/agent.calls"
check "start: the ticket moves to In progress" grep -qx "set 50 In progress" "$F/board.calls"
check "start: each slot gets its own simulator from RUN_TICKETS_SIMS" bash -c "grep -qx 'sim=Sim A' '$F/agent.calls' && grep -qx 'sim=Sim B' '$F/agent.calls'"
check "start: RUN_TICKETS_MAX_ACTIVE (3) lets both start" [ "$(count "$F/agent.calls" '^start impl')" = 2 ]
check "start: the handles are saved for a restart" bash -c "grep -q 'fake:TK-50-impl' '$S/loop-handles.json' && grep -q 'fix/fix-other-part' '$S/loop-handles.json'"

reset src/a.swift
printf 'Ready (1)\n  #50  TK-50 Add the thing to the deck\n' >"$F/board.list"
serve issues/50 '{"labels":[{"name":"type:chore"}]}'
echo 0 >"$F/busy"
RUN_TICKETS_MAX_ACTIVE=1 pass_at "$T0"
check "start: RUN_TICKETS_MAX_ACTIVE=1 with one branch in flight starts nothing" [ "$(count "$F/agent.calls" '^start impl')" = 0 ]
RUN_TICKETS_MAX_ACTIVE=2 pass_at "$T0"
check "start: RUN_TICKETS_MAX_ACTIVE=2 starts the next one" [ "$(count "$F/agent.calls" '^start impl')" = 1 ]

reset src/a.swift
echo 0 >"$F/busy"
pass_at "$T0"
pass_at "$((T0 + 44 * 60))"
check "stall: none at 44 minutes" [ "$(count "$S/loop.log" STALL)" = 0 ]
pass_at "$((T0 + 46 * 60))"
check "stall: one STALL line at 46 minutes" [ "$(count "$S/loop.log" "STALL TK-99 pr 7: approved 46 min ago")" = 1 ]
pass_at "$((T0 + 60 * 60))"
check "stall: still one at 60 minutes" [ "$(count "$S/loop.log" STALL)" = 1 ]
pass_at "$((T0 + 92 * 60))"
check "stall: a second one 45 minutes after the first" [ "$(count "$S/loop.log" STALL)" = 2 ]
check "stall: nothing merged under a busy implementer" [ "$(merges)" = 0 ]
check "stall: no agent is closed while the ticket is open" [ "$(closes)" = 0 ]

MERGED_PR="[{\"number\":7,\"state\":\"closed\",\"merged_at\":\"2030-01-01T00:00:00Z\",\"head\":{\"sha\":\"$HEAD_A\"}}]"
gits() { count "$F/git.calls" "$1"; }
owner_merged() {
    reset docs/specs/SPEC-001-x.md
    pass_at "$T0"
    serve issues/41 '{"state":"open"}'
    serve "pulls?state=all&head={owner}:feat/x" "$1"
}

owner_merged "$MERGED_PR"
echo "$HEAD_A" >"$F/git.head"
pass_at "$((T0 + 240))"
check "owner merged it: the worktree is removed, without --force" bash -c "grep -qx 'worktree remove .claude/worktrees/x' '$F/git.calls' && ! grep -q -- '--force' '$F/git.calls'"
check "owner merged it: the local branch at the merged head is deleted" grep -qx "branch -D feat/x" "$F/git.calls"
check "owner merged it: logged, after the agents are closed" bash -c "awk '/closed TK-99 tabs$/ { c = NR } /removed TK-99 worktree and branch feat\/x$/ { r = NR } END { exit !(c && r > c) }' '$S/loop.log'"

owner_merged '[{"number":7,"state":"closed","merged_at":null,"head":{"sha":"'"$HEAD_A"'"}}]'
echo "$HEAD_A" >"$F/git.head"
pass_at "$((T0 + 240))"
check "owner closed it unmerged: the agents are closed, the worktree and branch are left" bash -c "[ '$(closes)' = 2 ] && [ '$(gits '^worktree remove')' = 0 ] && [ '$(gits '^branch -D')' = 0 ]"

owner_merged "$MERGED_PR"
echo cccccccccccccccccccccccccccccccccccccccc >"$F/git.head"
pass_at "$((T0 + 240))"
check "owner merged it, the local branch has other commits: the branch is kept and logged" bash -c "[ '$(gits '^worktree remove')' = 1 ] && [ '$(gits '^branch -D')' = 0 ] && grep -q 'removed TK-99 worktree; kept branch feat/x, which is not at the merged head' '$S/loop.log'"

owner_merged "$MERGED_PR"
echo "$HEAD_A" >"$F/git.head"
touch "$F/git.fail.worktree"
pass_at "$((T0 + 240))"
check "owner merged it, the worktree has changes: kept and logged, the branch too" bash -c "grep -q 'kept TK-99 worktree .claude/worktrees/x: fatal' '$S/loop.log' && [ '$(gits '^branch -D')' = 0 ]"

owner_merged "$MERGED_PR"
echo "$HEAD_A" >"$F/git.head"
touch "$F/close.fail"
pass_at "$((T0 + 240))"
check "owner merged it, a close fails: the worktree stays while an agent may still be in it" [ "$(gits '^worktree remove')" = 0 ]

owner_merged "$MERGED_PR"
echo "$HEAD_A" >"$F/git.head"
RUN_TICKETS_KEEP_TABS=1 pass_at "$((T0 + 240))"
check "owner merged it, RUN_TICKETS_KEEP_TABS=1: the worktree stays" [ "$(gits '^worktree remove')" = 0 ]

owner_merged "$MERGED_PR"
rm -rf "$R/.claude/worktrees/x"
pass_at "$((T0 + 240))"
check "owner merged it, the worktree is already gone: no remove call, no branch to delete" bash -c "[ '$(gits '^worktree remove')' = 0 ] && [ '$(gits '^branch -D')' = 0 ] && grep -q 'removed TK-99 worktree$' '$S/loop.log'"

reset src/a.swift
serve "pulls?state=open&head={owner}:feat/x" '[]'
serve issues/41 '{"state":"open"}'
serve "pulls?state=all&head={owner}:feat/x" "$MERGED_PR"
echo "$HEAD_A" >"$F/git.head"
pass_at "$T0"
check "a PR merged by hand in review: its worktree and branch are removed too" bash -c "grep -q 'ENDED TK-99' '$S/loop.log' && grep -qx 'worktree remove .claude/worktrees/x' '$F/git.calls' && grep -qx 'branch -D feat/x' '$F/git.calls'"

hold() {
    python3 -I - "$S/loop-handles.json" "$@" <<'PY'
import json, sys
h = json.load(open(sys.argv[1]))
h["feat/x"]["touches"] = sys.argv[2].split()
if len(sys.argv) > 3:
    h["feat/x"]["owner"] = 1.0
json.dump(h, open(sys.argv[1], "w"))
PY
}
ready2() {
    printf 'Ready (2)\n  #50  TK-50 Add the thing to the deck\n  #51  TK-51 Fix the other part\n' >"$F/board.list"
    serve issues/50 "{\"labels\":[{\"name\":\"type:chore\"}],\"body\":\"### Goal\\n\\nx\\n\\n### Touches\\n\\n$1\\n\\n### Notes\\n\\nsee docs/other.md\"}"
    serve issues/51 "{\"labels\":[{\"name\":\"type:fix\"}],\"body\":\"### Touches\\n\\n$2\"}"
}
started() { count "$F/agent.calls" "^start impl $1 "; }

reset src/a.swift
echo 0 >"$F/busy"
hold "src/app/"
ready2 '`src/app/login.swift`' 'docs/a.md, scripts/x.sh'
pass_at "$T0"
check "overlap: a Ready ticket that touches a path of a ticket in flight is not started" [ "$(started TK-50)" = 0 ]
check "overlap: the WAIT line names the path and the ticket in the way" grep -q "WAIT TK-50: it touches src/app/login.swift, and so does TK-99, which is still open" "$S/loop.log"
check "overlap: a ticket with other paths starts in the same pass" [ "$(started TK-51)" = 1 ]
check "overlap: the started ticket's paths are saved for a restart" bash -c "python3 -I -c 'import json,sys; h=json.load(open(sys.argv[1])); sys.exit(0 if h[\"fix/fix-other-part\"][\"touches\"] == [\"docs/a.md\", \"scripts/x.sh\"] else 1)' '$S/loop-handles.json'"
check "overlap: the waiting ticket is not moved on the board" bash -c "! grep -qx 'set 50 In progress' '$F/board.calls'"

reset src/a.swift
echo 0 >"$F/busy"
hold "src/app/"
ready2 'src/app/login.swift' 'docs/a.md'
printf 'import os, sys\nsys.path.insert(0, sys.argv[1])\nos.environ["RUN_TICKETS_NOW"] = sys.argv[2]\nimport loop\nh = loop.load()\nrun = {"finished": {}, "owner_stops": 0, "tried": set(), "waits": set()}\nloop.one_pass(h, run)\nloop.one_pass(h, run)\n' >"$T/twice.py"
python3 "$T/twice.py" "$R/.claude/skills/run-tickets" "$T0" >>"$F/loop.out" 2>&1
check "overlap: two passes of one driver log WAIT once" [ "$(count "$S/loop.log" 'WAIT TK-50')" = 1 ]
check "overlap: the ticket is read again on each pass, not given up" [ "$(count "$F/gh.calls" 'issues/50$')" = 2 ]

reset docs/specs/SPEC-001-x.md
hold "src/app/" owner
ready2 'src/app/login.swift' 'docs/a.md'
pass_at "$T0"
check "overlap: a ticket waiting for the owner still holds its paths" bash -c "[ '$(started TK-50)' = 0 ] && grep -q 'WAIT TK-50' '$S/loop.log'"

reset src/a.swift
echo '{}' >"$S/loop-handles.json"
ready2 'src/app/login.swift' 'src/app/'
pass_at "$T0"
check "overlap: two Ready tickets that touch the same path, the lower number starts and the other waits" bash -c "[ '$(started TK-50)' = 1 ] && [ '$(started TK-51)' = 0 ] && grep -q 'WAIT TK-51: it touches src/app/, and so does TK-50' '$S/loop.log'"
echo '{}' >"$S/loop-handles.json"
printf 'Ready (1)\n  #51  TK-51 Fix the other part\n' >"$F/board.list"
pass_at "$((T0 + 240))"
check "overlap: once the ticket in the way is gone, the waiting one starts" [ "$(started TK-51)" = 1 ]

reset src/a.swift
echo 0 >"$F/busy"
hold "src/app/"
ready2 'src/ap/x.swift src/application/' '_No response_'
pass_at "$T0"
check "overlap: a name that only starts the same is another path" [ "$(started TK-50)" = 1 ]
check "overlap: a ticket with no paths listed starts as before" [ "$(started TK-51)" = 1 ]

reset src/a.swift
echo 0 >"$F/busy"
ready2 'src/app/login.swift' 'none'
pass_at "$T0"
check "overlap: a ticket in flight with no paths saved blocks nothing" bash -c "[ '$(started TK-50)' = 1 ] && [ '$(started TK-51)' = 1 ] && ! grep -q WAIT '$S/loop.log'"

reset src/a.swift
echo 0 >"$F/busy"
printf 'Ready (1)\n  #50  TK-50 Add the thing to the deck\n' >"$F/board.list"
pass_at "$T0"
check "start: a ticket whose issue cannot be read is not started on this pass" [ "$(started TK-50)" = 0 ]

reset src/a.swift
echo 0 >"$F/busy"
hold "src/app/"
printf 'Ready (1)\n  #50  TK-50 Add the thing to the deck\n' >"$F/board.list"
serve issues/50 '{"labels":[],"body":"### Goal\r\n\r\nx\r\n\r\n### Touches\r\n\r\nsrc/app/login.swift\r\n\r\n### Notes\r\n\r\nnone"}'
pass_at "$T0"
check "overlap: an issue body with CRLF line ends is read the same" bash -c "[ '$(started TK-50)' = 0 ] && grep -q 'WAIT TK-50: it touches src/app/login.swift' '$S/loop.log'"

REALGIT="$(PATH="${PATH#"$BIN":}" command -v git)"
G="$T/real"
mkdir -p "$G/.claude/skills/run-tickets" "$T/realbin" "$T/realstate"
ln -s "$REALGIT" "$T/realbin/git"
cp "$src/loop.py" "$G/.claude/skills/run-tickets/"
rg() { GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null "$REALGIT" -C "$G" "$@"; }
rg init -q
rg symbolic-ref HEAD refs/heads/main
rg config user.name loop-test
rg config user.email loop-test@example.invalid
rg config commit.gpgsign false
printf 'x\n' >"$G/a.txt"
rg add a.txt
rg commit -q -m base
for b in clean dirty ahead; do rg worktree add -q ".claude/worktrees/$b" -b "feat/$b"; done
printf 'left\n' >"$G/.claude/worktrees/dirty/untracked.txt"
printf 'more\n' >>"$G/.claude/worktrees/ahead/a.txt"
"$REALGIT" -C "$G/.claude/worktrees/ahead" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -am "local only"
BASE_SHA="$(rg rev-parse main)"
printf 'import sys\nsys.path.insert(0, sys.argv[1])\nimport loop\nfor b in ("clean", "dirty", "ahead"):\n    loop.tidy("feat/" + b, "TK-" + b, "merged:" + sys.argv[2])\nloop.tidy("feat/clean2", "TK-none", "closed")\n' >"$T/tidy.py"
PATH="$T/realbin:${PATH#"$BIN":}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null RUN_TICKETS_STATE_DIR="$T/realstate" python3 "$T/tidy.py" "$G/.claude/skills/run-tickets" "$BASE_SHA" >>"$F/loop.out" 2>&1
check "real git: a clean worktree at the merged head is removed with its branch" bash -c "[ ! -d '$G/.claude/worktrees/clean' ] && ! '$REALGIT' -C '$G' rev-parse --verify --quiet refs/heads/feat/clean"
check "real git: a worktree with an untracked file is kept, with its branch, and logged" bash -c "[ -f '$G/.claude/worktrees/dirty/untracked.txt' ] && '$REALGIT' -C '$G' rev-parse --verify --quiet refs/heads/feat/dirty && grep -q 'kept TK-dirty worktree' '$T/realstate/loop.log'"
check "real git: a branch with a commit that was never merged is kept after its worktree goes" bash -c "[ ! -d '$G/.claude/worktrees/ahead' ] && '$REALGIT' -C '$G' rev-parse --verify --quiet refs/heads/feat/ahead && grep -q 'removed TK-ahead worktree; kept branch feat/ahead' '$T/realstate/loop.log'"

mkdir -p "$T/tmp"
(unset RUN_TICKETS_STATE_DIR; TMPDIR="$T/tmp" python3 -I "$R/.claude/skills/run-tickets/loop.py" --once >/dev/null 2>&1)
check "with no RUN_TICKETS_STATE_DIR the files go under ${TMPDIR}/ticket-loop" [ -d "$T/tmp/ticket-loop" ]
check "no working file is written inside the repo" bash -c "[ -z \"\$(find '$R' -name 'loop-handles.json' -o -name 'loop.log' -o -name 'state-pr.json' | head -1)\" ]"

check "every gh call went to the fake REST api" bash -c "! grep -v '^api ' '$F/gh.calls'"
check "loop.py starts with no Python warning" bash -c "[ -z \"\$(python3 -I -W error '$R/.claude/skills/run-tickets/loop.py' --help 2>&1 >/dev/null)\" ] && python3 -I -W error '$R/.claude/skills/run-tickets/loop.py' --help >/dev/null"
check "--help shows the default state folder with no stray backslash" bash -c "python3 -I '$R/.claude/skills/run-tickets/loop.py' --help | grep -qF '(default \${TMPDIR}/ticket-loop)'"
check "--help prints the usage header" bash -c "python3 -I '$R/.claude/skills/run-tickets/loop.py' --help | grep -q RUN_TICKETS_STATE_DIR"
check "the driver names no checkout path" bash -c "! grep -q '/Users/' '$src/loop.py'"

echo "failures: $fails"
[ "$fails" -eq 0 ]

#!/bin/bash
# test-board.sh - tests for scripts/board.sh against fixture boards (BOARD_JSON), no network.
#
#   bash scripts/test-board.sh
#
# Prints PASS or FAIL per case and a failures line. Exit 0 all pass, 1 any failed.
set -uo pipefail
for v in $(compgen -e); do
    case "$v" in BOARD_*) unset "$v" ;; esac
done
here="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
expect() { # expect <name> <command...>
    local name=$1
    shift
    if "$@"; then echo "PASS  $name"; else echo "FAIL  $name"; fails=$((fails + 1)); fi
}
has() { grep -qF -- "$2" "$T/$1.out"; }
lacks() { ! grep -qF -- "$2" "$T/$1.out"; }

new_repo() { # a fake repo root holding the script and an empty docs/specs
    rm -rf "$T/repo"
    mkdir -p "$T/repo/scripts" "$T/repo/docs/specs"
    cp "$here/board.sh" "$T/repo/scripts/"
    printf 'Status: draft\n' >"$T/repo/docs/specs/SPEC-000-template.md"
}
spec() { printf '# %s\n\nStatus: %s\nLane: normal\n' "$1" "$2" >"$T/repo/docs/specs/$1-x.md"; }
item() { # item <number> <plan id> <spec> <status> <depends> [label]
    printf '{"id":"I%s","status":"%s","spec":"%s","plan ID":"%s","labels":["%s"],"content":{"number":%s,"title":"%s t","body":"### Spec\\n\\n%s\\n\\n### Depends on\\n\\n%s\\n\\n### Scope\\n\\nx"}}' \
        "$1" "$4" "$3" "$2" "${6:-type:feat}" "$1" "$2" "$3" "$5"
}
board() { local IFS=,; printf '{"items":[%s]}' "$*" >"$T/board.json"; }
run() { # run <name> <args...>
    local name=$1
    shift
    (cd "$T/repo" && BOARD_CACHE_DIR="$T/cache" BOARD_JSON="$T/board.json" bash scripts/board.sh "$@") >"$T/$name.out" 2>&1
    rc=$?
}

mkdir -p "$T/bin"
cat >"$T/bin/gh" <<'EOF'
#!/bin/bash
T="$FAKE_T"
what="$1 $2"
case "$*" in *"query=query"*) what="$what query" ;; *"query=mutation"*) what="$what mutation" ;; esac
echo "$what" >>"$T/gh.calls"
left="$(cat "$T/rl-left" 2>/dev/null || echo 0)"
if [ "$left" -gt 0 ]; then
    echo $((left - 1)) >"$T/rl-left"
    echo "GraphQL: API rate limit exceeded for user ID 1." >&2
    exit 1
fi
case "$what" in
"project item-list")
    if [ -f "$T/fail-hard" ]; then echo "HTTP 502: Bad Gateway" >&2; exit 1; fi
    owner_left="$(cat "$T/owner-left" 2>/dev/null || echo 0)"
    if [ "$owner_left" -gt 0 ]; then
        echo $((owner_left - 1)) >"$T/owner-left"
        echo "unknown owner type" >&2
        exit 1
    fi
    cat "$T/board.json"
    ;;
"api graphql query") cat "$T/ids.txt" ;;
"api users/"*)
    if [ -f "$T/no-owner" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    ;;
"api graphql mutation")
    item="" opt=""
    while [ $# -gt 0 ]; do
        case "$2" in i=*) item="${2#i=}" ;; o=*) opt="${2#o=}" ;; esac
        shift
    done
    echo "edit $item $opt" >>"$T/gh.edits"
    grep -qx "$item" "$T/live-items" || { echo "GraphQL: Could not resolve to a node with the global id of '$item'" >&2; exit 1; }
    grep -qx "$opt" "$T/live-options" || { echo "GraphQL: The single select option Id does not belong to the field" >&2; exit 1; }
    echo '{"data":{}}'
    ;;
*) echo "fake gh: unexpected call: $*" >&2; exit 99 ;;
esac
EOF
chmod +x "$T/bin/gh"
printf 'project\tP1\nfield\tF1\noption\tBacklog\tO-backlog\noption\tReady\tO-ready\noption\tIn progress\tO-prog\noption\tIn review\tO-review\noption\tDone\tO-done\n' >"$T/ids.txt"
printf 'O-backlog\nO-ready\nO-prog\nO-review\nO-done\n' >"$T/live-options"
: >"$T/live-items"
export PATH="$T/bin:$PATH" FAKE_T="$T" BOARD_CACHE_DIR="$T/cache" BOARD_RETRY_SECS="0 0"
C="$T/cache/your-login-1"
net() {
    local name=$1
    shift
    : >"$T/gh.calls"
    : >"$T/gh.edits"
    (cd "$T/repo" && bash scripts/board.sh "$@") >"$T/$name.out" 2>&1
    rc=$?
}
calls() { [ "$(wc -l <"$T/gh.calls" | tr -d ' ')" -eq "$1" ]; }
called() { grep -qx -- "$1" "$T/gh.calls"; }
not_called() { ! grep -qx -- "$1" "$T/gh.calls"; }
edited() { grep -qx -- "edit $1" "$T/gh.edits"; }

# 1. list groups by status
new_repo
board "$(item 1 TK-01 none Done none)" "$(item 2 TK-02 none 'In review' TK-01)" "$(item 12 TK-12 SPEC-001 Backlog 'SPEC-001 approved')"
run list list
expect "list: exit 0" [ "$rc" -eq 0 ]
expect "list: Backlog group" has list "Backlog (1)"
expect "list: Done group" has list "Done (1)"
expect "list: spec shown" has list "[SPEC-001]"

# 2. check: a clean board passes; the template is ignored
spec SPEC-001 approved
run ok check
expect "check clean: exit 0" [ "$rc" -eq 0 ]
expect "check clean: counts" has ok "1 specs, 3 items, 0 problems"

# 3. check: draft spec with a started ticket is drift
new_repo
spec SPEC-001 draft
board "$(item 12 TK-12 SPEC-001 'In progress' none)" "$(item 53 SPEC-001 SPEC-001 'In progress' none type:spec)"
run draft check
expect "draft drift: exit 1" [ "$rc" -eq 1 ]
expect "draft drift: names the ticket" has draft "SPEC-001 is draft but #12 is In progress"
expect "draft drift: spec issue is not a build ticket" lacks draft "#53"

# 4. check: shipped spec with an open ticket is drift
new_repo
spec SPEC-002 shipped
board "$(item 14 TK-14 SPEC-002 Done none)" "$(item 15 TK-15 SPEC-002 'In review' none)"
run shipped check
expect "shipped drift: exit 1" [ "$rc" -eq 1 ]
expect "shipped drift: names the open one" has shipped "SPEC-002 is shipped but #15 is In review"
expect "shipped drift: done one is fine" lacks shipped "#14"

# 5. check: executing with nothing started is drift; an unknown status is drift
new_repo
spec SPEC-003 executing
spec SPEC-004 drafted
board "$(item 17 TK-17 SPEC-003 Ready none)"
run exec check
expect "executing drift: exit 1" [ "$rc" -eq 1 ]
expect "executing drift: named" has exec "SPEC-003 is executing but none of its 1 tickets has started"
expect "unknown status: named" has exec "SPEC-004 has an unknown Status"

# 6. promote: dependencies and spec approval decide
new_repo
spec SPEC-001 approved
spec SPEC-002 draft
board "$(item 9 TK-09 none Done none)" \
      "$(item 12 TK-12 SPEC-001 Backlog 'SPEC-001 approved')" \
      "$(item 13 TK-13 SPEC-001 Backlog TK-12)" \
      "$(item 14 TK-14 SPEC-002 Backlog TK-09)" \
      "$(item 8 TK-08 none Backlog TK-09)" \
      "$(item 7 TK-07 none 'In progress' none)"
run promote promote --dry-run
expect "promote: exit 0" [ "$rc" -eq 0 ]
expect "promote: approved spec, dep met" has promote "would move to Ready: TK-12 t"
expect "promote: no spec, dep done" has promote "would move to Ready: TK-08 t"
expect "promote: dep not done stays" lacks promote "TK-13"
expect "promote: draft spec stays" lacks promote "TK-14"
expect "promote: only Backlog moves" lacks promote "TK-07"

# 7. nothing to promote; usage errors
new_repo
board "$(item 1 TK-01 none Done none)"
run none promote --dry-run
expect "promote none: message" has none "nothing to move"
run bad frobnicate
expect "unknown command: exit 2" [ "$rc" -eq 2 ]
run setmissing set 99 Done
expect "set unknown issue: exit 2" [ "$rc" -eq 2 ]

# 8. a board that cannot be read exits 3 with one line, no traceback
new_repo
(cd "$T/repo" && BOARD_JSON="$T/missing.json" bash scripts/board.sh check) >"$T/gone.out" 2>&1
rc=$?
expect "unreadable board: exit 3" [ "$rc" -eq 3 ]
expect "unreadable board: says why" has gone "cannot read BOARD_JSON file"
expect "unreadable board: no traceback" lacks gone "Traceback"
(cd "$T/repo" && BOARD_JSON="$T/missing.json" bash scripts/board.sh set 1 Done) >"$T/gone2.out" 2>&1
rc=$?
expect "unreadable board on set: exit 3" [ "$rc" -eq 3 ]

new_repo
board "$(item 12 TK-12 none Ready none)" "$(item 8 TK-08 none Backlog none)"
printf 'I12\nI8\n' >"$T/live-items"
rm -rf "$T/cache"
net cold set 12 "In progress"
expect "set, cold cache: exit 0" [ "$rc" -eq 0 ]
expect "set, cold cache: says the move" has cold "#12 -> In progress"
expect "set, cold cache: three gh calls" calls 3
expect "set, cold cache: the move carries the item and option ids" edited "I12 O-prog"
expect "set, cold cache: ids cached" grep -qx "$(printf 'option\tIn progress\tO-prog')" "$C.ids"
expect "set, cold cache: item ids cached" grep -qx "$(printf '12\tI12')" "$C.items"
expect "set, cold cache: no cache file in the repo" [ -z "$(find "$T/repo" -name 'your-login-1.*')" ]

net warm set 12 Done
expect "set, warm cache: exit 0" [ "$rc" -eq 0 ]
expect "set, warm cache: one gh call" calls 1
expect "set, warm cache: it is the move" called "api graphql mutation"
expect "set, warm cache: right ids" edited "I12 O-done"
: >"$T/trace"
(cd "$T/repo" && TK_GH_TRACE="$T/trace" bash scripts/board.sh set 12 Ready) >/dev/null 2>&1
expect "set, warm cache: the trace has one graphql line" [ "$(grep -c "$(printf '^board\tgraphql\tgh api graphql$')" "$T/trace")" -eq 1 ]

printf '12\tIgone\n' >"$C.items"
net staleitem set 12 "In review"
expect "stale item id: exit 0" [ "$rc" -eq 0 ]
expect "stale item id: says it looks again" has staleitem "looking its ids up again"
expect "stale item id: rejected move, fresh read, lookup, move" calls 4
expect "stale item id: first try used the stale id" edited "Igone O-review"
expect "stale item id: retry used the real id" edited "I12 O-review"
expect "stale item id: cache refreshed" grep -qx "$(printf '12\tI12')" "$C.items"

sed "s/O-ready/O-old/" "$T/ids.txt" >"$C.ids"
net staleopt set 12 Ready
expect "stale option id: exit 0" [ "$rc" -eq 0 ]
expect "stale option id: retry used the real option" edited "I12 O-ready"
expect "stale option id: cache refreshed" grep -qx "$(printf 'option\tReady\tO-ready')" "$C.ids"

net nostatus set 12 Nope
expect "unknown status: exit 2" [ "$rc" -eq 2 ]
expect "unknown status: says so" has nostatus 'no Status option named "Nope"'
expect "unknown status: one lookup, no move" calls 1
expect "unknown status: the lookup" called "api graphql query"

rm -f "$C.read"
net read1 list
expect "read cache: first list reads the board" calls 1
net read2 list
expect "read cache: second list reads nothing" calls 0
expect "read cache: second list still lists" has read2 "Ready (1)"
net read3 check
expect "read cache: check reuses it" calls 0
net read4 promote --dry-run
expect "read cache: promote reuses it" calls 0
net read5 list --fresh
expect "read cache: --fresh reads again" calls 1
stamp=$(($(date +%s) - 61))
{ echo "$stamp"; tail -n +2 "$C.read"; } >"$T/aged" && mv "$T/aged" "$C.read"
net read6 list
expect "read cache: a read older than 60 s is not reused" calls 1

net read7 list
expect "move drops read: cached before" calls 0
net move1 set 12 Done
net read8 list
expect "move drops read: next list reads the board" calls 1

net promote1 promote --fresh
expect "promote: exit 0" [ "$rc" -eq 0 ]
expect "promote: moves the Backlog ticket" has promote1 "moved to Ready: TK-08 t"
expect "promote: one read, one move" calls 2
expect "promote: the move" edited "I8 O-ready"

echo 2 >"$T/rl-left"
net rl set 12 "In progress"
expect "rate limit then ok: exit 0" [ "$rc" -eq 0 ]
expect "rate limit then ok: says it waited" has rl "GitHub rate limit on gh api graphql (try 1)"
expect "rate limit then ok: three tries of the move" calls 3
expect "rate limit then ok: moved" has rl "#12 -> In progress"

echo 99 >"$T/rl-left"
net rlout set 12 Done
rm -f "$T/rl-left"
expect "rate limit outlasts: exit 4" [ "$rc" -eq 4 ]
expect "rate limit outlasts: says rate limit, not a board error" has rlout "This is a rate limit, not a board error"
expect "rate limit outlasts: three tries" calls 3
expect "rate limit outlasts: no traceback" lacks rlout "Traceback"
expect "rate limit outlasts: ids cache kept" [ -s "$C.ids" ]
echo 99 >"$T/rl-left"
net rlread list --fresh
rm -f "$T/rl-left"
expect "rate limit on a read: exit 4" [ "$rc" -eq 4 ]

echo 1 >"$T/owner-left"
net owner list --fresh
rm -f "$T/owner-left"
expect "rate limit on the owner lookup (unknown owner type): retried, exit 0" [ "$rc" -eq 0 ]
expect "rate limit on the owner lookup: two reads" [ "$(grep -cx 'project item-list' "$T/gh.calls")" -eq 2 ]
expect "rate limit on the owner lookup: REST says the owner exists" called "api users/your-login"

echo 99 >"$T/owner-left"
touch "$T/no-owner"
net noowner list --fresh
rm -f "$T/owner-left" "$T/no-owner"
expect "owner that does not exist: exit 3" [ "$rc" -eq 3 ]
expect "owner that does not exist: one read, no retry" [ "$(grep -cx 'project item-list' "$T/gh.calls")" -eq 1 ]
expect "owner that does not exist: says so" has noowner "no user or organization named your-login"
expect "owner that does not exist: not called a rate limit" lacks noowner "rate limit"

run help --help
expect "--help prints the whole header, to its last line" has help "Needs gh (with the project scope) and python3."

touch "$T/fail-hard"
net hard list --fresh
rm -f "$T/fail-hard"
expect "other failure: exit 3" [ "$rc" -eq 3 ]
expect "other failure: one try" calls 1
expect "other failure: says why" has hard "could not read project"

rm -rf "$T/cache"
run fixture list
expect "BOARD_JSON run: no read cache" [ ! -e "$C.read" ]
mkdir -p "$T/cache"
printf '1\tI1\n' >"$C.items"
cp "$T/ids.txt" "$C.ids"
: >"$T/gh.calls"
(cd "$T/repo" && BOARD_JSON="$T/missing.json" bash scripts/board.sh set 1 Done) >"$T/gone3.out" 2>&1
rc=$?
expect "BOARD_JSON run: a cached item id is not used, exit 3" [ "$rc" -eq 3 ]
expect "BOARD_JSON run: no gh call" calls 0

board "$(item 12 TK-12 none Ready none)" '{"id":"D1","status":"Backlog","spec":"","labels":[],"content":{"title":"draft idea","body":""}}'
printf 'I12\nD1\n' >"$T/live-items"
net draftitem promote --fresh
expect "promote, a draft item with no number: moved" has draftitem "moved to Ready: draft idea"
expect "promote, a draft item with no number: its own id" edited "D1 O-ready"

echo "failures: $fails"
[ "$fails" -eq 0 ]

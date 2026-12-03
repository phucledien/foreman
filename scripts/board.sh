#!/bin/bash
# board.sh - read and move tickets on the GitHub Project board (docs/TRACKING.md).
#
#   bash scripts/board.sh [list]                 every item, grouped by Status
#   bash scripts/board.sh check                  spec Status lines against their tickets
#   bash scripts/board.sh promote [--dry-run]    Backlog tickets whose spec is approved and
#                                                whose dependencies are Done move to Ready
#   bash scripts/board.sh set <issue> <status>   move one issue, e.g. set 12 "In progress"
#
# check fails (exit 1) when a spec file and its tickets disagree:
#   draft     no build ticket may be past Backlog (Ready, In progress, In review, Done)
#   approved  fine in any state
#   executing at least one build ticket In progress, In review or Done
#   shipped   every ticket Done
# A ticket belongs to a spec when its board field Spec is that spec's id (SPEC-NNN). The spec
# issue itself (label type:spec) is not a build ticket.
#
# promote reads "Depends on" from each issue body: ticket ids (TK-NN) must be Done, and
# "SPEC-NNN approved" needs that spec file at approved, executing or shipped. A ticket with a
# spec moves only once its own spec is approved or later.
#
# The board is your-login project 1 (BOARD_OWNER, BOARD_NUMBER change it). BOARD_JSON names
# a file holding `gh project item-list --format json` output to read instead of the network;
# the tests use it.
#
# GitHub refuses bursts of GraphQL calls, so the script makes few and caches what it can
# in BOARD_CACHE_DIR (default ${TMPDIR:-/tmp}/ticket-loop-board, shared by every worktree on
# this Mac):
#   ids     the project id, the Status field id and its option ids, which never change
#   items   each issue's item id on the board, refreshed by every full board read
#   read    the last full board read and its time; list, check, promote and set reuse it for
#           BOARD_CACHE_SECS (default 60) seconds. --fresh, anywhere in the arguments, forces
#           a new read. A move drops it, so the next read sees the move.
# A move with every id cached is one GraphQL call. When GitHub rejects a cached id, the
# script drops the cache, looks the ids up again and retries the move once. A BOARD_JSON
# run never writes the read cache.
# A call GitHub refuses with a rate limit is retried after each delay in BOARD_RETRY_SECS
# (default "15 30 60 90" seconds); any other failure is not retried. gh project prints only
# "unknown owner type" both when the rate limit hits its owner lookup and when the owner
# does not exist, so the script then asks REST (gh api users/<owner>): an owner that exists
# makes it a rate limit, a missing one exits 3 at once. TK_GH_TRACE names a file that gets
# one line per gh call (script, graphql or rest, command), to count them.
# Exit 0 ok, 1 drift found (check), 2 usage, 3 gh failed, 4 GitHub's rate limit outlasted
# the retries (nothing moved: rerun in a few minutes).
# Needs gh (with the project scope) and python3.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
owner="${BOARD_OWNER:-your-login}"
number="${BOARD_NUMBER:-1}"
fresh=0
for arg in "$@"; do
    shift
    if [ "$arg" = "--fresh" ]; then fresh=1; else set -- "$@" "$arg"; fi
done
cmd="${1:-list}"
[ $# -gt 0 ] && shift

cache_dir="${BOARD_CACHE_DIR:-${TMPDIR:-/tmp}/ticket-loop-board}"
cache_key="$(printf '%s-%s' "$owner" "$number" | tr -c 'A-Za-z0-9._-' '_')"
ids_file="$cache_dir/$cache_key.ids"
items_file="$cache_dir/$cache_key.items"
read_file="$cache_dir/$cache_key.read"
read_ttl="${BOARD_CACHE_SECS:-60}"
retry_secs="${BOARD_RETRY_SECS:-15 30 60 90}"

usage() { sed -n '2,/^# Needs gh/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

gh_fail() {
    [ "$1" -eq 4 ] && exit 4
    exit 3
}

gh_call() {
    local err rc delay tries=0 waited=0 kind=graphql
    [ "$1" = "api" ] && [ "${2:-}" != "graphql" ] && kind=rest
    err="$(mktemp "${TMPDIR:-/tmp}/board-gh.XXXXXX")"
    for delay in $retry_secs last; do
        tries=$((tries + 1))
        [ -z "${TK_GH_TRACE:-}" ] || printf 'board\t%s\tgh %s %s\n' "$kind" "$1" "${2:-}" >>"$TK_GH_TRACE"
        rc=0
        gh "$@" 2>"$err" || rc=$?
        if [ "$rc" -ne 0 ] && ! grep -qiE 'rate limit|HTTP 429' "$err" && grep -q 'unknown owner type' "$err"; then
            [ -z "${TK_GH_TRACE:-}" ] || printf 'board\trest\tgh api users\n' >>"$TK_GH_TRACE"
            if ! gh api "users/$owner" --silent 2>/dev/null; then
                cat "$err" >&2
                rm -f "$err"
                echo "board: GitHub has no user or organization named $owner (BOARD_OWNER)" >&2
                return "$rc"
            fi
        elif [ "$rc" -eq 0 ] || ! grep -qiE 'rate limit|HTTP 429' "$err"; then
            cat "$err" >&2
            rm -f "$err"
            return "$rc"
        fi
        [ "$delay" != "last" ] || break
        echo "board: GitHub rate limit on gh $1 ${2:-} (try $tries), retrying in ${delay}s" >&2
        sleep "$delay"
        waited=$((waited + ${delay%.*}))
    done
    cat "$err" >&2
    rm -f "$err"
    echo "board: GitHub rate limit: gh $1 ${2:-} was refused $tries times over ${waited}s. This is a rate limit, not a board error: rerun in a few minutes" >&2
    return 4
}

cache_put() {
    local dest=$1 tmp
    mkdir -p "$cache_dir" 2>/dev/null || return 0
    tmp="$(mktemp "$cache_dir/.put.XXXXXX" 2>/dev/null)" || return 0
    if cat >"$tmp"; then mv -f "$tmp" "$dest"; else rm -f "$tmp"; fi
}

cached_id() {
    local f=$1 key
    shift
    key="$(printf '%s\t' "$@")"
    [ -f "$f" ] || return 0
    awk -v k="$key" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit }' "$f"
}

remember_items() {
    python3 -I -c 'import json, sys
for i in json.load(sys.stdin).get("items", []):
    n = (i.get("content") or {}).get("number")
    if n is not None and i.get("id"):
        print("%s\t%s" % (n, i["id"]))' | cache_put "$items_file"
}

items_json() { # prints the board JSON; exits 3 when it cannot be read, 4 on a rate limit
    local now stamp json rc=0
    if [ -n "${BOARD_JSON:-}" ]; then
        cat "$BOARD_JSON" 2>/dev/null || {
            echo "board: cannot read BOARD_JSON file $BOARD_JSON" >&2
            exit 3
        }
        return 0
    fi
    now="$(date +%s)"
    if [ "$fresh" -eq 0 ] && [ -f "$read_file" ]; then
        stamp="$(head -n 1 "$read_file")"
        case "$stamp" in
        '' | *[!0-9]*) ;;
        *)
            if [ $((now - stamp)) -ge 0 ] && [ $((now - stamp)) -lt "$read_ttl" ]; then
                tail -n +2 "$read_file"
                return 0
            fi
            ;;
        esac
    fi
    json="$(gh_call project item-list "$number" --owner "$owner" --limit 500 --format json)" || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "board: gh could not read project $owner/$number" >&2
        gh_fail "$rc"
    fi
    printf '%s\n%s\n' "$now" "$json" | cache_put "$read_file"
    printf '%s' "$json" | remember_items || true
    printf '%s' "$json"
}

specs_tsv() { # one line per spec file: id, status
    local f
    for f in "$root"/docs/specs/SPEC-[0-9][0-9][0-9]-*.md; do
        [ -e "$f" ] || continue
        case "$(basename "$f")" in SPEC-000-*) continue ;; esac
        printf '%s\t%s\n' "$(basename "$f" | cut -c1-8)" \
            "$(sed -n 's/^Status:[[:space:]]*\([a-z]*\).*/\1/p' "$f" | head -1)"
    done
}

analyse() { # analyse <mode>: python over the board JSON and the spec list
    local mode=$1 specs json
    specs="$(specs_tsv)"
    json="$(items_json)" || exit $?
    printf '%s' "$json" | SPECS="$specs" MODE="$mode" python3 -I -c '
import json, os, re, sys
mode = os.environ["MODE"]
items = json.load(sys.stdin)["items"]
specs = dict(l.split("\t", 1) for l in os.environ["SPECS"].splitlines() if l)
ORDER = ["Backlog", "Ready", "In progress", "In review", "Blocked", "Done"]
def status(i): return i.get("status") or "No status"
def is_spec_issue(i): return "type:spec" in (i.get("labels") or [])
def plan_id(i): return i.get("plan ID") or i.get("plan id") or ""

if mode == "list":
    groups = {}
    for i in items:
        groups.setdefault(status(i), []).append(i)
    for st in ORDER + sorted(set(groups) - set(ORDER)):
        g = groups.get(st)
        if not g:
            continue
        print("%s (%d)" % (st, len(g)))
        for i in sorted(g, key=lambda i: i["content"].get("number", 0)):
            spec = i.get("spec") or "none"
            print("  #%-4s %s%s" % (i["content"].get("number", "?"), i["content"]["title"], "" if spec == "none" else "  [%s]" % spec))
    sys.exit(0)

if mode == "check":
    bad = []
    for sid, sst in sorted(specs.items()):
        tickets = [i for i in items if (i.get("spec") or "") == sid and not is_spec_issue(i)]
        states = [status(i) for i in tickets]
        if sst == "draft":
            early = [i for i in tickets if status(i) not in ("Backlog", "Blocked")]
            for i in early:
                bad.append("%s is draft but #%s is %s" % (sid, i["content"]["number"], status(i)))
        elif sst == "executing":
            if tickets and not any(s in ("In progress", "In review", "Done") for s in states):
                bad.append("%s is executing but none of its %d tickets has started" % (sid, len(tickets)))
        elif sst == "shipped":
            for i in tickets:
                if status(i) != "Done":
                    bad.append("%s is shipped but #%s is %s" % (sid, i["content"]["number"], status(i)))
        elif sst != "approved":
            bad.append("%s has an unknown Status: %r (draft, approved, executing, shipped)" % (sid, sst))
    for b in bad:
        print("drift: " + b)
    print("board check: %d specs, %d items, %d problems" % (len(specs), len(items), len(bad)))
    sys.exit(1 if bad else 0)

if mode == "promote":
    done_ids = {plan_id(i) for i in items if status(i) == "Done" and plan_id(i)}
    live = ("approved", "executing", "shipped")
    for i in items:
        if status(i) != "Backlog" or is_spec_issue(i):
            continue
        spec = i.get("spec") or "none"
        if spec != "none" and specs.get(spec) not in live:
            continue
        m = re.search(r"### Depends on\s*\n\s*\n(.*?)(\n###|\Z)", i["content"].get("body") or "", re.S)
        dep = (m.group(1).strip() if m else "none")
        ok = True
        for t in re.findall(r"TK-\d+", dep):
            if t not in done_ids:
                ok = False
        for s in re.findall(r"(SPEC-\d{3}) approved", dep):
            if specs.get(s) not in live:
                ok = False
        if ok:
            print("%s\t%s\t%s" % (i["id"], i["content"].get("number", "-"), i["content"]["title"]))
    sys.exit(0)
'
}

lookup_ids() {
    local out rc=0
    # shellcheck disable=SC2016
    out="$(gh_call api graphql -F n="$number" -f login="$owner" -f query='query($login: String!, $n: Int!) { repositoryOwner(login: $login) { ... on ProjectV2Owner { projectV2(number: $n) { id field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name } } } } } } }' \
        --jq '.data.repositoryOwner.projectV2 | "project\t\(.id)", "field\t\(.field.id)", (.field.options[] | "option\t\(.name)\t\(.id)")')" || rc=$?
    if [ "$rc" -eq 0 ]; then
        printf '%s\n' "$out" | cache_put "$ids_file"
        [ -n "$(cached_id "$ids_file" project)" ] && [ -n "$(cached_id "$ids_file" field)" ] && return 0
        rm -f "$ids_file"
        rc=3
    fi
    echo "board: gh could not read the Status field of project $owner/$number" >&2
    gh_fail "$rc"
}

item_id() {
    local n=$1 id="" json
    [ -n "${BOARD_JSON:-}" ] || id="$(cached_id "$items_file" "$n")"
    if [ -z "$id" ]; then
        json="$(items_json)" || exit $?
        id="$(printf '%s' "$json" | python3 -I -c 'import json,sys
n = int(sys.argv[1])
for i in json.load(sys.stdin)["items"]:
    if i["content"].get("number") == n:
        print(i["id"])' "$n")"
    fi
    printf '%s' "$id"
}

edit_status() {
    local item=$1 want=$2 pid fid oid rc=0
    pid="$(cached_id "$ids_file" project)"
    fid="$(cached_id "$ids_file" field)"
    oid="$(cached_id "$ids_file" option "$want")"
    if [ -z "$pid" ] || [ -z "$fid" ] || [ -z "$oid" ]; then
        lookup_ids
        pid="$(cached_id "$ids_file" project)"
        fid="$(cached_id "$ids_file" field)"
        oid="$(cached_id "$ids_file" option "$want")"
    fi
    [ -n "$oid" ] || { echo "board: no Status option named \"$want\"" >&2; exit 2; }
    # shellcheck disable=SC2016
    gh_call api graphql -f p="$pid" -f i="$item" -f f="$fid" -f o="$oid" -f query='mutation($p: ID!, $i: ID!, $f: ID!, $o: String!) { updateProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f, value: {singleSelectOptionId: $o}}) { projectV2Item { id } } }' >/dev/null || rc=$?
    [ "$rc" -eq 0 ] && return 0
    [ "$rc" -eq 4 ] && exit 4
    return 5
}

set_status() { # set_status <item id> <status name> <issue number>
    local item=$1 want=$2 n=$3
    if edit_status "$item" "$want"; then
        rm -f "$read_file"
        return 0
    fi
    [ "$n" != "-" ] || { echo "board: GitHub rejected the move of item $item" >&2; exit 3; }
    echo "board: GitHub rejected the move of #$n, looking its ids up again" >&2
    rm -f "$ids_file" "$items_file" "$read_file"
    fresh=1
    item="$(item_id "$n")" || exit $?
    [ -n "$item" ] || { echo "board: issue #$n is not on the board" >&2; exit 2; }
    edit_status "$item" "$want" || exit 3
    rm -f "$read_file"
}

case "$cmd" in
list) analyse list ;;
check) analyse check ;;
promote)
    dry=0
    [ "${1:-}" = "--dry-run" ] && dry=1
    moves="$(analyse promote)"
    if [ -z "$moves" ]; then
        echo "board promote: nothing to move"
        exit 0
    fi
    while IFS=$'\t' read -r id n title; do
        if [ "$dry" -eq 1 ]; then
            echo "would move to Ready: $title"
        else
            set_status "$id" Ready "$n"
            echo "moved to Ready: $title"
        fi
    done <<<"$moves"
    ;;
set)
    [ $# -eq 2 ] || usage
    n=$1 want=$2
    case "$n" in '' | *[!0-9]*) usage ;; esac
    id="$(item_id "$n")" || exit $?
    [ -n "$id" ] || { echo "board: issue #$n is not on the board" >&2; exit 2; }
    set_status "$id" "$want" "$n"
    echo "#$n -> $want"
    ;;
-h | --help) usage ;;
*) usage ;;
esac

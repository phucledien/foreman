#!/bin/bash
# secret-scan.sh - refuse a change that adds something shaped like a key or a token.
#
#   bash scripts/secret-scan.sh                 the lines each commit of this branch adds
#   bash scripts/secret-scan.sh <base> <head>   the lines each commit after <base>, up to <head>, adds
#   bash scripts/secret-scan.sh --all           every line of every tracked text file
#   bash scripts/secret-scan.sh --help
#
# It matches shapes, not meaning: cloud access key ids, GitHub, Slack, Stripe and
# Google tokens, long sk- API keys and private key blocks. It prints the file, the
# line number and the kind, never the value. The first two forms read every commit, not
# the end result, because a value added in one commit and removed in the next still
# reaches the remote; commits already on origin/main are left out. A line that has to stay carries
# secret-ok: <reason of 10+ characters> on the same line. SECRET_SCAN_BASE_REF
# changes the base ref of the first form. Needs git and grep only. bash 3.2 safe.
# Exit 0 clean, 1 a finding, 2 bad usage or no base.
set -uo pipefail
cd "$(git rev-parse --show-toplevel 2>/dev/null)" || {
    echo "secret-scan: not inside a git repo" >&2
    exit 2
}

mode=diff base="" head=""
case "${1-}" in
-h | --help)
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
--all)
    mode=all
    [ $# -eq 1 ] || {
        echo "secret-scan: --all takes no other argument" >&2
        exit 2
    }
    ;;
"") ;;
-*)
    echo "secret-scan: unknown option $1 (use --all or --help)" >&2
    exit 2
    ;;
*)
    [ $# -eq 2 ] || {
        echo "secret-scan: give both <base> and <head>, or neither" >&2
        exit 2
    }
    base="$1" head="$2"
    ;;
esac

tmp="$(mktemp -d "${TMPDIR:-/tmp}/secret-scan.XXXXXX")" || exit 2
trap 'rm -rf "$tmp"' EXIT

if [ "$mode" = all ]; then
    git grep -n -I -e '' >"$tmp/lines" 2>/dev/null || true
else
    if [ -z "$base" ]; then
        ref="${SECRET_SCAN_BASE_REF:-origin/main}"
        head=HEAD
        base="$(git merge-base "$ref" HEAD 2>/dev/null)" || {
            echo "secret-scan: no merge base with $ref. Run: git fetch origin main" >&2
            exit 2
        }
    fi
    for c in "$base" "$head"; do
        git rev-parse --verify --quiet "$c^{commit}" >/dev/null || {
            echo "secret-scan: $c is not a commit here" >&2
            exit 2
        }
    done
    known=""
    if git rev-parse --verify --quiet refs/remotes/origin/main >/dev/null; then known=refs/remotes/origin/main; fi
    # shellcheck disable=SC2086
    git log --reverse --no-merges --no-color --no-ext-diff --no-renames --unified=0 --format='@@commit %h' "$head" --not "$base" $known |
        awk '
            /^@@commit / { sha = $2; path = ""; next }
            /^\+\+\+ / { path = substr($0, 5); sub(/^b\//, "", path); next }
            /^@@ / { n = $3; sub(/^\+/, "", n); sub(/,.*/, "", n); line = n + 0; next }
            /^\+/ { if (path != "" && path != "/dev/null") print path ":" line "@" sha ":" substr($0, 2); line++ }
        ' >"$tmp/lines"
fi

total="$(wc -l <"$tmp/lines" | tr -d ' ')"
: >"$tmp/found"
scan() {
    grep -E -e "$2" "$tmp/lines" 2>/dev/null | while IFS= read -r hit; do
        where="${hit%%:*}"
        rest="${hit#*:}"
        at="${rest%%:*}"
        case "$at" in
        *@*) printf '%s:%s\t%s (commit %s)\t%s\n' "$where" "${at%%@*}" "$1" "${at#*@}" "${rest#*:}" ;;
        *) printf '%s:%s\t%s\t%s\n' "$where" "$at" "$1" "${rest#*:}" ;;
        esac
    done >>"$tmp/found"
}
scan "a cloud access key id" '(^|[^A-Z0-9])A(KI|SI)A[0-9A-Z]{16}([^A-Z0-9]|$)'
scan "a GitHub token" '(^|[^A-Za-z0-9])gh[pousr]_[A-Za-z0-9]{36,}'
scan "a GitHub token" '(^|[^A-Za-z0-9])github_pat_[A-Za-z0-9_]{40,}'
scan "a Slack token" '(^|[^A-Za-z0-9])xox[abeprs]-[A-Za-z0-9-]{10,}'
scan "a Stripe live key" '(^|[^A-Za-z0-9])[sr]k_live_[0-9A-Za-z]{16,}'
scan "a Google API key" '(^|[^A-Za-z0-9])AIza[0-9A-Za-z_-]{35}'
scan "an API key" '(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{32,}'
scan "a private key block" '-----BEGIN [A-Z ]{0,30}PRIVATE KEY-----'

findings=0
sort -u "$tmp/found" >"$tmp/sorted"
while IFS="$(printf '\t')" read -r where kind text; do
    [ -n "$where" ] || continue
    if printf '%s' "$text" | grep -Eq 'secret-ok: .{10,}'; then continue; fi
    printf 'FAIL  %s: looks like %s\n' "$where" "$kind"
    findings=$((findings + 1))
done <"$tmp/sorted"

if [ "$findings" -gt 0 ]; then
    echo "      fix: take the value out of the commit that added it (amend or rebase; a later commit that deletes it is not enough), keep it in the keychain or the secret store, and rotate it if it was ever pushed. A false match: put secret-ok: <reason of 10+ characters> on that line."
    echo "secret-scan: $findings findings in $total lines"
    exit 1
fi
echo "secret-scan: 0 findings in $total lines"

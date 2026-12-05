#!/bin/bash
# test-secret-scan.sh - run secret-scan.sh in temp git repos built per case. No network.
# Every secret-shaped value is put together at run time, so this file holds none.
# Leaves its temp dir behind (the repo never deletes); the path is printed.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
SCRIPT="$PWD/scripts/secret-scan.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/secret-scan-test.XXXXXX")"
echo "test dir: $T"

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

fails=0
ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; fails=$((fails + 1)); }
expect() {
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then ok "$label"; else bad "$label"; fi
}

rep() { printf "%${2}s" "" | tr ' ' "$1"; }
AWS="AKI""A$(rep Q 16)"
GH="gh""p_$(rep a 36)"
PAT="github""_pat_$(rep b 44)"
SLACK="xox""b-$(rep 1 12)-$(rep c 12)"
STRIPE="sk""_live_$(rep d 24)"
GOOGLE="AI""za$(rep e 35)"
SK="s""k-$(rep f 40)"
PEM="-----BEGIN RSA PRIVATE"" KEY-----"

n=0
new_repo() {
    n=$((n + 1))
    R="$T/repo$n"
    mkdir -p "$R"
    git -C "$R" init -q
    git -C "$R" symbolic-ref HEAD refs/heads/main
    git -C "$R" config user.name scan-test
    git -C "$R" config user.email scan-test@example.invalid
    git -C "$R" config commit.gpgsign false
    printf 'readme\n' >"$R/README.md"
    git -C "$R" add README.md
    git -C "$R" commit -q -m base
    git -C "$R" update-ref refs/remotes/origin/main HEAD
    git -C "$R" switch -q -c feat/x
}
add_line() {
    mkdir -p "$(dirname "$R/$1")"
    printf '%s\n' "$2" >>"$R/$1"
    git -C "$R" add "$1"
    git -C "$R" commit -q -m "add $1"
}
run_scan() {
    local name="$1"
    shift
    rc=0
    (cd "$R" && bash "$SCRIPT" "$@") >"$T/$name.out" 2>&1 || rc=$?
}
has() { grep -qF -- "$2" "$T/$1.out"; }
lacks() { ! grep -qF -- "$2" "$T/$1.out"; }

new_repo
add_line src/a.txt "nothing to see"
run_scan clean
expect "clean branch: exit 0" [ "$rc" -eq 0 ]
expect "clean branch: counts the added line" has clean "secret-scan: 0 findings in 1 lines"

kind_case() {
    new_repo
    add_line "$2" "pad"
    add_line "$2" "value = $3"
    run_scan "$1"
    expect "$1: exit 1" [ "$rc" -eq 1 ]
    expect "$1: names the file, the line and the kind" has "$1" "FAIL  $2:2: looks like $4 (commit "
    expect "$1: never prints the value" lacks "$1" "$3"
    expect "$1: says how to fix it" has "$1" "fix: take the value out"
}
kind_case aws conf/a.env "$AWS" "a cloud access key id"
kind_case github src/b.sh "$GH" "a GitHub token"
kind_case pat src/c.txt "$PAT" "a GitHub token"
kind_case slack src/d.txt "$SLACK" "a Slack token"
kind_case stripe src/e.txt "$STRIPE" "a Stripe live key"
kind_case google src/f.txt "$GOOGLE" "a Google API key"
kind_case sk src/g.txt "$SK" "an API key"
kind_case pem keys/h.pem "$PEM" "a private key block"

new_repo
add_line src/a.txt "token = $GH  secret-ok: a fixture for the parser test"
run_scan allowed
expect "secret-ok with a reason: exit 0" [ "$rc" -eq 0 ]

new_repo
add_line src/a.txt "token = $GH  secret-ok: short"
run_scan shortreason
expect "secret-ok with a reason under 10 characters: still a finding" [ "$rc" -eq 1 ]

new_repo
printf 'old = %s\n' "$GH" >"$R/old.txt"
git -C "$R" add old.txt
git -C "$R" commit -q -m old
git -C "$R" update-ref refs/remotes/origin/main HEAD
add_line src/a.txt "fine"
run_scan branchonly
expect "a value already on main: the branch scan passes" [ "$rc" -eq 0 ]
run_scan all --all
expect "--all: finds the value on main" [ "$rc" -eq 1 ]
expect "--all: names old.txt line 1" has all "FAIL  old.txt:1: looks like a GitHub token"

new_repo
add_line src/a.txt "first"
first="$(git -C "$R" rev-parse HEAD)"
add_line src/a.txt "key = $AWS"
second="$(git -C "$R" rev-parse HEAD)"
add_line src/a.txt "third"
run_scan range1 "$first" "$second"
expect "<base> <head>: finds what the range adds" [ "$rc" -eq 1 ]
run_scan range2 "$second" HEAD
expect "<base> <head>: a later range without it passes" [ "$rc" -eq 0 ]

new_repo
add_line src/a.txt "key = $AWS"
git -C "$R" rm -q src/a.txt
git -C "$R" commit -q -m "take it out"
run_scan removed
expect "a value added then removed on the branch: still a finding, both commits reach the remote" [ "$rc" -eq 1 ]
expect "a value added then removed: the finding names the commit that added it" has removed "(commit $(git -C "$R" rev-parse --short HEAD~1))"

new_repo
add_line src/old.txt "plain"
git -C "$R" mv src/old.txt src/new.txt
printf 'key = %s\n' "$AWS" >>"$R/src/new.txt"
git -C "$R" add -A
git -C "$R" commit -q -m "rename and add"
run_scan renamed
expect "a file renamed and given a value in one commit: found under its new name" has renamed "FAIL  src/new.txt:2: looks like a cloud access key id"

new_repo
git -C "$R" switch -q main
printf 'old = %s\n' "$GH" >"$R/main.txt"
git -C "$R" add main.txt
git -C "$R" commit -q -m "main moves on"
git -C "$R" update-ref refs/remotes/origin/main HEAD
git -C "$R" switch -q feat/x
add_line src/a.txt "mine"
before="$(git -C "$R" rev-parse HEAD)"
git -C "$R" merge -q --no-edit main
run_scan mergedmain "$before" HEAD
expect "main merged into the branch: what main already holds is not this push's finding" [ "$rc" -eq 0 ]

new_repo
run_scan badopt --nope
expect "unknown option: exit 2" [ "$rc" -eq 2 ]
run_scan onearg HEAD
expect "one commit only: exit 2" [ "$rc" -eq 2 ]
run_scan nocommit nosuch HEAD
expect "a base that is no commit: exit 2" [ "$rc" -eq 2 ]
git -C "$R" update-ref -d refs/remotes/origin/main
run_scan nobase
expect "no origin/main: exit 2" [ "$rc" -eq 2 ]
expect "no origin/main: says to fetch" has nobase "git fetch origin main"
run_scan help --help
expect "--help: exit 0 and the usage" bash -c "[ $rc -eq 0 ] && grep -q -- '--all' '$T/help.out'"

run_self=0
bash "$SCRIPT" --all >"$T/self.out" 2>&1 || run_self=$?
expect "this repo, every tracked file: clean" [ "$run_self" -eq 0 ]

echo "failures: $fails"
[ "$fails" -eq 0 ]

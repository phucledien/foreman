#!/bin/bash
# test-githooks.sh - run .githooks/pre-commit and .githooks/pre-push through git itself,
# in temp repos with a bare remote. No network. Every secret-shaped value is put
# together at run time. Leaves its temp dir behind; the path is printed.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
ROOT="$PWD"
T="$(mktemp -d "${TMPDIR:-/tmp}/githooks-test.XXXXXX")"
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
GH="gh""p_$(printf '%36s' '' | tr ' ' a)"

expect "pre-commit is executable" [ -x "$ROOT/.githooks/pre-commit" ]
expect "pre-push is executable" [ -x "$ROOT/.githooks/pre-push" ]

n=0
g() { git -C "$R" "$@"; }
new_repo() {
    n=$((n + 1))
    R="$T/repo$n"
    O="$T/origin$n.git"
    git init -q --bare "$O"
    mkdir -p "$R/scripts"
    git -C "$R" init -q
    g symbolic-ref HEAD refs/heads/main
    g config user.name hook-test
    g config user.email hook-test@example.invalid
    g config commit.gpgsign false
    g remote add origin "$O"
    cp -R "$ROOT/.githooks" "$R/.githooks"
    cp "$ROOT/scripts/secret-scan.sh" "$R/scripts/"
    g config core.hooksPath .githooks
}
commit_file() {
    printf '%s\n' "$2" >>"$R/$1"
    g add "$1"
    rc=0
    g commit -q -m "change $1" >"$T/commit.out" 2>&1 || rc=$?
}
push() {
    rc=0
    g push -q "$@" >"$T/push.out" 2>&1 || rc=$?
}

new_repo
g add -A
rc=0
g commit -q -m base >"$T/commit.out" 2>&1 || rc=$?
expect "first commit of a new repo, on main: allowed" [ "$rc" -eq 0 ]
push -u origin main
expect "first push that creates main: allowed" [ "$rc" -eq 0 ]

commit_file a.txt one
expect "second commit on main: refused" [ "$rc" -ne 0 ]
expect "second commit on main: says to branch" grep -q "git switch -c" "$T/commit.out"
expect "second commit on main: nothing was committed" [ "$(g rev-list --count HEAD)" = 1 ]
g reset -q
rm -f "$R/a.txt"

g switch -q -c feat/x
commit_file a.txt one
expect "commit on a branch: allowed" [ "$rc" -eq 0 ]
push -u origin feat/x
expect "push of a branch: allowed" [ "$rc" -eq 0 ]

push origin feat/x:main
expect "push of a branch onto main: refused" [ "$rc" -ne 0 ]
expect "push onto main: says to open a PR" grep -q "open a PR" "$T/push.out"
expect "push onto main: the remote main did not move" [ "$(git -C "$O" rev-parse main)" = "$(g rev-parse main)" ]

commit_file a.txt "token = $GH"
push origin feat/x
expect "push that adds a token: refused" [ "$rc" -ne 0 ]
expect "push that adds a token: names the file and line" grep -q "a.txt:2: looks like a GitHub token" "$T/push.out"
expect "push that adds a token: does not print it" bash -c "! grep -qF '$GH' '$T/push.out'"
expect "push that adds a token: the remote branch did not move" [ "$(git -C "$O" rev-parse feat/x)" = "$(g rev-parse HEAD~1)" ]

g reset -q --hard HEAD~1
commit_file a.txt "two"
push origin feat/x
expect "push after the token is gone from history: allowed" [ "$rc" -eq 0 ]

g switch -q -c feat/new
commit_file b.txt "token = $GH"
push -u origin feat/new
expect "first push of a new branch that adds a token: refused" [ "$rc" -ne 0 ]

g switch -q feat/x
push origin --delete feat/x
expect "deleting a remote branch: allowed" [ "$rc" -eq 0 ]

new_repo
g add -A
g commit -q -m base
push -u origin main
g switch -q -c feat/y
rm "$R/scripts/secret-scan.sh"
commit_file a.txt "token = $GH"
push -u origin feat/y
expect "a checkout without secret-scan.sh: the push is not scanned" [ "$rc" -eq 0 ]

new_repo
g config --unset core.hooksPath
g add -A
g commit -q -m base
commit_file a.txt one
expect "hooks not turned on: a commit on main goes through" [ "$rc" -eq 0 ]

echo "failures: $fails"
[ "$fails" -eq 0 ]

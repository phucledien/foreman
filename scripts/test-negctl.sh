#!/bin/bash
# test-negctl.sh - run negctl.sh in a temp git repo built per case. No network.
# Every case starts from a repo whose test is "a.txt still says good".
# Leaves its temp dir behind (the repo never deletes); the path is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
SCRIPT="$PWD/scripts/negctl.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/negctl-test.XXXXXX")"
echo "test dir: $T"

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

fails=0
ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; fails=$((fails + 1)); }
expect() { # expect <label> <condition command...>
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then ok "$label"; else bad "$label"; fi
}

# mkrepo <name>: a committed repo with a.txt (good), b.txt (keep) and test.sh.
mkrepo() {
    R="$T/$1"
    mkdir -p "$R"
    (
        cd "$R"
        git init -q
        git config user.name negctl-test
        git config user.email negctl-test@example.invalid
        git config commit.gpgsign false
        printf 'good\n' >a.txt
        printf 'keep\n' >b.txt
        cat >test.sh <<'EOS'
echo "checking a.txt"
grep -q good a.txt || { echo "FAIL a.txt lost good"; exit 1; }
echo "ok a.txt"
EOS
        git add a.txt b.txt test.sh
        git commit -q -m init
    )
}

# run_ng <name> <test cmd> <mutate cmd>: output in $T/<name>.out and .err, exit code in $rc.
run_ng() {
    local name="$1"
    rc=0
    (cd "$R" && bash "$SCRIPT" "$2" "$3") >"$T/$name.out" 2>"$T/$name.err" || rc=$?
}

clean_tree() { [ -z "$(git -C "$R" status --porcelain)" ]; }
a_is_good() { [ "$(cat "$R/a.txt")" = "good" ]; }
out_has() { grep -qF -- "$2" "$T/$1.out"; }
err_has() { grep -qF -- "$2" "$T/$1.err"; }

# happy path
mkrepo happy
run_ng happy "bash test.sh" "printf 'bad\n' > a.txt"
expect "happy: green, red, green: exit 0" [ "$rc" -eq 0 ]
expect "happy: Command line printed" out_has happy "Command: bash test.sh"
expect "happy: Exit line is the red exit" out_has happy "Exit: 1"
expect "happy: Output holds the red run" out_has happy "FAIL a.txt lost good"
expect "happy: Verdict line" out_has happy "Verdict: RED, as expected"
expect "happy: closing line says restored and green" out_has happy "green again"
expect "happy: a.txt restored" a_is_good
expect "happy: tree clean after" clean_tree

# the proof block keeps only the tail of a long red run
mkrepo tail
cat >"$R/test.sh" <<'EOS'
i=0
while [ "$i" -lt 40 ]; do echo "line $i"; i=$((i + 1)); done
grep -q good a.txt
EOS
git -C "$R" add test.sh
git -C "$R" commit -q -m "long output"
run_ng tail "bash test.sh" "printf 'bad\n' > a.txt"
expect "tail: exit 0" [ "$rc" -eq 0 ]
expect "tail: the last line of the red run is kept" out_has tail "line 39"
# shellcheck disable=SC2016
expect "tail: an early line is cut" bash -c '! grep -qF "line 0" "$0"' "$T/tail.out"
# shellcheck disable=SC2016
expect "tail: at most 15 lines between Output and Verdict" bash -c \
    'n=$(awk "/^Output:/{f=1;next} /^Verdict:/{f=0} f" "$0" | wc -l); [ "$n" -le 15 ]' "$T/tail.out"

# a dirty tree is refused and nothing runs
mkrepo dirty
printf 'edited\n' >"$R/a.txt"
run_ng dirty "touch $T/dirty-ran; bash test.sh" "printf 'bad\n' > a.txt"
expect "dirty: refused with exit 2" [ "$rc" -eq 2 ]
expect "dirty: names the refusal" err_has dirty "REFUSED"
expect "dirty: the test never ran" [ ! -e "$T/dirty-ran" ]
expect "dirty: the uncommitted edit is untouched" [ "$(cat "$R/a.txt")" = "edited" ]

# a test that is red before the change
mkrepo prered
run_ng prered "exit 1" "touch $T/prered-mutated; printf 'bad\n' > a.txt"
expect "prered: exit 1" [ "$rc" -eq 1 ]
expect "prered: says nothing was mutated" err_has prered "the test is not green before the change, nothing was mutated"
expect "prered: the mutation never ran" [ ! -e "$T/prered-mutated" ]
expect "prered: tree clean" clean_tree

# a mutation that changes nothing
mkrepo nochange
run_ng nochange "bash test.sh" "true"
expect "nochange: exit 1" [ "$rc" -eq 1 ]
expect "nochange: says the mutation changed nothing" err_has nochange "the mutation changed nothing"
expect "nochange: tree clean" clean_tree

# a mutation that only creates an untracked file changes no tracked file
mkrepo onlynew
run_ng onlynew "bash test.sh" "echo x > only-new.tmp"
expect "onlynew: exit 1" [ "$rc" -eq 1 ]
expect "onlynew: says the mutation changed nothing" err_has onlynew "the mutation changed nothing"
expect "onlynew: the file it created is removed" [ ! -e "$R/only-new.tmp" ]

# a break the test does not catch
mkrepo uncaught
run_ng uncaught "bash test.sh" "printf 'changed\n' > b.txt"
expect "uncaught: exit 1" [ "$rc" -eq 1 ]
expect "uncaught: says the test does not cover it" err_has uncaught "the test stayed green with the break in place: the test does not cover it"
expect "uncaught: b.txt restored" [ "$(cat "$R/b.txt")" = "keep" ]
expect "uncaught: tree clean" clean_tree

# a mutation that creates new untracked files
mkrepo created
run_ng created "bash test.sh" "printf 'bad\n' > a.txt; echo x > new.tmp; mkdir -p sub; echo y > sub/new2.tmp"
expect "created: exit 0" [ "$rc" -eq 0 ]
expect "created: new.tmp removed" [ ! -e "$R/new.tmp" ]
expect "created: sub/new2.tmp removed" [ ! -e "$R/sub/new2.tmp" ]
expect "created: nothing untracked left" [ -z "$(git -C "$R" ls-files --others --exclude-standard)" ]
expect "created: tree clean" clean_tree

# a file that was untracked before the run survives
mkrepo preexisting
printf 'mine\n' >"$R/scratch.txt"
run_ng preexisting "bash test.sh" "printf 'bad\n' > a.txt; echo x > new.tmp"
expect "preexisting: exit 0" [ "$rc" -eq 0 ]
expect "preexisting: the old untracked file is untouched" [ "$(cat "$R/scratch.txt")" = "mine" ]
expect "preexisting: the new file is removed" [ ! -e "$R/new.tmp" ]

# the mutation is staged, two files, one deleted
mkrepo staged
run_ng staged "bash test.sh" "printf 'bad\n' > a.txt; git add a.txt; rm b.txt"
expect "staged: exit 0" [ "$rc" -eq 0 ]
expect "staged: a.txt restored" a_is_good
expect "staged: b.txt restored" [ "$(cat "$R/b.txt")" = "keep" ]
expect "staged: index and tree clean" clean_tree

# the mutate command fails after it changed a file
mkrepo mutfail
run_ng mutfail "bash test.sh" "printf 'bad\n' > a.txt; exit 3"
expect "mutfail: exit 1" [ "$rc" -eq 1 ]
expect "mutfail: names the exit code" err_has mutfail "the mutate command failed with exit 3"
expect "mutfail: a.txt restored" a_is_good
expect "mutfail: tree clean" clean_tree

# a mutation that adds a file to git cannot be restored by checkout
mkrepo addnew
run_ng addnew "bash test.sh" "printf 'bad\n' > a.txt; echo x > added.tmp; git add added.tmp"
expect "addnew: exit 1" [ "$rc" -eq 1 ]
expect "addnew: names the file it left" err_has addnew "left in place: added.tmp"
expect "addnew: a.txt restored" a_is_good
expect "addnew: the added file is left in place" [ -e "$R/added.tmp" ]

# the trap: a signal while the red run is going
wait_for() { # wait_for <file>: up to about 10 seconds
    local i=0
    while [ ! -e "$1" ] && [ "$i" -lt 100 ]; do
        sleep 0.1
        i=$((i + 1))
    done
    [ -e "$1" ]
}

mkrepo sigext
cat >"$T/sigext-test.sh" <<EOS
n=\$(cat "$T/sigext-count" 2>/dev/null || echo 0)
echo \$((n + 1)) >"$T/sigext-count"
if [ "\$n" -ge 1 ]; then
    echo \$\$ >"$T/sigext-pid"
    touch "$T/sigext-started"
    exec sleep 30
fi
grep -q good a.txt
EOS
cd "$R"
bash "$SCRIPT" "bash $T/sigext-test.sh" "printf 'bad\n' > a.txt; echo x > new.tmp" >"$T/sigext.out" 2>"$T/sigext.err" &
pid=$!
cd - >/dev/null
if wait_for "$T/sigext-started"; then
    kill -TERM "$pid"
else
    kill -KILL "$pid" 2>/dev/null || true
fi
rc=0
wait "$pid" || rc=$?
expect "sigext: TERM during the red run: exit 143" [ "$rc" -eq 143 ]
expect "sigext: a.txt restored" a_is_good
expect "sigext: the created file is removed" [ ! -e "$R/new.tmp" ]
expect "sigext: tree clean" clean_tree
# shellcheck disable=SC2016
expect "sigext: the test process is gone" bash -c '! kill -0 "$(cat "$0")"' "$T/sigext-pid"

# the trap: the test kills negctl itself in the red run
mkrepo sigself
cat >"$T/sigself-test.sh" <<EOS
n=\$(cat "$T/sigself-count" 2>/dev/null || echo 0)
echo \$((n + 1)) >"$T/sigself-count"
if [ "\$n" -ge 1 ]; then
    kill -TERM \$PPID
    sleep 30
fi
grep -q good a.txt
EOS
run_ng sigself "bash $T/sigself-test.sh" "printf 'bad\n' > a.txt"
expect "sigself: the test kills negctl: exit 143" [ "$rc" -eq 143 ]
expect "sigself: a.txt restored" a_is_good
expect "sigself: tree clean" clean_tree

# usage and refusals outside a repo
mkrepo usage
run_ng usage "bash test.sh" ""
expect "usage: an empty mutate command: exit 64" [ "$rc" -eq 64 ]
rc=0
(cd "$R" && bash "$SCRIPT") >"$T/noargs.out" 2>"$T/noargs.err" || rc=$?
expect "usage: no arguments: exit 64" [ "$rc" -eq 64 ]
rc=0
(cd "$R" && bash "$SCRIPT" --help) >"$T/help.out" 2>&1 || rc=$?
expect "--help: exit 0" [ "$rc" -eq 0 ]
expect "--help: shows the usage line" out_has help "negctl.sh \"<test command>\" \"<mutate command>\""
mkdir -p "$T/nogit"
rc=0
(cd "$T/nogit" && bash "$SCRIPT" "true" "true") >"$T/nogit.out" 2>"$T/nogit.err" || rc=$?
expect "outside a git work tree: exit 2" [ "$rc" -eq 2 ]
expect "outside a git work tree: names the refusal" err_has nogit "REFUSED"

echo "failures: $fails"
[ "$fails" -eq 0 ]

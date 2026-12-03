#!/bin/bash
# test-agent-guard.sh - feed canned hook JSON to agent-guard.sh and check the
# exit code (2 blocks, 0 allows) and that a block names the fix. Temp git repos
# stand in for "on main" and "on a feature branch". No network. jq builds the
# JSON here; the guard itself also runs with python3 only and with neither.
# Leaves its temp dir behind (the repo never deletes); the path is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
GUARD="$PWD/scripts/agent-guard.sh"
command -v jq >/dev/null || {
    echo "test-agent-guard: jq is required to build the test JSON" >&2
    exit 2
}
T="$(mktemp -d "${TMPDIR:-/tmp}/agent-guard-test.XXXXXX")"
echo "test dir: $T"

mkrepo() { # mkrepo <dir> <branch>
    mkdir -p "$1"
    git -C "$1" init -q --template=
    git -C "$1" symbolic-ref HEAD "refs/heads/$2"
}
mkrepo "$T/on-main" main
mkrepo "$T/on-feat" feat/x
mkrepo "$T/on-evidence" pr-evidence
mkrepo "$T/on-evidence-pr" evidence/pr-12
mkdir -p "$T/not-a-repo"

fails=0
ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; fails=$((fails + 1)); }

# run_raw <json>: sets rc and writes stderr to $T/err
run_raw() {
    rc=0
    printf '%s' "$1" | bash "$GUARD" >"$T/out" 2>"$T/err" || rc=$?
}

# case_run <label> <block|allow> <cwd> <command> [stderr must contain]
case_run() {
    local label="$1" want="$2" cwd="$3" command="$4" needle="${5:-}"
    local json
    json="$(jq -n --arg c "$command" --arg d "$cwd" \
        '{hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$d,tool_input:{command:$c}}')"
    run_raw "$json"
    if [ "$want" = block ]; then
        if [ "$rc" -eq 2 ]; then ok "$label: blocked (exit 2)"; else bad "$label: expected exit 2, got $rc"; fi
        if [ -n "$needle" ]; then
            if grep -Fq -- "$needle" "$T/err"; then ok "$label: message names the fix"; else bad "$label: message lacks '$needle'"; fi
        fi
    else
        if [ "$rc" -eq 0 ]; then ok "$label: allowed (exit 0)"; else bad "$label: expected exit 0, got $rc"; fi
        if [ ! -s "$T/err" ]; then ok "$label: silent"; else bad "$label: printed to stderr"; fi
    fi
}

FEAT="$T/on-feat"
MAIN="$T/on-main"
MERGE_FIX="bash scripts/pr-merge.sh"
PUSH_FIX="open a PR from a branch"
COMMIT_FIX="git switch -c"
EVID_FIX="docs/verification/<slug>/"
EVID="$T/on-evidence"
EVIDPR="$T/on-evidence-pr"

case_run "gh pr merge" block "$FEAT" "gh pr merge 12" "$MERGE_FIX"
case_run "gh pr merge with flags" block "$FEAT" "gh pr merge 12 --squash --delete-branch" "$MERGE_FIX"
case_run "compound cd && gh pr merge" block "$FEAT" "cd x && gh pr merge 5" "$MERGE_FIX"
case_run "gh pr merge inside bash -c" block "$FEAT" "bash -c \"gh pr merge 5\"" "$MERGE_FIX"
case_run "gh pr merge after env assignment" block "$FEAT" "GH_TOKEN=x gh pr merge 5" "$MERGE_FIX"
# Known false positive: the guard fails closed on `pr merge` anywhere in a gh command, even in
# a --body string. The workaround is --body-file.
case_run "gh pr create whose body mentions gh pr merge (known false positive)" block "$FEAT" "gh pr create --title x --body \"after this, gh pr merge 5 is blocked\"" "$MERGE_FIX"
case_run "gh pr create with --body-file is the workaround" allow "$FEAT" "gh pr create --title x --body-file body.md"
case_run "gh pr comment that mentions gh pr merge (known false positive)" block "$FEAT" "gh pr comment 5 --body 'do not gh pr merge by hand'" "$MERGE_FIX"
case_run "gh issue create that mentions pr merge (known false positive)" block "$FEAT" "gh issue create --title 'pr merge' --body 'x'" "$MERGE_FIX"
case_run "gh pr create whose title only contains the word merge" allow "$FEAT" "gh pr create --title \"fix: merge helper\" --body-file b.md"
case_run "gh pr with -R before merge" block "$FEAT" "gh pr -R o/r merge 5" "$MERGE_FIX"
case_run "gh pr merge with --repo after" block "$FEAT" "gh pr merge --repo o/r 5" "$MERGE_FIX"
case_run "gh --repo then pr merge" block "$FEAT" "gh --repo o/r pr merge 5" "$MERGE_FIX"
case_run "gh pr view with -R" allow "$FEAT" "gh pr view -R o/r 5"
case_run "gh api merge endpoint" block "$FEAT" "gh api -X PUT repos/o/r/pulls/12/merge" "$MERGE_FIX"
case_run "gh api merge endpoint, quoted, with a field" block "$FEAT" "gh api --method PUT \"repos/o/r/pulls/12/merge\" -f merge_method=squash" "$MERGE_FIX"
case_run "gh api merge endpoint after a variable assignment" block "$FEAT" "GH_TOKEN=x gh api -X PUT repos/o/r/pulls/12/merge" "$MERGE_FIX"
case_run "gh api merge endpoint inside bash -c" block "$FEAT" "bash -c \"gh api -X PUT repos/o/r/pulls/12/merge\"" "$MERGE_FIX"
case_run "gh api graphql mergePullRequest" block "$FEAT" "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'" "$MERGE_FIX"
case_run "gh api graphql enablePullRequestAutoMerge" block "$FEAT" "gh api graphql -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"x\"}) { clientMutationId } }'" "$MERGE_FIX"
case_run "gh api graphql enqueuePullRequest" block "$FEAT" "gh api graphql -f query='mutation { enqueuePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'" "$MERGE_FIX"
case_run "gh api graphql mutation name in lower case" block "$FEAT" "gh api graphql -f query='mutation { mergepullrequest(input: {}) { x } }'" "$MERGE_FIX"
case_run "gh api graphql mutation name in upper case" block "$FEAT" "gh api graphql -f query='mutation { ENQUEUEPULLREQUEST(input: {}) { x } }'" "$MERGE_FIX"
case_run "gh api graphql query that only reads" allow "$FEAT" "gh api graphql -f query='query { viewer { login } }'"
case_run "gh api reads a pull request" allow "$FEAT" "gh api repos/o/r/pulls/12"
case_run "gh api reads its comments" allow "$FEAT" "gh api repos/o/r/pulls/12/comments"
case_run "gh api merge-base style path is not a PR merge" allow "$FEAT" "gh api repos/o/r/compare/main...feat/x"
case_run "pr-merge.sh is the right path" allow "$FEAT" "bash scripts/pr-merge.sh 12"
case_run "pr-merge.sh dry run" allow "$FEAT" "bash scripts/pr-merge.sh --dry-run 12"
case_run "gh pr view" allow "$FEAT" "gh pr view 12 --json state"
case_run "echo mentions gh pr merge" allow "$FEAT" "echo \"merge with gh pr merge 5\""
case_run "quoted separator does not split" allow "$FEAT" "echo \"first; gh pr merge 5\""
case_run "rg mentions git push origin main" allow "$FEAT" "rg 'git push origin main' docs"
case_run "git log --grep mentions push" allow "$FEAT" "git log --grep \"git push origin main\""

case_run "push origin main" block "$FEAT" "git push origin main" "$PUSH_FIX"
case_run "push HEAD:main" block "$FEAT" "git push origin HEAD:main" "$PUSH_FIX"
case_run "force push +main" block "$FEAT" "git push --force origin +main" "$PUSH_FIX"
case_run "push refs/heads/main" block "$FEAT" "git push origin feat/x:refs/heads/main" "$PUSH_FIX"
case_run "git -C <dir> push origin main" block "$T/not-a-repo" "git -C $FEAT push origin main" "$PUSH_FIX"
case_run "bare git push on main" block "$MAIN" "git push" "$PUSH_FIX"
case_run "git push origin on main" block "$MAIN" "git push origin" "$PUSH_FIX"
case_run "git -C <main repo> push (bare)" block "$T/not-a-repo" "git -C $MAIN push" "$PUSH_FIX"
case_run "cd <main repo> && git push" block "$T/not-a-repo" "cd $MAIN && git push" "$PUSH_FIX"
case_run "push feature branch" allow "$FEAT" "git push origin feat/x"
case_run "push -u feature branch" allow "$FEAT" "git push -u origin feat/x"
case_run "bare git push on a feature branch" allow "$FEAT" "git push"
case_run "push dry run to main" allow "$FEAT" "git push --dry-run origin main"
case_run "push main:feature (source is main)" allow "$FEAT" "git push origin main:feat/y"
case_run "push tags from main" allow "$MAIN" "git push --tags"

case_run "push origin pr-evidence" block "$FEAT" "git push origin pr-evidence" "$EVID_FIX"
case_run "push HEAD:pr-evidence" block "$FEAT" "git push origin HEAD:pr-evidence" "$EVID_FIX"
case_run "force push +pr-evidence" block "$FEAT" "git push --force origin +pr-evidence" "$EVID_FIX"
case_run "push refs/heads/pr-evidence" block "$FEAT" "git push origin feat/x:refs/heads/pr-evidence" "$EVID_FIX"
case_run "push evidence/pr-12" block "$FEAT" "git push -u origin evidence/pr-12" "$EVID_FIX"
case_run "push HEAD:evidence/pr-12" block "$FEAT" "git push origin HEAD:evidence/pr-12" "$EVID_FIX"
case_run "delete pr-evidence" block "$FEAT" "git push origin :pr-evidence" "$EVID_FIX"
case_run "evidence push after cd" block "$T/not-a-repo" "cd $FEAT && git push origin HEAD:pr-evidence" "$EVID_FIX"
case_run "evidence push inside bash -c" block "$FEAT" "bash -c \"git push origin HEAD:pr-evidence\"" "$EVID_FIX"
case_run "message names the PR body link" block "$FEAT" "git push origin pr-evidence" "head sha"
case_run "bare git push on pr-evidence" block "$EVID" "git push" "$EVID_FIX"
case_run "bare git push on evidence/pr-12" block "$EVIDPR" "git push" "$EVID_FIX"
case_run "push HEAD while on pr-evidence" block "$EVID" "git push origin HEAD" "$EVID_FIX"
case_run "push a branch whose name only contains evidence" allow "$FEAT" "git push -u origin feat/evidence-check"
case_run "push pr-evidence-check branch" allow "$FEAT" "git push -u origin chore/pr-evidence-check"
case_run "evidence push dry run" allow "$FEAT" "git push --dry-run origin pr-evidence"
case_run "fetch pr-evidence" allow "$FEAT" "git fetch origin pr-evidence"
case_run "log mentions git push origin pr-evidence" allow "$FEAT" "git log --grep \"git push origin pr-evidence\""

case_run "commit on main" block "$MAIN" "git commit -m x" "$COMMIT_FIX"
case_run "add and commit with message file on main" block "$MAIN" "git add a && git commit -F msg.txt" "$COMMIT_FIX"
case_run "git -C <main repo> commit" block "$T/not-a-repo" "git -C $MAIN commit -m x" "$COMMIT_FIX"
case_run "commit on a feature branch" allow "$FEAT" "git commit -m \"docs: mention gh pr merge\""
case_run "commit message from heredoc names gh pr merge" allow "$FEAT" "git commit -F - <<EOF
docs: say gh pr merge is blocked
gh pr merge 5
EOF"
case_run "switch to a branch, then commit, from main" allow "$MAIN" "git switch -c feat/y && git commit -m x"
case_run "path checkout from main, then commit, on a feature branch" allow "$FEAT" "git checkout main -- README.md && git commit -m x"
case_run "path checkout with a tree-ish and several paths" allow "$FEAT" "git checkout main -- a.txt b.txt && git add a.txt && git commit -m x"
case_run "restore-style checkout with only --" allow "$FEAT" "git checkout -- README.md && git commit -m x"
case_run "a real checkout of main, then commit" block "$FEAT" "git checkout main && git commit -m x" "$COMMIT_FIX"
case_run "switch to main and back with switch -, then commit" allow "$FEAT" "git switch main && git status && git switch - && git commit -m x"
case_run "checkout main and back with checkout -, then commit" allow "$FEAT" "git checkout main && git checkout - && git commit -m x"
case_run "switch to main, no way back, then commit" block "$FEAT" "git switch main && git commit -m x" "$COMMIT_FIX"
case_run "switch - from main reads the real branch (main): commit blocked" block "$MAIN" "git switch - && git commit -m x" "$COMMIT_FIX"
case_run "checkout main with -- and no path, then commit" block "$FEAT" "git checkout main -- && git commit -m x" "$COMMIT_FIX"
case_run "checkout main with a trailing -- before the next command" block "$FEAT" "git checkout main -- ; git commit -m x" "$COMMIT_FIX"
case_run "checkout -B main with a path after --" block "$FEAT" "git checkout -B main -- f.txt && git commit -m x" "$COMMIT_FIX"
case_run "checkout -b to a feature branch with a path after --" allow "$FEAT" "git checkout -b feat/y -- f.txt && git commit -m x"
case_run "checkout --orphan main, then commit" block "$FEAT" "git checkout --orphan main && git commit -m x" "$COMMIT_FIX"
case_run "switch main, switch other, switch -, then commit (back on main)" block "$FEAT" "git switch main && git switch other && git switch - && git commit -m x" "$COMMIT_FIX"
case_run "checkout main, checkout other, checkout -, then commit (back on main)" block "$FEAT" "git checkout main && git checkout other && git checkout - && git commit -m x" "$COMMIT_FIX"
case_run "switch other, switch -, then commit (back on the feature branch)" allow "$FEAT" "git switch other && git switch - && git commit -m x"
case_run "from main: switch to a feature branch and back, then commit" block "$MAIN" "git switch feat/y && git switch - && git commit -m x" "$COMMIT_FIX"
case_run "from main: switch to a feature branch, then commit" allow "$MAIN" "git switch feat/y && git commit -m x"
case_run "commit outside a repo" allow "$T/not-a-repo" "git commit -m x"
case_run "git status on main" allow "$MAIN" "git status"
case_run "plain command" allow "$FEAT" "ls -la"

# Bad input never traps a session.
run_raw '{not json'
if [ "$rc" -eq 0 ]; then ok "malformed JSON: allowed (exit 0)"; else bad "malformed JSON: expected exit 0, got $rc"; fi
run_raw ''
if [ "$rc" -eq 0 ]; then ok "empty input: allowed (exit 0)"; else bad "empty input: expected exit 0, got $rc"; fi
run_raw '{"tool_name":"Bash","tool_input":{}}'
if [ "$rc" -eq 0 ]; then ok "no command field: allowed (exit 0)"; else bad "no command field: expected exit 0, got $rc"; fi

# Parser fallbacks: a PATH with only the tools the guard and git need.
mkbin() { # mkbin <dir> <tool>...
    local d="$1" t p
    shift
    mkdir -p "$d"
    for t in "$@"; do
        p="$(command -v "$t" 2>/dev/null || true)"
        [ -z "$p" ] || ln -sf "$p" "$d/$t"
    done
}
BLOCK_JSON="$(jq -n --arg d "$FEAT" '{tool_name:"Bash",cwd:$d,tool_input:{command:"gh pr merge 5"}}')"

mkbin "$T/bin-py" bash cat awk tr git dirname env python3
if PATH="$T/bin-py" python3 -c 'import json' >/dev/null 2>&1; then
    rc=0
    printf '%s' "$BLOCK_JSON" | PATH="$T/bin-py" bash "$GUARD" >"$T/out" 2>"$T/err" || rc=$?
    if [ "$rc" -eq 2 ] && grep -Fq "$MERGE_FIX" "$T/err"; then ok "python3 only: blocks and names the fix"; else bad "python3 only: rc $rc"; fi
else
    echo "skipped: python3 does not run from a bare PATH here"
fi

mkbin "$T/bin-none" bash cat awk tr git dirname env
rc=0
printf '%s' "$BLOCK_JSON" | PATH="$T/bin-none" bash "$GUARD" >"$T/out" 2>"$T/err" || rc=$?
if [ "$rc" -eq 0 ] && grep -Fq "neither jq nor python3" "$T/err"; then ok "no parser: allowed with a note"; else bad "no parser: rc $rc"; fi

echo "failures: $fails"
[ "$fails" -eq 0 ]

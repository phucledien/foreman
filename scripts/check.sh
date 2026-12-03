#!/bin/bash
# check.sh - the one local command before a push. Needs no plugin.
#
#   bash scripts/check.sh          doc links, the secret scan, PR shape, the script tests for
#                                  the scripts you changed, and the heavier commands to run yourself
#   bash scripts/check.sh --all    also every script test and scripts/test.sh (the project
#                                  tests); a note, not a failure, until scripts/test.sh exists
#   bash scripts/check.sh --help
#
# PR shape reads commits, so commit first. The base is the merge base with
# origin/main (CHECK_BASE_REF changes the ref). The title and body come from the
# open PR when gh finds one. Else the title is the first commit subject on the
# branch and the body is empty. CHECK_PR_TITLE and CHECK_PR_BODY override
# both, for a PR you have not opened yet.
# The ignored paths below are the paths-ignore list .github/workflows/ci.yml must
# carry (the test jobs skip a PR that changes only those). test-check.sh pins
# them, and compares them with ci.yml once that file exists. bash 3.2 safe.
# Exit 0 all clear, 1 a check failed, 2 bad usage or no base ref.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

all=0
case "${1-}" in
--all) all=1 ;;
-h | --help)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
"") ;;
*)
    echo "check: unknown option $1 (use --all or --help)" >&2
    exit 2
    ;;
esac

fails=0
ok() { printf 'ok    %s\n' "$1"; }
note() { printf 'note  %s\n' "$1"; }
fail() { # fail <reason> <fix>
    printf 'FAIL  %s\n      fix: %s\n' "$1" "$2"
    fails=$((fails + 1))
}

base_ref="${CHECK_BASE_REF:-origin/main}"
if ! BASE_SHA="$(git merge-base "$base_ref" HEAD 2>/dev/null)"; then
    echo "check: no merge base with $base_ref. Run: git fetch origin main" >&2
    exit 2
fi
HEAD_SHA="$(git rev-parse HEAD)"
files="$(git diff --name-only "$BASE_SHA...$HEAD_SHA")"

if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
    note "uncommitted changes are not checked: PR shape reads commits, so commit first"
fi
if [ -z "$files" ]; then
    note "no committed change against $base_ref yet"
fi

# run_script <label> <fix> <script> [args]: one script, its last output line on success
run_script() {
    local label="$1" fixtext="$2" out
    shift 2
    if out="$(bash "$@" 2>&1)"; then
        ok "$label ($(printf '%s\n' "$out" | tail -n 1))"
    else
        printf '%s\n' "$out" | tail -n 15
        fail "$label failed" "$fixtext"
    fi
}

# 1. every relative link in a tracked doc resolves
if out="$(bash scripts/check-doc-links.sh 2>&1)"; then
    ok "$(printf '%s\n' "$out" | tail -n 1)"
else
    printf '%s\n' "$out"
    fail "doc links: a relative link in a doc points at nothing" \
        "fix each file:line: target above (a moved doc needs its links updated), rerun bash scripts/check-doc-links.sh"
fi

# 2. no line this branch adds is shaped like a key or a token
if [ -z "$files" ]; then
    ok "secret-scan: skipped, no commits on this branch"
elif out="$(bash scripts/secret-scan.sh "$BASE_SHA" "$HEAD_SHA" 2>&1)"; then
    ok "$(printf '%s\n' "$out" | tail -n 1)"
else
    printf '%s\n' "$out"
    fail "secret-scan: a line this branch adds looks like a secret" \
        "do what the fix line above says, commit, rerun bash scripts/secret-scan.sh"
fi

# 3. PR shape, with the same inputs CI gives it
title="${CHECK_PR_TITLE-}"
body="${CHECK_PR_BODY-}"
have_pr=0
if [ -z "${CHECK_PR_TITLE-}${CHECK_PR_BODY-}" ] && command -v gh >/dev/null 2>&1; then
    if t="$(gh pr view --json title --jq .title 2>/dev/null)" && [ -n "$t" ]; then
        title="$t"
        body="$(gh pr view --json body --jq .body 2>/dev/null || true)"
        have_pr=1
    fi
fi
if [ "$have_pr" -eq 1 ]; then
    note "title and body come from the open PR"
else
    if [ -z "${CHECK_PR_TITLE-}" ]; then
        title="$(git log --reverse --format=%s "$BASE_SHA..$HEAD_SHA" | sed -n 1p)"
        note "no open PR found: the title is the first commit subject; the PR body is read in CI"
    else
        note "no open PR read: the title and body are the CHECK_PR_TITLE and CHECK_PR_BODY values"
    fi
fi
if [ -z "$files" ]; then
    ok "pr-shape: skipped, no commits on this branch"
elif PR_TITLE="$title" PR_BODY="$body" BASE_SHA="$BASE_SHA" HEAD_SHA="$HEAD_SHA" bash scripts/pr-shape.sh; then
    :
else
    fails=$((fails + 1))
fi

# 4. the script tests that cover the scripts you changed (all of them with --all)
tests=""
add_test() {
    case " $tests " in *" $1 "*) return 0 ;; esac
    [ -f "$1" ] || return 0
    if [ -n "${CHECK_SH_NESTED-}" ] && [ "$1" = "scripts/test-check.sh" ]; then return 0; fi
    tests="$tests $1"
}
while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
    scripts/test-*.sh) add_test "$f" ;;
    scripts/check.sh | scripts/agent-lessons.sh | .claude/memory/* | .claude/settings.json) add_test scripts/test-check.sh ;;
    scripts/*.sh) add_test "scripts/test-${f#scripts/}" ;;
    .githooks/*) add_test scripts/test-githooks.sh ;;
    esac
done <<EOF
$files
EOF
if [ "$all" -eq 1 ]; then
    for f in scripts/test-*.sh; do add_test "$f"; done
fi
if [ -z "$tests" ]; then
    ok "script tests: none cover the changed scripts"
fi
for t in $tests; do
    run_script "script test: $t" "read the FAIL lines above, fix the script or the test, rerun bash $t" "$t"
done

# 5. a changed workflow gets actionlint
if printf '%s\n' "$files" | grep -Eq '^\.github/workflows/'; then
    if command -v actionlint >/dev/null 2>&1; then
        if out="$(actionlint 2>&1)"; then
            ok "actionlint: clean"
        else
            printf '%s\n' "$out"
            fail "actionlint: findings in a workflow" "fix each finding above and rerun actionlint"
        fi
    else
        note "a workflow changed and actionlint is not installed: run it where it is"
    fi
fi

# 6. the project tests. ignored_re is the paths-ignore list ci.yml must carry: a PR
# that changes only those paths skips the test jobs. Source under apps/ or
# packages/ outside that list needs scripts/test.sh.
ignored_re='(^|/)[^/]*\.md$|^docs/|^LICENSE$|^\.github/ISSUE_TEMPLATE/'
src_re='^(apps|packages)/'
needs_tests=0
if [ -n "$files" ] && printf '%s\n' "$files" | grep -Ev "$ignored_re" | grep -Eq "$src_re"; then needs_tests=1; fi
if [ "$all" -eq 1 ]; then
    if [ ! -f scripts/test.sh ]; then
        note "scripts/test.sh: skipped, it does not exist yet"
    else
        printf 'run   scripts/test.sh\n'
        if bash scripts/test.sh; then
            ok "scripts/test.sh"
        else
            fail "scripts/test.sh failed" "read the first red test above, fix it, rerun: bash scripts/test.sh"
        fi
    fi
fi

echo "Run these yourself for the paths you changed:"
shown=0
show() {
    printf '  %s\n' "$1"
    shown=1
}
if [ "$needs_tests" -eq 1 ] && [ "$all" -eq 0 ]; then
    show "scripts/test.sh (the project tests CI runs)"
fi
[ "$shown" -eq 1 ] || echo "  none: the changed paths need no project test run"

echo "check: $fails failed"
[ "$fails" -eq 0 ]

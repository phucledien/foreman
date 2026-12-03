#!/bin/bash
# test-pr-merge.sh - run pr-merge.sh against a fake gh that serves canned PR
# JSON per case. The fake runs the script's --jq expression through jq, so jq
# must be on PATH here (pr-merge.sh itself needs gh and git). The stale-rules
# check runs real git against throwaway repos built in the temp dir (a local
# bare "origin" each), never the real repo history. No network.
# Leaves its temp dir behind (the repo never deletes); the path is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
SCRIPT="$PWD/scripts/pr-merge.sh"
command -v jq >/dev/null || {
    echo "test-pr-merge: jq is required for the fake gh" >&2
    exit 2
}
T="$(mktemp -d "${TMPDIR:-/tmp}/pr-merge-test.XXXXXX")"
echo "test dir: $T"

mkdir -p "$T/bin"
# fake gh: the pulls/<n> read, `pr view` and `pr merge` fail with a rate limit while
# $T/title-rl, $T/view-rl and $T/merge-rl exist, and $T/merge-rl-after first marks the PR
# merged ($T/merged-flag, read back as .merged); every call fails with a GitHub rate limit message while $T/rl-left holds a
# count above 0 (it counts down); `api repos/{owner}/{repo}/pulls/<n>` serves the title and
# body of the case through --jq and fails while $T/title-fail exists; `api --paginate
# repos/{owner}/{repo}/pulls?...` serves $T/list.json as REST (author as user) through --jq
# and fails while $T/list-fail exists;
# `pr view` serves $T/case.json through the --jq expression, except
# that the Nth `pr view` call serves $T/seq-N.json when that file exists (a
# rollup that changes between polls) and `pr view <n>` serves $T/case-<n>.json
# when that file exists (a list of PRs that differ); `pr merge` is
# only recorded; `pr update-branch 7` moves refs/pull/7/head of the stale
# fixture to its merged head (what GitHub does) and fails with a gh-style error
# while $T/update-fail exists.
cat > "$T/bin/gh" <<EOF
#!/bin/bash
echo "gh \$*" >> "$T/calls"
left="\$(cat "$T/rl-left" 2>/dev/null || echo 0)"
if [ "\$left" -gt 0 ]; then
    echo \$((left - 1)) > "$T/rl-left"
    echo "GraphQL: API rate limit exceeded for user ID 1." >&2
    exit 1
fi
if [ "\$1" = "api" ]; then
    expr=""
    path=""
    while [ \$# -gt 0 ]; do
        case "\$1" in
        --jq) expr="\$2"; shift ;;
        repos/*) path="\$1" ;;
        esac
        shift
    done
    case "\$path" in
    "repos/{owner}/{repo}/pulls?"*)
        if [ -f "$T/list-fail" ]; then exit 1; fi
        jq -r "map(. + {user: .author}) | \$expr" "$T/list.json"
        ;;
    "repos/{owner}/{repo}/pulls/"*)
        if [ -f "$T/title-fail" ]; then exit 1; fi
        if [ -f "$T/title-rl" ]; then echo "gh: API rate limit exceeded for user ID 1. (HTTP 403)" >&2; exit 1; fi
        num="\${path##*/}"
        src="$T/case.json"
        if [ -f "$T/case-\$num.json" ]; then src="$T/case-\$num.json"; fi
        mj=false
        if [ -f "$T/merged-flag" ]; then mj=true; fi
        jq -r "{title, body, merged: \$mj} | \$expr" "\$src"
        ;;
    *) exit 1 ;;
    esac
    exit
fi
if [ "\$1 \$2" = "pr view" ]; then
    if [ -f "$T/view-rl" ]; then echo "GraphQL: API rate limit exceeded for user ID 1." >&2; exit 1; fi
    num="\$3"
    expr=""
    while [ \$# -gt 0 ]; do
        if [ "\$1" = "--jq" ]; then expr="\$2"; fi
        shift
    done
    n=\$(grep -c '^gh pr view' "$T/calls")
    src="$T/case.json"
    if [ -f "$T/seq-\$n.json" ]; then src="$T/seq-\$n.json"; fi
    if [ -f "$T/case-\$num.json" ]; then src="$T/case-\$num.json"; fi
    jq -r "\$expr" "\$src"
elif [ "\$1 \$2" = "pr merge" ]; then
    if [ -f "$T/merge-rl-after" ]; then touch "$T/merged-flag"; fi
    if [ -f "$T/merge-rl" ] || [ -f "$T/merge-rl-after" ]; then echo "GraphQL: API rate limit exceeded for user ID 1." >&2; exit 1; fi
    exit 0
elif [ "\$1 \$2" = "pr update-branch" ]; then
    if [ -f "$T/update-fail" ]; then
        echo "GraphQL: Head branch is from a fork (updateBranch)" >&2
        exit 1
    fi
    git --git-dir="$T/stale.git" update-ref refs/pull/7/head "\$(cat "$T/stale.head2")"
else
    exit 1
fi
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

CHK_OK='{"__typename":"CheckRun","name":"pr-shape","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"ci / test","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"ci / release","status":"COMPLETED","conclusion":"SKIPPED"}'
CHK_FAIL='{"__typename":"CheckRun","name":"pr-shape","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"ci / test","status":"COMPLETED","conclusion":"FAILURE"},{"__typename":"CheckRun","name":"ci / release","status":"COMPLETED","conclusion":"SKIPPED"}'
CHK_PEND='{"__typename":"CheckRun","name":"pr-shape","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"ci / test","status":"IN_PROGRESS","conclusion":""}'
# A code change and a documentation-only change (the paths ci.yml ignores).
FILE_PLAIN='{"path":"docs/STATES.md"},{"path":"apps/mac/App/AppDelegate.swift"}'
FILE_DOCS='{"path":"docs/STATES.md"},{"path":"README.md"},{"path":".github/ISSUE_TEMPLATE/task.yml"},{"path":"LICENSE"}'
FILE_SCRIPT='{"path":"scripts/test.sh"}'
REV_NONE=''

# Throwaway git fixtures for the stale-rules check. Each has a bare origin and a
# clone that has only main, so the script must fetch the PR head from
# refs/pull/7/head. History: base, then a rule commit (scripts/pr-shape.sh), then
# the PR head. Fixed dates keep the shas equal across fixtures.
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z"
g() { git -c init.templateDir= -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
# mkfix <name> <variant>: fresh (main holds the rule commit, the head is above it),
# stale (main moved on with a newer .github/workflows/ci.yml commit the head lacks;
# it also records head2, the PR head after main is merged into it),
# docsonly (main moved on with newer AGENTS.md and scripts/pr-merge.sh commits, which
# are no CI rules), own (the head itself changes scripts/pr-shape.sh), nohead
# (origin has no refs/pull/7/head)
mkfix() {
    local name="$1" variant="$2" o="$T/$1.git" s="$T/$1-seed"
    g init -q --bare -b main "$o"
    g init -q -b main "$s"
    (
        cd "$s"
        mkdir -p scripts docs .github/workflows
        echo a > README.md
        echo a > scripts/pr-shape.sh
        echo a > AGENTS.md
        echo a > scripts/pr-merge.sh
        if [ "$variant" = local ] || [ "$variant" = localbehind ]; then
            # shellcheck disable=SC2016
            printf '#!/bin/bash\necho "check $* title=$CHECK_PR_TITLE" >> "%s/checkcalls"\n[ ! -f "%s/check-fail" ]\n' "$T" "$T" > scripts/check.sh
        else
            echo a > .github/workflows/ci.yml
        fi
        g add -A
        g commit -q -m base
        echo b >> scripts/pr-shape.sh
        g add -A
        g commit -q -m "rule: pr-shape evidence check"
        g remote add origin "$o"
        g push -q origin main
        g checkout -q -b pr
        if [ "$variant" = own ]; then echo c >> scripts/pr-shape.sh; else echo c > docs/x.md; fi
        g add -A
        g commit -q -m "the PR"
        git rev-parse HEAD > "$T/$name.head"
        [ "$variant" = nohead ] || g push -q origin pr:refs/pull/7/head
        g checkout -q main
        if [ "$variant" = stale ]; then
            echo b >> .github/workflows/ci.yml
            g add -A
            g commit -q -m "rule: ci path filter"
            g push -q origin main
            g checkout -q -b merged pr
            g merge -q --no-edit main
            git rev-parse HEAD > "$T/$name.head2"
            g push -q origin merged:refs/heads/merged
            g checkout -q main
        fi
        if [ "$variant" = localbehind ]; then
            echo b >> README.md
            g add -A
            g commit -q -m "docs: main moved on"
            g push -q origin main
        fi
        if [ "$variant" = docsonly ]; then
            echo b >> AGENTS.md
            echo b >> scripts/pr-merge.sh
            g add -A
            g commit -q -m "docs: AGENTS and guard edit"
            g push -q origin main
        fi
    )
    g clone -q "$o" "$T/$name"
}
mkfix fresh fresh
mkfix stale stale
mkfix docsonly docsonly
mkfix own own
mkfix nohead nohead
mkfix local local
mkfix localbehind localbehind
g clone -q "$T/local.git" "$T/localnofetch"
git -C "$T/localnofetch" remote set-url origin "$T/missing.git"
g clone -q "$T/fresh.git" "$T/nofetch"
git -C "$T/nofetch" remote set-url origin "$T/missing.git"
mkdir -p "$T/plain"
RUN_DIR="$T/fresh"

HEAD_SHA="$(cat "$T/fresh.head")"
OWN_HEAD_SHA="$(cat "$T/own.head")"
HEAD2_SHA="$(cat "$T/stale.head2")"
OTHER_SHA=2222222222222222222222222222222222222222

# mkcase_at <file> <isDraft> <mergeable> <checks> <files> <reviews>
mkcase_at() {
    local file="$1"
    shift
    printf '{"title":"fix: the title","body":"the body","isDraft":%s,"mergeable":"%s","author":{"login":"%s"},"statusCheckRollup":[%s],"files":[%s],"reviews":[%s],"headRefOid":"%s"}\n' \
        "$1" "$2" "${CASE_AUTHOR:-author}" "$3" "$4" "$5" "${CASE_HEAD-$HEAD_SHA}" > "$file"
}
# mkcase <isDraft> <mergeable> <checks> <files> <reviews>: what every pr view serves;
# it also drops the sequence of the case before. Call mkseq after it.
mkcase() {
    rm -f "$T"/seq-*.json
    mkcase_at "$T/case.json" "$@"
}
# mkseq <N> <isDraft> <mergeable> <checks> <files> <reviews>: what the Nth pr view serves
mkseq() {
    local n="$1"
    shift
    mkcase_at "$T/seq-$n.json" "$@"
}

fails=0
ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; fails=$((fails + 1)); }
expect() { # expect <label> <condition command...>
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then ok "$label"; else bad "$label"; fi
}

merged() { grep -qx "gh pr merge 7 --squash --delete-branch --match-head-commit $HEAD_SHA" "$T/calls"; }
not_merged() { ! grep -q "^gh pr merge" "$T/calls"; }
no_update() { ! grep -q "^gh pr update-branch" "$T/calls"; }
update_before_merge() {
    local u m
    u="$(grep -n "^gh pr update-branch" "$T/calls" | cut -d: -f1 | sed -n 1p)"
    m="$(grep -n "^gh pr merge" "$T/calls" | cut -d: -f1 | sed -n 1p)"
    [ -n "$u" ] && [ -n "$m" ] && [ "$u" -lt "$m" ]
}
views_are() { [ "$(grep -c '^gh pr view' "$T/calls")" -eq "$1" ]; }
calls_are() { [ "$(grep -c '^gh ' "$T/calls")" -eq "$1" ]; }

# Polls in the --wait tests run fast.
export PR_MERGE_POLL_SECS=0.1
export PR_MERGE_RETRY_SECS="0 0"

# run <name> <args...>: fresh call log, output in $T/out-<name>, exit code in $rc;
# it runs in $RUN_DIR (the fresh fixture unless the call sets another)
run() {
    local name="$1"
    shift
    : >| "$T/calls"
    rc=0
    (cd "$RUN_DIR" && bash "$SCRIPT" "$@") >"$T/out-$name" 2>&1 || rc=$?
}

mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run green 7
expect "green merges: exit 0" [ "$rc" -eq 0 ]
expect "green merges: squash and delete-branch call recorded" merged

mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run docs 7
expect "ci / release skipped on a PR counts as passing" merged

mkcase false MERGEABLE "" "$FILE_DOCS" "$REV_NONE"
run docsonlypr 7
expect "docs-only PR (every path ignored by ci.yml), no checks: merges" merged

mkcase false MERGEABLE "$CHK_FAIL" "$FILE_DOCS" "$REV_NONE"
run docsonlyred 7
expect "docs-only PR with a failing check: refused" [ "$rc" -eq 1 ]

mkcase false MERGEABLE "" "$FILE_SCRIPT" "$REV_NONE"
run scriptnochecks 7
expect "a script change with no checks is refused: code, not docs" [ "$rc" -eq 1 ]

mkcase false MERGEABLE '{"__typename":"CheckRun","name":"ci / test","status":"COMPLETED","conclusion":"SUCCESS"}' "$FILE_PLAIN" "$REV_NONE"
run noshape 7
expect "code PR whose pr-shape never ran: refused" [ "$rc" -eq 1 ]
expect "code PR whose pr-shape never ran: names it" grep -q "not run yet): pr-shape" "$T/out-noshape"
expect "code PR whose pr-shape never ran: no merge call" not_merged

mkcase false MERGEABLE '{"__typename":"CheckRun","name":"pr-shape","status":"COMPLETED","conclusion":"SUCCESS"}' "$FILE_PLAIN" "$REV_NONE"
run notest 7
expect "code PR whose ci / test never ran: refused" [ "$rc" -eq 1 ]
expect "code PR whose ci / test never ran: names it" grep -q "not run yet): ci / test" "$T/out-notest"

mkcase false MERGEABLE "" "$FILE_PLAIN" "$REV_NONE"
run nochecks 7
expect "zero checks is refused: exit 1" [ "$rc" -eq 1 ]
expect "zero checks is refused: names the required checks" grep -q "required check has not passed" "$T/out-nochecks"
expect "zero checks is refused: no merge call" not_merged

mkcase true MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run draft 7
expect "draft refused: exit 1" [ "$rc" -eq 1 ]
expect "draft refused: says draft" grep -q "is a draft" "$T/out-draft"
expect "draft refused: no merge call" not_merged

mkcase false MERGEABLE "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
run failing 7
expect "failing check refused: exit 1" [ "$rc" -eq 1 ]
expect "failing check refused: names the check" grep -q "failing check: ci / test" "$T/out-failing"
expect "failing check refused: no merge call" not_merged

mkcase false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
run pending 7
expect "pending check refused: exit 1" [ "$rc" -eq 1 ]
expect "pending check refused: names the check" grep -q "pending check: ci / test" "$T/out-pending"
expect "pending check refused: no merge call" not_merged

mkcase false CONFLICTING "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run conflict 7
expect "conflict refused: exit 1" [ "$rc" -eq 1 ]
expect "conflict refused: says conflicts" grep -q "merge conflicts" "$T/out-conflict"
expect "conflict refused: no merge call" not_merged

mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run dry --dry-run 7
expect "dry-run on green: exit 0" [ "$rc" -eq 0 ]
expect "dry-run on green: says dry run" grep -q "dry run" "$T/out-dry"
expect "dry-run on green: no merge call" not_merged

run help --help
expect "--help prints usage: exit 0" [ "$rc" -eq 0 ]
expect "--help prints usage: shows the dry-run flag" grep -q -- "--dry-run" "$T/out-help"

run badarg abc
expect "a non-number is refused: exit 2" [ "$rc" -eq 2 ]

# --wait: poll the PR's own rollup until nothing is pending, then judge as usual.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
mkseq 2 false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
run waitgreen --wait 7
expect "wait, pending then green: exit 0" [ "$rc" -eq 0 ]
expect "wait, pending then green: merge call recorded" merged
expect "wait, pending then green: read the PR three times" views_are 3
expect "wait, pending then green: progress line counts pending checks" grep -q "waiting on 1 pending check" "$T/out-waitgreen"

# Right after a push no check has registered: an empty rollup is still a wait.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false MERGEABLE "" "$FILE_PLAIN" "$REV_NONE"
run waitempty --wait 7
expect "wait, no checks yet then green: exit 0" [ "$rc" -eq 0 ]
expect "wait, no checks yet then green: merge call recorded" merged
expect "wait, no checks yet then green: read the PR twice" views_are 2
expect "wait, no checks yet then green: says why it waits" grep -q "not registered yet: pr-shape,ci / test" "$T/out-waitempty"

# Right after a push GitHub has not computed mergeability: UNKNOWN is a wait too.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false UNKNOWN "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkseq 2 false UNKNOWN "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run waitunknown --wait 7
expect "wait, mergeability UNKNOWN then MERGEABLE: exit 0" [ "$rc" -eq 0 ]
expect "wait, mergeability UNKNOWN then MERGEABLE: merge call recorded" merged
expect "wait, mergeability UNKNOWN then MERGEABLE: read the PR three times" views_are 3
expect "wait, mergeability UNKNOWN then MERGEABLE: says why it waits" grep -q "mergeability UNKNOWN" "$T/out-waitunknown"

mkcase false UNKNOWN "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run waitunknowntimeout --wait --timeout 1 7
expect "wait, mergeability stays UNKNOWN: exit 1" [ "$rc" -eq 1 ]
expect "wait, mergeability stays UNKNOWN: timeout line names it" grep -q "timed out after 1s waiting on #7, still pending: (mergeability UNKNOWN)" "$T/out-waitunknowntimeout"
expect "wait, mergeability stays UNKNOWN: no merge call" not_merged

mkcase false MERGEABLE "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false UNKNOWN "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
run waitunknownred --wait 7
expect "wait, UNKNOWN with a failing check: refused at once, read once" views_are 1
expect "wait, UNKNOWN with a failing check: names the failing check" grep -q "failing check: ci / test" "$T/out-waitunknownred"

mkcase false UNKNOWN "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run nowaitunknown 7
expect "no wait, mergeability UNKNOWN: refused, exit 1" [ "$rc" -eq 1 ]
expect "no wait, mergeability UNKNOWN: says try again" grep -q "mergeability is UNKNOWN, try again in a minute" "$T/out-nowaitunknown"
expect "no wait, mergeability UNKNOWN: a single gh call" calls_are 1

mkcase false MERGEABLE "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
run waitred --wait 7
expect "wait, pending then red: exit 1" [ "$rc" -eq 1 ]
expect "wait, pending then red: names the failing check" grep -q "failing check: ci / test" "$T/out-waitred"
expect "wait, pending then red: no merge call" not_merged
expect "wait, pending then red: read the PR twice" views_are 2

mkcase false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
run waittimeout --wait --timeout 1 7
expect "wait that never finishes: exit 1" [ "$rc" -eq 1 ]
expect "wait that never finishes: no merge call" not_merged
expect "wait timeout line names the pending check" grep -q "timed out after 1s waiting on #7, still pending: ci / test" "$T/out-waittimeout"
expect "wait timeout line one is the pending line" bash -c "tail -n 2 '$T/out-waittimeout' | head -n 1 | grep -q 'still pending: ci / test'"
expect "wait timeout line two is the fix" bash -c "tail -n 1 '$T/out-waittimeout' | grep -q 'gh run cancel <id>, then gh run rerun <id>'"

mkcase true MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
run waitdraft --wait 7
expect "wait on a draft: exit 1" [ "$rc" -eq 1 ]
expect "wait on a draft: says draft" grep -q "is a draft" "$T/out-waitdraft"
expect "wait on a draft: read the PR once, no polling" views_are 1
expect "wait on a draft: no progress line" bash -c "! grep -q 'waiting on' '$T/out-waitdraft'"
expect "wait on a draft: no merge call" not_merged

mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run nowaitcalls 7
expect "no flag: one pr view and one pr merge, nothing else" calls_are 2
mkcase false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
run nowaitpending 7
expect "no flag on a pending PR: refused with a single gh call" calls_are 1
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run waitnopending --wait 7
expect "wait on a PR with nothing pending: one pr view, then the merge" calls_are 2

mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
run waitdry --dry-run --wait 7
expect "dry-run with wait: exit 0" [ "$rc" -eq 0 ]
expect "dry-run with wait: waited, read the PR twice" views_are 2
expect "dry-run with wait: says dry run" grep -q "dry run" "$T/out-waitdry"
expect "dry-run with wait: no merge call" not_merged

run timeoutalone --timeout 5 7
expect "--timeout without --wait is refused: exit 2" [ "$rc" -eq 2 ]
run timeoutbad --wait --timeout abc 7
expect "--timeout with a non-number is refused: exit 2" [ "$rc" -eq 2 ]
run helpwait --help
expect "--help shows the wait flag" grep -q -- "--wait" "$T/out-helpwait"

# The merge is pinned to the head the script judged.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run pin 7
expect "merge call carries --match-head-commit with the checked sha" merged
expect "merge call is not unpinned" bash -c "! grep -qx 'gh pr merge 7 --squash --delete-branch' '$T/calls'"

# --wait pins the head of the final poll, not the first read.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
CASE_HEAD=$OTHER_SHA mkseq 1 false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
run pinwait --wait 7
expect "wait: merge is pinned to the head of the last poll, not the first" merged

# The kit exports the head it gated.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
KIT_MERGE_HEAD_COMMIT=$OTHER_SHA run kitdiff 7
expect "kit head that differs: exit 1" [ "$rc" -eq 1 ]
expect "kit head that differs: says nothing merged" grep -q "nothing merged" "$T/out-kitdiff"
expect "kit head that differs: no merge call" not_merged

KIT_MERGE_HEAD_COMMIT=$HEAD_SHA run kitsame 7
expect "kit head that matches: exit 0" [ "$rc" -eq 0 ]
expect "kit head that matches: pinned merge call recorded" merged

KIT_MERGE_HEAD_COMMIT=$OTHER_SHA run kitwait --wait 7
expect "kit head that differs, with wait: exit 1" [ "$rc" -eq 1 ]
expect "kit head that differs, with wait: no merge call" not_merged

CASE_HEAD="" mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run nohead 7
expect "no head reported: exit 1" [ "$rc" -eq 1 ]
expect "no head reported: no merge call" not_merged

# Only the newest entry of each check name counts. The rollup is not in time order.
# ent <name> <status> <conclusion> <startedAt> [completedAt]
ent() {
    printf '{"__typename":"CheckRun","name":"%s","status":"%s","conclusion":"%s","startedAt":"%s","completedAt":"%s"}' \
        "$1" "$2" "$3" "$4" "${5:-$4}"
}
J() { local IFS=,; echo "$*"; } # join entries with commas
# The live rollup of a re-triggered PR: older cancelled entries sit next
# to the newest green one, and ci / release is skipped on a PR.
ROLL_LIVE="$(J \
    "$(ent pr-shape COMPLETED CANCELLED 2026-11-12T09:06:36Z)" \
    "$(ent pr-shape COMPLETED CANCELLED 2026-11-12T09:05:33Z)" \
    "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:07:40Z)" \
    "$(ent 'ci / test' COMPLETED CANCELLED 2026-11-12T09:05:35Z)" \
    "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:07:32Z)" \
    "$(ent 'ci / test' COMPLETED CANCELLED 2026-11-12T09:00:27Z)" \
    "$(ent 'ci / release' COMPLETED CANCELLED 2026-11-12T09:05:35Z)" \
    "$(ent 'ci / release' COMPLETED SKIPPED 2026-11-12T09:07:32Z)")"
mkcase false MERGEABLE "$ROLL_LIVE" "$FILE_PLAIN" "$REV_NONE"
run rolllive 7
expect "newest run of each check is green, older cancelled ones ignored: exit 0" [ "$rc" -eq 0 ]
expect "newest run green: merge call recorded" merged

ROLL_NEWFAIL="$(J \
    "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:00:00Z)" \
    "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:01:00Z)" \
    "$(ent pr-shape COMPLETED FAILURE 2026-11-12T09:06:00Z)" \
    "$(ent pr-shape COMPLETED CANCELLED 2026-11-12T09:03:00Z)")"
mkcase false MERGEABLE "$ROLL_NEWFAIL" "$FILE_PLAIN" "$REV_NONE"
run newfail 7
expect "newest entry failed (older ones green): exit 1" [ "$rc" -eq 1 ]
expect "newest entry failed: names the check once" grep -qx "pr-merge: refused #7: failing check: pr-shape" "$T/out-newfail"
expect "newest entry failed: no merge call" not_merged

ROLL_NEWPEND="$(J \
    "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:00:00Z)" \
    "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:01:00Z)" \
    "$(ent 'ci / test' QUEUED '' 2026-11-12T09:06:00Z)")"
mkcase false MERGEABLE "$ROLL_NEWPEND" "$FILE_PLAIN" "$REV_NONE"
run newpend 7
expect "newest entry queued (older one green) is pending: exit 1" [ "$rc" -eq 1 ]
expect "newest entry queued: says pending, not failing" grep -qx "pr-merge: refused #7: pending check: ci / test" "$T/out-newpend"
expect "newest entry queued: no merge call" not_merged

# A queued run has no real start time yet: GitHub reports the zero time.
ROLL_ZEROPEND="$(J \
    "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:00:00Z)" \
    "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:01:00Z)" \
    "$(ent 'ci / test' QUEUED '' 0001-01-01T00:00:00Z)")"
mkcase false MERGEABLE "$ROLL_ZEROPEND" "$FILE_PLAIN" "$REV_NONE"
run zeropend 7
expect "queued entry with the zero start time counts as newest: pending" grep -qx "pr-merge: refused #7: pending check: ci / test" "$T/out-zeropend"

ROLL_OLDGREEN="$(J \
    "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:00:00Z)" \
    "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:01:00Z)" \
    "$(ent 'ci / test' COMPLETED CANCELLED 2026-11-12T09:05:00Z)")"
mkcase false MERGEABLE "$ROLL_OLDGREEN" "$FILE_PLAIN" "$REV_NONE"
run oldgreen 7
expect "older green with a newer cancelled: exit 1" [ "$rc" -eq 1 ]
expect "older green with a newer cancelled: names the check" grep -qx "pr-merge: refused #7: failing check: ci / test" "$T/out-oldgreen"
expect "older green with a newer cancelled: no merge call" not_merged

ROLL_STATUS="$(J \
    "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:00:00Z)" \
    "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:00:30Z)" \
    '{"__typename":"StatusContext","context":"ci/legacy","state":"FAILURE","startedAt":"2026-11-12T09:01:00Z"}' \
    '{"__typename":"StatusContext","context":"ci/legacy","state":"SUCCESS","startedAt":"2026-11-12T09:04:00Z"}')"
mkcase false MERGEABLE "$ROLL_STATUS" "$FILE_PLAIN" "$REV_NONE"
run statusctx 7
expect "status context: the newer success beats the older failure" merged
ROLL_STATUSBAD="$(J \
    "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:00:00Z)" \
    "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:00:30Z)" \
    '{"__typename":"StatusContext","context":"ci/legacy","state":"SUCCESS","startedAt":"2026-11-12T09:01:00Z"}' \
    '{"__typename":"StatusContext","context":"ci/legacy","state":"FAILURE","startedAt":"2026-11-12T09:04:00Z"}')"
mkcase false MERGEABLE "$ROLL_STATUSBAD" "$FILE_PLAIN" "$REV_NONE"
run statusbad 7
expect "status context: the newer failure beats the older success" grep -qx "pr-merge: refused #7: failing check: ci/legacy" "$T/out-statusbad"

entw() { # entw <name> <workflowName> <conclusion> <startedAt>
    printf '{"__typename":"CheckRun","name":"%s","workflowName":"%s","status":"COMPLETED","conclusion":"%s","startedAt":"%s","completedAt":"%s"}' \
        "$1" "$2" "$3" "$4" "$4"
}
# Newest run wins for a required name too: an old failure followed by a newer success
# from the same workflow is ok (a red pr-shape fixed by a title edit and rerun merges).
for hf in FAILURE TIMED_OUT STARTUP_FAILURE ACTION_REQUIRED; do
    ROLL_RERUN="$(J \
        "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:00:00Z)" \
        "$(ent 'ci / test' COMPLETED "$hf" 2026-11-12T09:01:00Z)" \
        "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:06:00Z)")"
    mkcase false MERGEABLE "$ROLL_RERUN" "$FILE_PLAIN" "$REV_NONE"
    run "rerun$hf" 7
    expect "required name with an older $hf and a newer success: merges" merged
done
ROLL_RERUNSHAPE="$(J \
    "$(entw pr-shape CI FAILURE 2026-11-12T09:01:00Z)" \
    "$(entw pr-shape CI SUCCESS 2026-11-12T09:06:00Z)" \
    "$(entw 'ci / test' CI SUCCESS 2026-11-12T09:02:00Z)")"
mkcase false MERGEABLE "$ROLL_RERUNSHAPE" "$FILE_PLAIN" "$REV_NONE"
run rerunshape 7
expect "pr-shape red then green from one workflow: merges" merged
ROLL_NEWERFAIL="$(J \
    "$(entw pr-shape CI SUCCESS 2026-11-12T09:01:00Z)" \
    "$(entw pr-shape CI FAILURE 2026-11-12T09:06:00Z)" \
    "$(entw 'ci / test' CI SUCCESS 2026-11-12T09:02:00Z)")"
mkcase false MERGEABLE "$ROLL_NEWERFAIL" "$FILE_PLAIN" "$REV_NONE"
run newerfail 7
expect "pr-shape green then a newer red from one workflow: refused" [ "$rc" -eq 1 ]
# The spoof: a second producer for a required name is refused even when the newest
# entry is green, and an old failure does not hide it.
ROLL_SPOOFRERUN="$(J \
    "$(entw pr-shape CI FAILURE 2026-11-12T09:01:00Z)" \
    "$(entw pr-shape 'Fake CI' SUCCESS 2026-11-12T09:06:00Z)" \
    "$(entw 'ci / test' CI SUCCESS 2026-11-12T09:02:00Z)")"
mkcase false MERGEABLE "$ROLL_SPOOFRERUN" "$FILE_PLAIN" "$REV_NONE"
run spoofrerun 7
expect "a failed required run vouched for by another workflow: refused" [ "$rc" -eq 1 ]
expect "a failed required run vouched for by another workflow: names it" grep -q "more than one workflow or app.*: pr-shape" "$T/out-spoofrerun"
# A failed entry on a name that is not required keeps the newest-wins rule.
ROLL_OTHERFAIL="$(J \
    "$(ent pr-shape COMPLETED SUCCESS 2026-11-12T09:00:00Z)" \
    "$(ent 'ci / test' COMPLETED SUCCESS 2026-11-12T09:00:30Z)" \
    "$(ent 'ci / release' COMPLETED FAILURE 2026-11-12T09:01:00Z)" \
    "$(ent 'ci / release' COMPLETED SKIPPED 2026-11-12T09:06:00Z)")"
mkcase false MERGEABLE "$ROLL_OTHERFAIL" "$FILE_PLAIN" "$REV_NONE"
run otherfail 7
expect "a non-required name with an older failure and a newer skip: merges" merged

# A required name reported by two workflows is refused: a PR can add a workflow whose
# job has the same name and passes. The same workflow run twice is one producer.
ROLL_SPOOF="$(J \
    "$(entw pr-shape CI SUCCESS 2026-11-12T09:00:00Z)" \
    "$(entw 'ci / test' CI SUCCESS 2026-11-12T09:01:00Z)" \
    "$(entw 'ci / test' 'Fake CI' SUCCESS 2026-11-12T09:02:00Z)")"
mkcase false MERGEABLE "$ROLL_SPOOF" "$FILE_PLAIN" "$REV_NONE"
run spoof 7
expect "required name from two workflows: exit 1" [ "$rc" -eq 1 ]
expect "required name from two workflows: says so and names it" grep -q "required check reported by more than one workflow or app.*: ci / test" "$T/out-spoof"
expect "required name from two workflows: no merge call" not_merged
ROLL_SPOOFSHAPE="$(J \
    "$(entw pr-shape CI SUCCESS 2026-11-12T09:00:00Z)" \
    "$(entw pr-shape other SUCCESS 2026-11-12T09:00:30Z)" \
    "$(entw 'ci / test' CI SUCCESS 2026-11-12T09:01:00Z)")"
mkcase false MERGEABLE "$ROLL_SPOOFSHAPE" "$FILE_PLAIN" "$REV_NONE"
run spoofshape 7
expect "pr-shape from two workflows: refused" [ "$rc" -eq 1 ]
ROLL_SPOOFSTATUS="$(J \
    "$(entw pr-shape CI SUCCESS 2026-11-12T09:00:00Z)" \
    "$(entw 'ci / test' CI SUCCESS 2026-11-12T09:01:00Z)" \
    '{"__typename":"StatusContext","context":"ci / test","state":"SUCCESS","startedAt":"2026-11-12T09:02:00Z"}')"
mkcase false MERGEABLE "$ROLL_SPOOFSTATUS" "$FILE_PLAIN" "$REV_NONE"
run spoofstatus 7
expect "required name from a workflow and a status context: refused" [ "$rc" -eq 1 ]
ROLL_SAMEWF="$(J \
    "$(entw pr-shape CI SUCCESS 2026-11-12T09:00:00Z)" \
    "$(entw pr-shape CI SUCCESS 2026-11-12T09:05:00Z)" \
    "$(entw 'ci / test' CI SUCCESS 2026-11-12T09:01:00Z)" \
    "$(entw 'ci / release' CI SKIPPED 2026-11-12T09:01:00Z)" \
    "$(entw 'ci / release' other SKIPPED 2026-11-12T09:01:00Z)")"
mkcase false MERGEABLE "$ROLL_SAMEWF" "$FILE_PLAIN" "$REV_NONE"
run samewf 7
expect "one workflow twice, and an ambiguous name that is not required: merges" merged
mkcase false MERGEABLE "$ROLL_SPOOF" "$FILE_DOCS" "$REV_NONE"
run spoofdocs 7
expect "docs-only PR with a spoofed name still refused" [ "$rc" -eq 1 ]

# Checks older than the rules: the newest main commit that touched a rule path must
# be in the PR head.
expect "fixtures: the stale and fresh fixtures share one head" [ "$(cat "$T/stale.head")" = "$HEAD_SHA" ]
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/fresh" run rulefresh 7
expect "rules fresh (rule commit is in the head): exit 0" [ "$rc" -eq 0 ]
expect "rules fresh: merge call recorded" merged

RUN_DIR="$T/stale" run rulestale 7
expect "rules stale (main has a newer rule commit): exit 1" [ "$rc" -eq 1 ]
expect "rules stale: says the checks are older than the last change to the CI rules" grep -q "checks are older than the last change to the CI rules" "$T/out-rulestale"
expect "rules stale: names the rule file" grep -q ".github/workflows/ci.yml changed in" "$T/out-rulestale"
expect "rules stale: names the rule commit subject" grep -q "rule: ci path filter" "$T/out-rulestale"
expect "rules stale: fix names gh pr update-branch with the PR number" grep -q "Fix: gh pr update-branch 7 " "$T/out-rulestale"
expect "rules stale: fix names the --refresh form" grep -q "scripts/pr-merge.sh --refresh --wait 7" "$T/out-rulestale"
expect "rules stale: fix no longer says rebase (a rebase of a pushed branch needs a force push)" bash -c "! grep -q 'rebase' '$T/out-rulestale'"
expect "rules stale, no --refresh: nothing is updated" no_update
expect "rules stale: no merge call" not_merged

RUN_DIR="$T/stale" run rulestaledry --dry-run 7
expect "rules stale, dry run: same refusal, exit 1" [ "$rc" -eq 1 ]
expect "rules stale, dry run: says older than the rules" grep -q "checks are older than the last change to the CI rules" "$T/out-rulestaledry"

RUN_DIR="$T/stale" run rulestalewait --wait 7
expect "rules stale, with wait: refused, exit 1" [ "$rc" -eq 1 ]
expect "rules stale, with wait: no merge call" not_merged

# A newer AGENTS.md or pr-merge.sh commit on main is no CI rule change: no refusal.
RUN_DIR="$T/docsonly" run docsonly 7
expect "main moved on only in AGENTS.md and pr-merge.sh: exit 0" [ "$rc" -eq 0 ]
expect "main moved on only in AGENTS.md and pr-merge.sh: merge call recorded" merged

# A PR that itself changes a rule file: its head holds its own change and, after a
# rebase, the rule commit from main, so it passes.
CASE_HEAD=$OWN_HEAD_SHA mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/own" run ruleown 7
expect "a PR that changes a rule file, rebased on main: exit 0" [ "$rc" -eq 0 ]
expect "a PR that changes a rule file: pinned merge call recorded" grep -qx "gh pr merge 7 --squash --delete-branch --match-head-commit $OWN_HEAD_SHA" "$T/calls"


# --refresh: when the only refusal is the stale-checks one, merge main into the PR
# with gh pr update-branch (never a rebase, never a force push), wait for the new
# run, then merge. The stale fixture's PR head becomes $HEAD2_SHA after the update.
CASE_HEAD=$HEAD2_SHA mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkseq 2 false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
CASE_HEAD=$HEAD2_SHA mkseq 3 false MERGEABLE "$CHK_PEND" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/stale" run refresh --refresh 7
expect "refresh on stale checks: exit 0" [ "$rc" -eq 0 ]
expect "refresh on stale checks: one plain gh pr update-branch call (a merge, no --rebase)" grep -qx "gh pr update-branch 7" "$T/calls"
expect "refresh on stale checks: update-branch is called once" [ "$(grep -c '^gh pr update-branch' "$T/calls")" -eq 1 ]
expect "refresh on stale checks: update-branch comes before the merge" update_before_merge
expect "refresh on stale checks: merge is pinned to the new head" grep -qx "gh pr merge 7 --squash --delete-branch --match-head-commit $HEAD2_SHA" "$T/calls"
expect "refresh on stale checks: waited through a lagging head and the new pending run" views_are 4
expect "refresh on stale checks: says it updated from main" grep -q "updated from main" "$T/out-refresh"
expect "refresh on stale checks: waited on the new checks" grep -q "waiting on 1 pending check" "$T/out-refresh"
git -C "$T/stale.git" update-ref refs/pull/7/head "$HEAD_SHA"

# Same, but a new run that fails after the update is not merged.
CASE_HEAD=$HEAD2_SHA mkcase false MERGEABLE "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/stale" run refreshred --refresh --wait 7
expect "refresh, then the new run fails: exit 1" [ "$rc" -eq 1 ]
expect "refresh, then the new run fails: update-branch was called" grep -qx "gh pr update-branch 7" "$T/calls"
expect "refresh, then the new run fails: names the failing check" grep -q "failing check: ci / test" "$T/out-refreshred"
expect "refresh, then the new run fails: no merge call" not_merged
git -C "$T/stale.git" update-ref refs/pull/7/head "$HEAD_SHA"

# A PR that is not stale is merged as before: refresh touches nothing.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/fresh" run refreshfresh --refresh 7
expect "refresh on a PR that is not stale: exit 0" [ "$rc" -eq 0 ]
expect "refresh on a PR that is not stale: merge call recorded" merged
expect "refresh on a PR that is not stale: no update-branch call" no_update
expect "refresh on a PR that is not stale: one pr view and one pr merge" calls_are 2

# Any other refusal, even next to a stale one, is left alone: no update-branch call.
mkcase false MERGEABLE "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/stale" run refreshfail --refresh --wait 7
expect "refresh, stale plus a failing check: exit 1" [ "$rc" -eq 1 ]
expect "refresh, stale plus a failing check: both refusals shown" bash -c "grep -q 'failing check: ci / test' '$T/out-refreshfail' && grep -q 'older than the last change to the CI rules' '$T/out-refreshfail'"
expect "refresh, stale plus a failing check: no update-branch call" no_update
expect "refresh, stale plus a failing check: no merge call" not_merged

mkcase true MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/stale" run refreshdraft --refresh 7
expect "refresh, stale plus a draft: exit 1, no update-branch call" bash -c "[ $rc -eq 1 ] && ! grep -q '^gh pr update-branch' '$T/calls'"

mkcase false CONFLICTING "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/stale" run refreshconflict --refresh 7
expect "refresh, stale plus a conflict: exit 1, no update-branch call" bash -c "[ $rc -eq 1 ] && ! grep -q '^gh pr update-branch' '$T/calls'"

mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/nofetch" run refreshgit --refresh 7
expect "refresh, git failure: exit 1, no update-branch call" bash -c "[ $rc -eq 1 ] && ! grep -q '^gh pr update-branch' '$T/calls'"

# The kit gated one head: a refresh would change it, so it is skipped.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
KIT_MERGE_HEAD_COMMIT=$HEAD_SHA RUN_DIR="$T/stale" run refreshkit --refresh 7
expect "refresh with a kit-gated head: exit 1, no update-branch call" bash -c "[ $rc -eq 1 ] && ! grep -q '^gh pr update-branch' '$T/calls'"
expect "refresh with a kit-gated head: says the refresh was skipped" grep -q "refresh skipped" "$T/out-refreshkit"
expect "refresh with a kit-gated head: still refused as stale" grep -q "older than the last change to the CI rules" "$T/out-refreshkit"

# update-branch cannot update the PR (a conflict or a fork): refuse, quote gh, change nothing.
touch "$T/update-fail"
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/stale" run refreshfailupd --refresh 7
expect "update-branch fails: exit 1" [ "$rc" -eq 1 ]
expect "update-branch fails: refused line quotes the gh error" grep -q "refused #7: gh pr update-branch failed: GraphQL: Head branch is from a fork" "$T/out-refreshfailupd"
expect "update-branch fails: one update-branch call, no retry" [ "$(grep -c '^gh pr update-branch' "$T/calls")" -eq 1 ]
expect "update-branch fails: no merge call" not_merged
expect "update-branch fails: read the PR once, no polling after" views_are 1
rm -f "$T/update-fail"

# update-branch succeeds but GitHub never reports a new head: time out, merge nothing.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/stale" run refreshnohead --refresh --timeout 1 7
expect "refresh, head never changes: exit 1" [ "$rc" -eq 1 ]
expect "refresh, head never changes: says it timed out waiting for the new head" grep -q "timed out after 1s waiting for #7 to show the updated head" "$T/out-refreshnohead"
expect "refresh, head never changes: no merge call" not_merged
git -C "$T/stale.git" update-ref refs/pull/7/head "$HEAD_SHA"

# Usage: --refresh writes to the PR, so a dry run and --all refuse it.
run refreshdry --dry-run --refresh 7
expect "--refresh with --dry-run: usage error, exit 2" [ "$rc" -eq 2 ]
expect "--refresh with --dry-run: no gh call" calls_are 0
run refreshall --dry-run --all --refresh
expect "--refresh with --all: usage error, exit 64" [ "$rc" -eq 64 ]
expect "--refresh with --all: no gh call" calls_are 0
run refreshnonum --refresh
expect "--refresh without a PR number: exit 2" [ "$rc" -eq 2 ]
run helprefresh --help
expect "--help shows the refresh flag" grep -q -- "--refresh" "$T/out-helprefresh"

# A git failure refuses, never merges.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/nofetch" run gitfetchfail 7
expect "git cannot fetch main: exit 1" [ "$rc" -eq 1 ]
expect "git cannot fetch main: says so" grep -q "could not fetch origin main" "$T/out-gitfetchfail"
expect "git cannot fetch main: no merge call" not_merged

RUN_DIR="$T/nohead" run gitnohead 7
expect "git cannot fetch the PR head: exit 1" [ "$rc" -eq 1 ]
expect "git cannot fetch the PR head: says so" grep -q "could not fetch the head of #7" "$T/out-gitnohead"
expect "git cannot fetch the PR head: no merge call" not_merged

RUN_DIR="$T/plain" run gitnorepo 7
expect "not in a git repo: exit 1" [ "$rc" -eq 1 ]
expect "not in a git repo: no merge call" not_merged

# --dry-run --all: one verdict line per open PR, read only, one shared judgment.
LONG_TITLE="feat(scripts): a title that is much longer than fifty characters in all"
printf '[{"number":7,"title":"fix(app): short title","author":{"login":"alice"}},{"number":8,"title":"%s","author":{"login":"bob"}}]\n' "$LONG_TITLE" >| "$T/list.json"
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkcase_at "$T/case-8.json" false MERGEABLE "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
run allmix --dry-run --all
expect "all, one refused: exit 1" [ "$rc" -eq 1 ]
expect "all: a PR that would merge gets its line" grep -qx "#7 alice would merge | fix(app): short title" "$T/out-allmix"
expect "all: a refused PR gets the reason and a title cut to 50 characters" grep -qx "#8 bob refused: failing check: ci / test | ${LONG_TITLE:0:50}" "$T/out-allmix"
expect "all: one line per PR" [ "$(wc -l < "$T/out-allmix")" -eq 2 ]
expect "all: no merge call" not_merged
expect "all: only reads (a list and one view per PR)" calls_are 3

mkcase_at "$T/case-8.json" false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
run allgreen --dry-run --all
expect "all, every PR would merge: exit 0" [ "$rc" -eq 0 ]
expect "all, every PR would merge: both lines say so" bash -c "[ \$(grep -c ' would merge | ' '$T/out-allgreen') -eq 2 ]"
rm -f "$T/case-8.json"

printf '[]\n' >| "$T/list.json"
run allnone --dry-run --all
expect "all, no open PR: exit 0" [ "$rc" -eq 0 ]
expect "all, no open PR: says so" grep -qx "no open PRs" "$T/out-allnone"
expect "all, no open PR: only the list call" calls_are 1

run allnodry --all
expect "all without dry-run: usage error, exit 64" [ "$rc" -eq 64 ]
expect "all without dry-run: no gh call" calls_are 0
run allnumber --dry-run --all 7
expect "all with a PR number: usage error, exit 64" [ "$rc" -eq 64 ]
expect "all with a PR number: no gh call" calls_are 0
run allwait --dry-run --all --wait
expect "all with wait: usage error, exit 64" [ "$rc" -eq 64 ]

touch "$T/list-fail"
run alllistfail --dry-run --all
expect "all, gh pr list fails: exit 2" [ "$rc" -eq 2 ]
expect "all, gh pr list fails: says so" grep -q "gh could not list the open PRs" "$T/out-alllistfail"
expect "all, gh pr list fails: no merge call" not_merged
rm -f "$T/list-fail"

printf '[{"number":9,"title":"unreadable PR","author":{"login":"carol"}}]\n' >| "$T/list.json"
echo 'not json' >| "$T/case-9.json"
run allviewfail --dry-run --all
expect "all, gh pr view fails: exit 2" [ "$rc" -eq 2 ]
expect "all, gh pr view fails: the line says so" grep -q "^#9 carol refused: gh could not read the PR" "$T/out-allviewfail"
rm -f "$T/case-9.json"

printf '[{"number":7,"title":"fix(app): short title","author":{"login":"alice"}}]\n' >| "$T/list.json"
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
RUN_DIR="$T/nofetch" run allgitfail --dry-run --all
expect "all, git fails: exit 2" [ "$rc" -eq 2 ]
expect "all, git fails: the line carries the git reason" grep -q "could not fetch origin main" "$T/out-allgitfail"

run allhelp --help
expect "--help shows the all flag" grep -q -- "--all" "$T/out-allhelp"

# The single-PR dry run keeps its output.
run dryone --dry-run 7
expect "dry-run of one PR still prints its own line" grep -qx "pr-merge: #7 would merge (dry run, nothing merged)" "$T/out-dryone"
mkcase false MERGEABLE "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
run dryonered --dry-run 7
expect "dry-run of one refused PR still prints the stderr form" grep -qx "pr-merge: refused #7: failing check: ci / test" "$T/out-dryonered"

# An owed check that has not registered yet is a wait under --wait, never a pass.
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
mkseq 1 false MERGEABLE '{"__typename":"CheckRun","name":"pr-shape","status":"COMPLETED","conclusion":"SUCCESS"}' "$FILE_PLAIN" "$REV_NONE"
run waitmissing --wait 7
expect "wait, ci / test not registered yet, then green: exit 0" [ "$rc" -eq 0 ]
expect "wait, ci / test not registered yet: names it" grep -q "not registered yet: ci / test" "$T/out-waitmissing"
expect "wait, ci / test not registered yet: read the PR twice" views_are 2
mkcase false MERGEABLE '{"__typename":"CheckRun","name":"pr-shape","status":"COMPLETED","conclusion":"SUCCESS"}' "$FILE_PLAIN" "$REV_NONE"
run waitmissingtimeout --wait --timeout 1 7
expect "wait, ci / test never registers: exit 1 after the timeout" [ "$rc" -eq 1 ]
expect "wait, ci / test never registers: no merge call" not_merged
mkcase false MERGEABLE "" "$FILE_DOCS" "$REV_NONE"
run waitdocs --wait 7
expect "wait on a docs-only PR with no checks: no polling, merges" merged
expect "wait on a docs-only PR with no checks: read the PR once" views_are 1

# A PR that changes a CI rule path (anything under scripts/, .github/ or .githooks/, except the
# issue templates and the PR template) is refused until a maintainer reviews it and
# reruns with --allow-ci-change=<reviewed head sha>; the flag lifts only that refusal.
SHORT_SHA="${HEAD_SHA:0:7}"
for cp in .github/workflows/evil.yml .github/workflows/ci.yml .github/actionlint.yaml scripts/pr-shape.sh scripts/pr-merge.sh scripts/test-pr-shape.sh scripts/board.sh scripts/lib/x.sh .github/dependabot.yml .githooks/pre-push; do
    mkcase false MERGEABLE "$CHK_OK" "{\"path\":\"$cp\"},{\"path\":\"apps/mac/App/AppDelegate.swift\"}" "$REV_NONE"
    run cirule 7
    expect "PR that changes $cp: refused, exit 1" [ "$rc" -eq 1 ]
    expect "PR that changes $cp: names the path" grep -q "changes CI rule paths ($cp)" "$T/out-cirule"
    expect "PR that changes $cp: says a maintainer reruns with the sha flag" grep -q "reruns with --allow-ci-change=<reviewed head sha>" "$T/out-cirule"
    expect "PR that changes $cp: no merge call" not_merged
    run ciallow "--allow-ci-change=$HEAD_SHA" 7
    expect "PR that changes $cp, with the full head sha: merges" merged
    run cishort "--allow-ci-change=$SHORT_SHA" 7
    expect "PR that changes $cp, with a 7 character prefix: merges" merged
    run cidry --dry-run "--allow-ci-change=$HEAD_SHA" 7
    expect "PR that changes $cp, dry run with the sha: exit 0" [ "$rc" -eq 0 ]
done
mkcase false MERGEABLE "$CHK_OK" '{"path":".github/workflows/a.yml"},{"path":"scripts/b.sh"}' "$REV_NONE"
run cimany 7
expect "two rule paths: both are named" grep -q "a.yml, scripts/b.sh" "$T/out-cimany"
# The sha must be the head the script judged.
mkcase false MERGEABLE "$CHK_OK" '{"path":".github/workflows/ci.yml"}' "$REV_NONE"
run cimismatch "--allow-ci-change=$OTHER_SHA" 7
expect "mismatched sha: refused, exit 1" [ "$rc" -eq 1 ]
expect "mismatched sha: names both heads" grep -q "the head is $HEAD_SHA, not the reviewed $OTHER_SHA" "$T/out-cimismatch"
expect "mismatched sha: no merge call" not_merged
run cimismatchshort "--allow-ci-change=${OTHER_SHA:0:7}" 7
expect "mismatched 7 character prefix: refused" [ "$rc" -eq 1 ]
run ciupper "--allow-ci-change=$(printf '%s' "$SHORT_SHA" | tr 'a-f' 'A-F')" 7
expect "an upper-case prefix of the head: merges" merged
CASE_HEAD=$OTHER_SHA mkcase false MERGEABLE "$CHK_OK" '{"path":".github/workflows/ci.yml"}' "$REV_NONE"
run cipushed "--allow-ci-change=$HEAD_SHA" 7
expect "a push after the review (head moved off the reviewed sha): refused" [ "$rc" -eq 1 ]
expect "a push after the review: no merge call" not_merged
# --wait matches the sha against the final head, not the first read.
mkcase false MERGEABLE "$CHK_OK" '{"path":".github/workflows/ci.yml"}' "$REV_NONE"
CASE_HEAD=$OTHER_SHA mkseq 1 false MERGEABLE "$CHK_PEND" '{"path":".github/workflows/ci.yml"}' "$REV_NONE"
run ciwaitpush --wait "--allow-ci-change=$HEAD_SHA" 7
expect "wait: the sha is matched against the final head" merged
# A bare flag, an empty sha, a short or non-hex or too long sha are usage errors with no gh call.
for bad in --allow-ci-change --allow-ci-change= --allow-ci-change=abc123 --allow-ci-change=zzzzzzzz "--allow-ci-change=${HEAD_SHA}0"; do
    run cibare "$bad" 7
    expect "flag form [$bad]: usage error, exit 2" [ "$rc" -eq 2 ]
    expect "flag form [$bad]: no gh call" calls_are 0
done
run cibare2 --allow-ci-change 7
expect "a bare flag says it needs the sha" grep -q "needs the reviewed head sha: --allow-ci-change=<sha>" "$T/out-cibare2"
# The flag does not skip the check rules.
mkcase false MERGEABLE "$CHK_FAIL" '{"path":".github/workflows/ci.yml"}' "$REV_NONE"
run ciallowred "--allow-ci-change=$HEAD_SHA" 7
expect "flag with a failing check: still refused" [ "$rc" -eq 1 ]
expect "flag with a failing check: names the check" grep -q "failing check: ci / test" "$T/out-ciallowred"
mkcase false MERGEABLE "" '{"path":".github/workflows/ci.yml"}' "$REV_NONE"
run ciallownone "--allow-ci-change=$HEAD_SHA" 7
expect "flag with no checks run: still refused" [ "$rc" -eq 1 ]
expect "flag with no checks run: no merge call" not_merged
mkcase true MERGEABLE "$CHK_OK" '{"path":".github/workflows/ci.yml"}' "$REV_NONE"
run ciallowdraft "--allow-ci-change=$HEAD_SHA" 7
expect "flag on a draft: still refused" [ "$rc" -eq 1 ]
mkcase false MERGEABLE "$ROLL_SPOOF" '{"path":".github/workflows/ci.yml"}' "$REV_NONE"
run ciallowspoof "--allow-ci-change=$HEAD_SHA" 7
expect "flag on a spoofed required name: still refused" grep -q "more than one workflow or app" "$T/out-ciallowspoof"
# A PR that touches no rule path is unaffected, with or without the flag. The issue
# templates and the PR template are not rule paths; neither are look-alike names.
mkcase false MERGEABLE "$CHK_OK" '{"path":".github/ISSUE_TEMPLATE/task.yml"},{"path":".github/ISSUE_TEMPLATE/config.yml"},{"path":".github/pull_request_template.md"},{"path":"apps/mac/App/AppDelegate.swift"},{"path":"github/workflows/x.yml"},{"path":"docs/scripts/x.md"},{"path":"apps/scripts/x.swift"}' "$REV_NONE"
run cinone 7
expect "PR with no rule path (templates, look-alike names): merges" merged
run cinoneflag "--allow-ci-change=$HEAD_SHA" 7
expect "PR with no rule path, with the flag: merges" merged
mkcase false MERGEABLE "" '{"path":".github/ISSUE_TEMPLATE/task.yml"}' "$REV_NONE"
run citemplate 7
expect "an ISSUE_TEMPLATE-only change (CI ignores it): merges with no checks" merged
run ciall --dry-run --all "--allow-ci-change=$HEAD_SHA"
expect "--allow-ci-change with --all: usage error, exit 64" [ "$rc" -eq 64 ]
expect "--allow-ci-change with --all: no gh call" calls_are 0
run cihelp --help
expect "--help shows the flag" grep -q -- "--allow-ci-change=<sha>" "$T/out-cihelp"
# The lists in pr-merge.sh name what the guard protects.
expect "CI_RULE_PATHS names scripts/, .github/ and .githooks/" bash -c "grep -Fq '    \"scripts/*\"' '$SCRIPT' && grep -Fq '    \".github/*\"' '$SCRIPT' && grep -Fq '    \".githooks/*\"' '$SCRIPT'"
expect "the exceptions are the issue templates and the PR template" bash -c "grep -Fq '\".github/ISSUE_TEMPLATE/*\"' '$SCRIPT' && grep -Fq '\".github/pull_request_template.md\"' '$SCRIPT'"

# The lists in pr-merge.sh are pinned here, and compared with ci.yml once it exists.
script_ignore="$(awk '/^IGNORED_PATHS=\(/ { f = 1; next } f && /^\)/ { exit } f { gsub(/[ "]/, ""); printf "%s ", $0 }' "$SCRIPT")"
expect "pr-merge.sh IGNORED_PATHS is the pinned list" [ "${script_ignore% }" = '*.md docs/* LICENSE .github/ISSUE_TEMPLATE/*' ]
script_req="$(awk '/^REQUIRED_CHECKS=\(/ { f = 1; next } f && /^\)/ { exit } f { gsub(/^ *"|" *$/, ""); printf "%s|", $0 }' "$SCRIPT")"
expect "pr-merge.sh REQUIRED_CHECKS is exactly pr-shape and ci / test" [ "$script_req" = 'pr-shape|ci / test|' ]
CI="$PWD/.github/workflows/ci.yml"
if [ -f "$CI" ]; then
    ci_ignore="$(awk '/^  pull_request:/ { f = 1; next } f && /paths-ignore:/ { gsub(/.*\[|\].*|"/, ""); gsub(/, */, " "); print; exit }' "$CI")"
    want_ignore="$(printf '%s' "$ci_ignore" | sed -e 's|\*\*/\*\.md|*.md|' -e 's|docs/\*\*|docs/*|' -e 's|ISSUE_TEMPLATE/\*\*|ISSUE_TEMPLATE/*|')"
    expect "pr-merge.sh IGNORED_PATHS is the ci.yml paths-ignore list" [ "${script_ignore% }" = "$want_ignore" ]
    expect "ci.yml has the pr-shape job the guard requires" grep -Eq '^  pr-shape:' "$CI"
    expect "ci.yml has the ci job whose test job is required as ci / test" grep -Eq '^  ci:' "$CI"
else
    echo "skipped: ci.yml drift checks (paths-ignore, pr-shape and ci jobs): .github/workflows/ci.yml does not exist yet"
fi

RUN_DIR="$T/local"
LOCAL_HEAD_SHA="$(cat "$T/local.head")"
export PR_MERGE_LOCAL_DIR="$T/local-checks"
local_merged() { grep -qx "gh pr merge 7 --squash --delete-branch --match-head-commit $LOCAL_HEAD_SHA" "$T/calls"; }
checked() { grep -q "^check --all" "$T/checkcalls"; }
not_checked() { [ ! -s "$T/checkcalls" ]; }
: > "$T/checkcalls"
CASE_HEAD="$LOCAL_HEAD_SHA" mkcase false MERGEABLE "" "$FILE_PLAIN" "$REV_NONE"
run localdry --dry-run 7
expect "no ci.yml on main, dry run: exit 0" [ "$rc" -eq 0 ]
expect "no ci.yml on main, dry run: names the local checks" grep -q "would merge after local checks" "$T/out-localdry"
expect "no ci.yml on main, dry run: the checks do not run" not_checked
expect "no ci.yml on main, dry run: no merge call" not_merged
echo '[{"number":7,"title":"a","author":{"login":"x"}}]' > "$T/list.json"
run localall --dry-run --all
expect "no ci.yml on main, --dry-run --all: names the local checks" grep -q "#7 x would merge after local checks" "$T/out-localall"
run localgreen 7
expect "no ci.yml on main, code PR with no checks: local checks pass, exit 0" [ "$rc" -eq 0 ]
expect "no ci.yml on main: check.sh --all ran on the head" checked
expect "no ci.yml on main: merged, pinned to the checked head" local_merged
expect "no ci.yml on main: the throwaway worktree is gone" [ ! -e "$T/local-checks" ]
: > "$T/checkcalls"
run localwait --wait --timeout 5 7
expect "no ci.yml on main, --wait: does not wait for checks that cannot come" local_merged
: > "$T/checkcalls"
touch "$T/check-fail"
run localred 7
expect "no ci.yml on main, local checks fail: exit 1" [ "$rc" -eq 1 ]
expect "no ci.yml on main, local checks fail: says so" grep -q "the local checks failed" "$T/out-localred"
expect "no ci.yml on main, local checks fail: no merge call" not_merged
expect "no ci.yml on main, local checks fail: the throwaway worktree is gone" [ ! -e "$T/local-checks" ]
rm -f "$T/check-fail"
: > "$T/checkcalls"
CASE_HEAD="$LOCAL_HEAD_SHA" mkcase false MERGEABLE "$CHK_FAIL" "$FILE_PLAIN" "$REV_NONE"
run localfailing 7
expect "no ci.yml on main, a failing check: refused" [ "$rc" -eq 1 ]
expect "no ci.yml on main, a failing check: the local checks do not run" not_checked
CASE_HEAD="$LOCAL_HEAD_SHA" mkcase true MERGEABLE "" "$FILE_PLAIN" "$REV_NONE"
run localdraft 7
expect "no ci.yml on main, a draft: refused, local checks do not run" bash -c "[ $rc -eq 1 ] && [ ! -s '$T/checkcalls' ]"
CASE_HEAD="$LOCAL_HEAD_SHA" mkcase false MERGEABLE "" "$FILE_SCRIPT" "$REV_NONE"
run localscript 7
expect "no ci.yml on main, a CI rule path without the flag: refused" grep -q "changes CI rule paths" "$T/out-localscript"
expect "no ci.yml on main, a CI rule path without the flag: local checks do not run" not_checked
run localscriptok "--allow-ci-change=$LOCAL_HEAD_SHA" 7
expect "no ci.yml on main, a CI rule path with the reviewed sha: local checks run, then merge" bash -c "grep -q '^check --all' '$T/checkcalls' && grep -q '^gh pr merge' '$T/calls'"
: > "$T/checkcalls"
CASE_HEAD="$LOCAL_HEAD_SHA" mkcase false MERGEABLE "" "$FILE_PLAIN" "$REV_NONE"
PR_MERGE_LOCAL_CHECKS=0 run localoff 7
expect "PR_MERGE_LOCAL_CHECKS=0: refused as not run yet" grep -q "not run yet): pr-shape,ci / test" "$T/out-localoff"
expect "PR_MERGE_LOCAL_CHECKS=0: local checks do not run" not_checked
run localgreen2 7
expect "the PR title reaches check.sh" grep -q "^check --all title=fix: the title$" "$T/checkcalls"
expect "the PR title and body come from REST" bash -c "[ \"\$(grep -c '^gh api repos/{owner}/{repo}/pulls/7 ' '$T/calls')\" -eq 2 ] && ! grep -q '^gh pr view 7 --json title' '$T/calls'"
: > "$T/checkcalls"
touch "$T/title-rl"
run localtitlerl 7
rm -f "$T/title-rl"
expect "a rate limit on the title read: exit 4" [ "$rc" -eq 4 ]
expect "a rate limit on the title read: named as a rate limit" grep -q "GitHub rate limit: gh could not read the PR title" "$T/out-localtitlerl"
expect "a rate limit on the title read: three tries, no check, no merge" bash -c "[ \"\$(grep -c '^gh api repos/{owner}/{repo}/pulls/7 ' '$T/calls')\" -eq 3 ] && [ ! -s '$T/checkcalls' ] && ! grep -q '^gh pr merge' '$T/calls'"
: > "$T/checkcalls"
touch "$T/title-fail"
run localnotitle 7
expect "gh cannot read the title: refused" bash -c "[ $rc -eq 1 ] && grep -q 'could not read the PR title and body' '$T/out-localnotitle'"
expect "gh cannot read the title: no check, no merge" bash -c "[ ! -s '$T/checkcalls' ] && ! grep -q '^gh pr merge' '$T/calls'"
rm -f "$T/title-fail"
: > "$T/checkcalls"
mkdir -p "$T/local-checks.lock"
( sleep 30 & echo $! > "$T/local-checks.lock/pid"; wait ) &
sleep 0.2
run locallocked 7
expect "a live lock: refused, no check, no merge" bash -c "[ $rc -eq 1 ] && grep -q 'is running the local checks' '$T/out-locallocked' && [ ! -s '$T/checkcalls' ] && ! grep -q '^gh pr merge' '$T/calls'"
kill "$(cat "$T/local-checks.lock/pid")" 2>/dev/null || true
sleep 0.2
run localstalelock 7
expect "a lock whose holder is gone: taken over, checked, merged" bash -c "grep -q '^check --all' '$T/checkcalls' && grep -q '^gh pr merge' '$T/calls' && [ ! -e '$T/local-checks.lock' ]"
: > "$T/checkcalls"
mkdir -p "$T/local-checks"
run localdirexists 7
expect "the worktree path holds something else: refused, no check, no merge" bash -c "[ $rc -eq 1 ] && grep -q 'is not a worktree of this repo' '$T/out-localdirexists' && [ ! -s '$T/checkcalls' ] && ! grep -q '^gh pr merge' '$T/calls'"
rmdir "$T/local-checks"
: > "$T/checkcalls"
unset PR_MERGE_LOCAL_DIR
mkdir -p "$T/tmp/pr-merge-local-checks.lock"
( sleep 30 & echo $! > "$T/tmp/pr-merge-local-checks.lock/pid"; wait ) &
sleep 0.2
TMPDIR="$T/tmp" run localotherrepo 7
expect "default dir: another repo's lock does not block, checked, merged" bash -c "grep -q '^check --all' '$T/checkcalls' && grep -q '^gh pr merge' '$T/calls'"
kill "$(cat "$T/tmp/pr-merge-local-checks.lock/pid")" 2>/dev/null || true
: > "$T/checkcalls"
own="$T/tmp/pr-merge-local-checks-$(basename "$RUN_DIR")"
mkdir -p "$own.lock"
( sleep 30 & echo $! > "$own.lock/pid"; wait ) &
sleep 0.2
TMPDIR="$T/tmp" run localownrepo 7
expect "default dir: this repo's own lock still refuses, naming it" bash -c "[ $rc -eq 1 ] && grep -qF '$own' '$T/out-localownrepo' && [ ! -s '$T/checkcalls' ]"
kill "$(cat "$own.lock/pid")" 2>/dev/null || true
sleep 0.2
rm -rf "$T/tmp"
export PR_MERGE_LOCAL_DIR="$T/local-checks"
KIT_MERGE_HEAD_COMMIT="$OTHER_SHA" run localkit 7
expect "no ci.yml on main, a head the kit did not gate: refused, no check" bash -c "[ $rc -eq 1 ] && [ ! -s '$T/checkcalls' ] && ! grep -q '^gh pr merge' '$T/calls'"
CASE_HEAD="$LOCAL_HEAD_SHA" mkcase false MERGEABLE "" "$FILE_DOCS" "$REV_NONE"
run localdocs 7
expect "no ci.yml on main, a docs-only PR: merges with no local checks" bash -c "[ ! -s '$T/checkcalls' ] && grep -q '^gh pr merge' '$T/calls'"
RUN_DIR="$T/localbehind"
CASE_HEAD="$(cat "$T/localbehind.head")" mkcase false MERGEABLE "" "$FILE_PLAIN" "$REV_NONE"
run localbehind 7
expect "no ci.yml on main, a PR behind main: refused" bash -c "[ $rc -eq 1 ] && grep -q 'the PR is behind main' '$T/out-localbehind'"
expect "no ci.yml on main, a PR behind main: no check, no merge" bash -c "[ ! -s '$T/checkcalls' ] && ! grep -q '^gh pr merge' '$T/calls'"
RUN_DIR="$T/localnofetch"
CASE_HEAD="$LOCAL_HEAD_SHA" mkcase false MERGEABLE "" "$FILE_PLAIN" "$REV_NONE"
run localnofetch 7
expect "no ci.yml on main but origin cannot be fetched: refused, no check, no merge" bash -c "[ $rc -eq 1 ] && [ ! -s '$T/checkcalls' ] && ! grep -q '^gh pr merge' '$T/calls'"
RUN_DIR="$T/local"
expect "pr-merge.sh LOCAL_CHECKS is 1 only while CI is deferred" grep -qx "LOCAL_CHECKS=1" "$SCRIPT"
RUN_DIR="$T/fresh"

mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
echo 2 > "$T/rl-left"
run rlok 7
rm -f "$T/rl-left"
expect "rate limit then ok: exit 0" [ "$rc" -eq 0 ]
expect "rate limit then ok: merged, pinned" merged
expect "rate limit then ok: says it waited" grep -q "GitHub rate limit on gh pr view (try 1), retrying" "$T/out-rlok"
expect "rate limit then ok: three reads, one merge" bash -c "[ \"\$(grep -c '^gh pr view' '$T/calls')\" -eq 3 ] && [ \"\$(grep -c '^gh pr merge' '$T/calls')\" -eq 1 ]"
echo 99 > "$T/rl-left"
run rlout 7
rm -f "$T/rl-left"
expect "rate limit outlasts the retries: exit 4" [ "$rc" -eq 4 ]
expect "rate limit outlasts the retries: says rate limit, not a refusal" grep -q "This is a rate limit, not a refusal" "$T/out-rlout"
expect "rate limit outlasts the retries: no refused line" bash -c "! grep -q 'refused #7' '$T/out-rlout'"
expect "rate limit outlasts the retries: three tries, no merge" bash -c "[ \"\$(grep -c '^gh pr view' '$T/calls')\" -eq 3 ] && ! grep -q '^gh pr merge' '$T/calls'"
echo 99 > "$T/rl-left"
run rlwait --wait 7
rm -f "$T/rl-left"
expect "rate limit under --wait: exit 4" [ "$rc" -eq 4 ]
touch "$T/merge-rl"
run rlmerge 7
rm -f "$T/merge-rl"
expect "rate limit on the merge call: exit 4" [ "$rc" -eq 4 ]
expect "rate limit on the merge call: three tries, all pinned" [ "$(grep -cx "gh pr merge 7 --squash --delete-branch --match-head-commit $HEAD_SHA" "$T/calls")" -eq 3 ]
expect "rate limit on the merge call: reads the merged flag after each refusal" [ "$(grep -c "^gh api repos/{owner}/{repo}/pulls/7 --jq .merged" "$T/calls")" -eq 3 ]
expect "rate limit on the merge call: says the PR is not merged" grep -q "the PR is not merged" "$T/out-rlmerge"
expect "rate limit on the merge call: never says nothing was merged" bash -c "! grep -q 'nothing was judged or merged' '$T/out-rlmerge'"
touch "$T/merge-rl-after"
run rlmerged 7
rm -f "$T/merge-rl-after" "$T/merged-flag"
expect "rate limit after the merge went through: exit 0" [ "$rc" -eq 0 ]
expect "rate limit after the merge went through: one merge call, no retry" [ "$(grep -c '^gh pr merge' "$T/calls")" -eq 1 ]
expect "rate limit after the merge went through: says it is merged" grep -q "#7 is merged" "$T/out-rlmerged"
run helpend --help
expect "--help prints the whole header, to its last line" grep -q "turns it off by hand" "$T/out-helpend"
echo 'not json' > "$T/case.json"
run notjson 7
expect "another gh failure: exit 1, not 4" [ "$rc" -eq 1 ]
expect "another gh failure: one try, no retry" views_are 1
expect "another gh failure: no rate limit line" bash -c "! grep -q 'rate limit' '$T/out-notjson'"
printf '[{"number":7,"title":"a","author":{"login":"x"}}]\n' > "$T/list.json"
mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
echo 99 > "$T/rl-left"
run rlall --dry-run --all
rm -f "$T/rl-left"
expect "rate limit on --dry-run --all: exit 4" [ "$rc" -eq 4 ]
touch "$T/view-rl"
run rlallpr --dry-run --all
rm -f "$T/view-rl"
expect "rate limit on one PR of --all: exit 4, the PR not judged" bash -c "[ $rc -eq 4 ] && grep -q '^#7 x not judged: GitHub rate limit' '$T/out-rlallpr'"

mkcase false MERGEABLE "$CHK_OK" "$FILE_PLAIN" "$REV_NONE"
: > "$T/trace"
TK_GH_TRACE="$T/trace" run trace 7
expect "trace: a green merge is one pr view and one pr merge" bash -c "[ \"\$(cat '$T/trace')\" = \"\$(printf 'pr-merge\tgraphql\tgh pr view\npr-merge\tgraphql\tgh pr merge')\" ]"

echo "failures: $fails"
[ "$fails" -eq 0 ]

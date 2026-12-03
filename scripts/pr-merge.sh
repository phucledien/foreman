#!/bin/bash
# pr-merge.sh - the merge guard. Squash-merge a PR only when it is safe.
#
#   bash scripts/pr-merge.sh <number>             check, then merge and delete the branch
#   bash scripts/pr-merge.sh --wait <number>      wait for pending checks, then check and merge
#   bash scripts/pr-merge.sh --refresh <number>   like --wait, and when the only refusal is stale checks,
#                                                 merge main into the PR first (gh pr update-branch)
#   bash scripts/pr-merge.sh --dry-run <number>   print the verdict, merge nothing
#   bash scripts/pr-merge.sh --dry-run --all      one verdict line for every open PR, merge nothing
#   bash scripts/pr-merge.sh --allow-ci-change=<sha> <number>   lift the CI-rule-path refusal (below), nothing else
#   bash scripts/pr-merge.sh --help
#
# It refuses a PR that changes a CI rule path: any file under scripts/, .github/ or .githooks/,
# except .github/ISSUE_TEMPLATE/ and .github/pull_request_template.md. The check names
# are judged from GitHub's rollup, and a PR that edits a workflow or a script CI runs can
# make a check pass that proves nothing, so a maintainer reviews those paths and reruns
# with --allow-ci-change=<sha>, the head they reviewed (a full sha or a prefix of 7 or
# more characters). The head the script judges must match it, so a push after the review
# is refused. A bare --allow-ci-change is a usage error. The flag lifts only that refusal:
# every check rule still applies.
#
# It refuses a draft, a failing or pending check, a required check that never
# ran, checks older than the last change to the CI rules, and a merge conflict.
# Required checks (REQUIRED_CHECKS below) are the names GitHub shows for this repo:
# `ci / test` (the project tests, from the CI workflow) and `pr-shape`
# (scripts/pr-shape.sh). A check skipped on a PR (a release job that runs on pushes
# to main only) counts as passing. A PR that changes only the paths in
# IGNORED_PATHS (the paths-ignore list .github/workflows/ci.yml must carry) starts
# no CI at all, so it owes no checks. Until a ticket adds ci.yml, nothing reports
# those checks: see "Local checks" at the end of this header for what stands in.
# Only the newest run of each check name counts
# (latest startedAt; a run still queued or in progress is newer than a finished
# one). Older cancelled or failed runs on the same head do not block, so a red
# pr-shape fixed by editing the PR title or body, then rerun, can merge. That is safe
# because a required name reported by more than one workflow (or by a workflow and a
# status) is refused: a workflow a PR adds could emit a passing check of the same name,
# and with one trusted producer the newest run is the real one.
# Checks are older than the last change to the CI rules when the newest commit on
# origin/main that touches RULE_PATHS (below: scripts/pr-shape.sh and the CI
# workflow) is not in the PR head. Update the branch and wait for CI: gh pr update-branch
# <number> (a merge of main into the PR, no checkout, never a force push) or --refresh.
# A change to AGENTS.md or to this guard does not count. Run the guard from a checkout
# up to date with main; it fetches main.
# --refresh implies --wait. When, after the wait, the only refusal is the stale-checks one,
# it runs gh pr update-branch <number> (a merge, never --rebase, so a pushed PR is never
# rewritten), waits for GitHub to show the new head and for the new run, judges every rule
# again and merges only if all pass. It does nothing when any other refusal stands (a draft,
# a red check, a conflict, a git failure), so a PR it would not merge is never touched. It
# is skipped when KIT_MERGE_HEAD_COMMIT is set (the update would change the gated head).
# When gh pr update-branch fails (a conflict, a fork) it refuses with the gh error and
# changes nothing. It writes to the PR, so it does not combine with --dry-run or --all
# (usage error). --timeout bounds each wait.
# --wait polls the PR's own check rollup every 15 seconds until no check is
# pending, then judges as usual. --timeout <seconds> (default 900) bounds the
# wait: on timeout it exits 1, names the checks still pending and prints the fix.
# A draft is refused at once, with no waiting. PR_MERGE_POLL_SECS sets the
# interval (the tests use it). Under --wait, a required check that has not
# registered yet and mergeability UNKNOWN (GitHub has not computed it yet, as
# right after a push) count as pending too. Without --wait they are refused.
# The merge is pinned to the head the script judged (--match-head-commit), so a push
# after the check makes GitHub refuse the merge. When the kit calls this script it
# exports KIT_MERGE_HEAD_COMMIT, the head it gated: a different head here is refused.
# --dry-run --all reads the open PRs (the REST pulls list) and runs the same judgment on each,
# one line per PR: "#<n> <author> <would merge | refused: reason> | <title, 50 characters>".
# It only reads. --all needs --dry-run, takes no PR number, and does not combine with
# --wait or --timeout: any of those is a usage error, exit 64. Exit 0 when every PR would
# merge or none is open ("no open PRs"), 1 when at least one is refused, 2 when gh or git fails.
# Needs gh and git. Exit 0 merged (or dry-run clean), 1 refused or timed out, 2 bad usage,
# 4 GitHub's rate limit outlasted the retries (below). (--all uses 64 for a bad call and 2
# for a gh or git failure, as above, and 4 for a rate limit.) bash 3.2 safe.
#
# GitHub refuses bursts of GraphQL calls. The PR's title and body and the open PR list come
# from the REST API. The checks, draft, mergeability, files and head come from one GraphQL
# read (gh pr view), because the REST check runs carry no workflow name for the
# more-than-one-producer rule, and one read keeps the head and the checks judged on it
# together. A gh call GitHub refuses with a rate limit is retried after each delay in
# PR_MERGE_RETRY_SECS (default "15 30 60 90" seconds); any other failure is not retried.
# When the limit outlasts the retries the script says "GitHub rate limit" and exits 4, so a
# caller can tell it from a refusal: rerun in a few minutes. A merge call refused with a rate
# limit is followed by a REST read of the PR's merged flag: merged exits 0 (gh pr merge's
# branch delete may not have run), not merged waits and tries the merge again, unreadable
# exits 4 and says to check the PR first.
# TK_GH_TRACE names a file that gets one line per gh call (script, graphql or rest,
# command), to count them.
#
# Local checks (temporary, the owner's note): CI is deferred, so no workflow
# reports the required checks yet. While LOCAL_CHECKS is 1 and origin/main has no
# .github/workflows/ci.yml, a required check that never ran is no refusal. The guard
# then checks out the judged head in a throwaway worktree (PR_MERGE_LOCAL_DIR, default
# ${TMPDIR:-/tmp}/pr-merge-local-checks-<repo folder>, so repos on one machine never wait
# on each other) and runs bash scripts/check.sh --all there: doc
# links, PR shape with the PR's title and body, every script test and scripts/test.sh.
# It merges only when that exits 0, pinned to the head it checked. The head must hold
# the tip of origin/main, so the tree it checks is the tree that lands: a PR behind
# main is refused like stale checks (gh pr update-branch <number>, or --refresh). One
# run at a time: a lock directory next to the worktree refuses a second run while the
# first is alive. It refuses when gh cannot give the PR's title and body. Every other
# rule still applies: a draft, a failing or pending check, a conflict, a CI rule path
# without --allow-ci-change. A dry run names the local checks and does not run them. The day
# ci.yml is on main this turns itself off and the checks come from CI again; the CI ticket
# removes this block. PR_MERGE_LOCAL_CHECKS=0 turns it off by hand.
set -euo pipefail

# The check names a PR with code changes must have passed.
REQUIRED_CHECKS=(
    "pr-shape"
    "ci / test"
)

LOCAL_CHECKS=1

# A PR whose every file matches one of these case globs starts no CI. This is the
# paths-ignore list .github/workflows/ci.yml must carry; test-pr-merge.sh pins it,
# and fails on drift with ci.yml once that file exists.
IGNORED_PATHS=(
    "*.md"
    "docs/*"
    "LICENSE"
    ".github/ISSUE_TEMPLATE/*"
)

# A PR that changes a path matching CI_RULE_PATHS and not CI_RULE_EXCEPTIONS needs a
# maintainer's review and --allow-ci-change=<sha>.
CI_RULE_PATHS=(
    "scripts/*"
    ".github/*"
    ".githooks/*"
)
CI_RULE_EXCEPTIONS=(
    ".github/ISSUE_TEMPLATE/*"
    ".github/pull_request_template.md"
)

# Files that change what CI checks. A PR whose head lacks the newest commit
# on origin/main that touched one of these ran its checks under older rules.
RULE_PATHS=(
    "scripts/pr-shape.sh"
    ".github/workflows/ci.yml"
)

usage() {
    sed -n '2,/turns it off by hand/p' "$0" | sed 's/^# \{0,1\}//'
}

retry_secs="${PR_MERGE_RETRY_SECS:-15 30 60 90}"

gh_call() {
    local err rc delay tries=0 waited=0 kind=graphql
    [ "$1" = "api" ] && [ "${2:-}" != "graphql" ] && kind=rest
    err="$(mktemp "${TMPDIR:-/tmp}/pr-merge-gh.XXXXXX")"
    for delay in $retry_secs last; do
        tries=$((tries + 1))
        [ -z "${TK_GH_TRACE:-}" ] || printf 'pr-merge\t%s\tgh %s %s\n' "$kind" "$1" "${2:-}" >>"$TK_GH_TRACE"
        rc=0
        gh "$@" 2>"$err" || rc=$?
        if [ "$rc" -eq 0 ] || ! grep -qiE 'rate limit|HTTP 429' "$err"; then
            cat "$err" >&2
            rm -f "$err"
            return "$rc"
        fi
        [ "$delay" != "last" ] || break
        echo "pr-merge: GitHub rate limit on gh $1 ${2:-} (try $tries), retrying in ${delay}s" >&2
        sleep "$delay"
        waited=$((waited + ${delay%.*}))
    done
    cat "$err" >&2
    rm -f "$err"
    echo "pr-merge: GitHub rate limit: gh $1 ${2:-} was refused $tries times over ${waited}s. This is a rate limit, not a refusal: rerun in a few minutes" >&2
    return 4
}

merge_pr() {
    local delay rc merged
    for delay in $retry_secs last; do
        rc=0
        retry_secs="" gh_call pr merge "$number" --squash --delete-branch --match-head-commit "$head" || rc=$?
        [ "$rc" -eq 4 ] || return "$rc"
        merged="$(gh_call api "repos/{owner}/{repo}/pulls/$number" --jq .merged)" || merged=""
        if [ "$merged" = "true" ]; then
            echo "pr-merge: #$number is merged; GitHub refused a later step of gh pr merge with a rate limit, so its branch may still exist" >&2
            return 0
        fi
        if [ "$merged" != "false" ]; then
            echo "pr-merge: GitHub rate limit on the merge of #$number, and its state could not be read: check whether it merged before you rerun" >&2
            return 4
        fi
        [ "$delay" != "last" ] || break
        echo "pr-merge: #$number is not merged yet, retrying the merge in ${delay}s" >&2
        sleep "$delay"
    done
    echo "pr-merge: GitHub rate limit: every merge call for #$number was refused and the PR is not merged; rerun in a few minutes" >&2
    return 4
}

dry=0
allow_sha=""
all=0
wait=0
refresh=0
timeout=900
timeout_set=0
number=""
while [ $# -gt 0 ]; do
    case "$1" in
    --help | -h)
        usage
        exit 0
        ;;
    --dry-run) dry=1 ;;
    --all) all=1 ;;
    --wait) wait=1 ;;
    --refresh) refresh=1 ;;
    --allow-ci-change | --allow-ci-change=)
        echo "pr-merge: --allow-ci-change needs the reviewed head sha: --allow-ci-change=<sha>" >&2
        exit 2
        ;;
    --allow-ci-change=*)
        allow_sha="${1#--allow-ci-change=}"
        case "$allow_sha" in
        *[!0-9a-fA-F]*)
            echo "pr-merge: --allow-ci-change=<sha> takes a hex sha, got: $allow_sha" >&2
            exit 2
            ;;
        esac
        if [ "${#allow_sha}" -lt 7 ] || [ "${#allow_sha}" -gt 40 ]; then
            echo "pr-merge: --allow-ci-change=<sha> takes a full sha or a prefix of 7 or more characters" >&2
            exit 2
        fi
        allow_sha="$(printf '%s' "$allow_sha" | tr 'A-F' 'a-f')"
        ;;
    --timeout)
        case "${2:-}" in
        '' | *[!0-9]*)
            echo "pr-merge: --timeout needs a number of seconds" >&2
            exit 2
            ;;
        esac
        timeout="$2"
        timeout_set=1
        shift
        ;;
    -*)
        echo "pr-merge: unknown option $1" >&2
        exit 2
        ;;
    *)
        [ -z "$number" ] || {
            echo "pr-merge: one PR number only" >&2
            exit 2
        }
        number="$1"
        ;;
    esac
    shift
done
if [ "$all" -eq 1 ]; then
    if [ -n "$allow_sha" ]; then
        echo "pr-merge: --allow-ci-change names one PR, so it does not combine with --all" >&2
        exit 64
    fi
    if [ "$dry" -eq 0 ] || [ -n "$number" ] || [ "$wait" -eq 1 ] || [ "$refresh" -eq 1 ] || [ "$timeout_set" -eq 1 ]; then
        echo "pr-merge: --all works only as --dry-run --all, with no PR number, --wait, --refresh or --timeout" >&2
        exit 64
    fi
else
    case "$number" in
    '' | *[!0-9]*)
        echo "pr-merge: give a PR number" >&2
        exit 2
        ;;
    esac
fi
if [ "$refresh" -eq 1 ]; then
    if [ "$dry" -eq 1 ]; then
        echo "pr-merge: --refresh changes the PR, so it does not combine with --dry-run" >&2
        exit 2
    fi
    wait=1
fi
if [ "$timeout_set" -eq 1 ] && [ "$wait" -eq 0 ]; then
    echo "pr-merge: --timeout needs --wait" >&2
    exit 2
fi

# One GraphQL read, judged from its JSON (never from a piped `gh pr checks`).
# The rollup lists every run on the head commit, across workflow runs, so each
# check name is judged by its newest entry only. Newest = latest startedAt, then
# completedAt, then the worse class. A queued or in-progress entry with no real
# start time counts as the newest. A CheckRun is pending until COMPLETED, ok on SUCCESS, NEUTRAL or SKIPPED,
# failing otherwise. A status context is ok on SUCCESS, pending on PENDING or
# EXPECTED, failing otherwise. The names of the ok checks come back in `ok=`
# (a name never holds a comma). `ambiguous=` lists the required names whose entries
# come from more than one producer (workflow name plus kind).
REQ_JSON="$(printf '"%s",' "${REQUIRED_CHECKS[@]}")"
REQ_JSON="[${REQ_JSON%,}]"
# shellcheck disable=SC2016
JQ_BODY='
def cls:
  if .__typename == "StatusContext" then
    (if .state == "SUCCESS" then "ok"
     elif (.state == "PENDING" or .state == "EXPECTED") then "pending"
     else "failing" end)
  elif .status != "COMPLETED" then "pending"
  elif (.conclusion == "SUCCESS" or .conclusion == "NEUTRAL" or .conclusion == "SKIPPED") then "ok"
  else "failing" end;
def nm: (.name // .context);
def rank: if cls == "ok" then 0 elif cls == "pending" then 1 else 2 end;
def started: (.startedAt // .createdAt // "");
def stamp:
  if cls == "pending" and (started == "" or (started | startswith("0001"))) then "9999"
  else started end;
def newest: group_by(nm) | map(sort_by([stamp, (.completedAt // ""), rank]) | last);
def producer: ((.workflowName // "") + "|" + (.__typename // ""));
(.statusCheckRollup // []) as $all
| ($all | newest) as $checks
| "draft=\(.isDraft)",
  "mergeable=\(.mergeable)",
  "failing=\([$checks[] | select(cls == "failing") | nm] | join(","))",
  "ambiguous=\([req[] as $n | select([$all[] | select(nm == $n) | producer] | unique | length > 1) | $n] | join(","))",
  "pending=\([$checks[] | select(cls == "pending") | nm] | join(","))",
  "ok=\([$checks[] | select(cls == "ok") | nm] | join(","))",
  "head=\(.headRefOid // "")",
  ((.files // [])[] | "file=\(.path)")
'
JQ="def req: ${REQ_JSON};${JQ_BODY}"

draft="" mergeable="" failing="" pending="" okchecks="" ambiguous="" head=""
owed="" ci_paths="" nfiles=0 code_files=0

# ignored <path>: 0 when the path is one CI ignores
ignored() {
    local pattern
    for pattern in "${IGNORED_PATHS[@]}"; do
        # shellcheck disable=SC2254
        case "$1" in $pattern) return 0 ;; esac
    done
    return 1
}

# ci_rule_path <path>: 0 when the path is one CI runs or configures and no exception covers it
ci_rule_path() {
    local pattern
    for pattern in "${CI_RULE_EXCEPTIONS[@]}"; do
        # shellcheck disable=SC2254
        case "$1" in $pattern) return 1 ;; esac
    done
    for pattern in "${CI_RULE_PATHS[@]}"; do
        # shellcheck disable=SC2254
        case "$1" in $pattern) return 0 ;; esac
    done
    return 1
}

# Read the PR once and fill the variables above.
load() {
    local out line path rc=0
    out="$(gh_call pr view "$number" --json statusCheckRollup,isDraft,mergeable,files,headRefOid --jq "$JQ")" || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "pr-merge: gh could not read PR $number" >&2
        [ "$rc" -eq 4 ] && return 4
        return 1
    fi
    draft="" mergeable="" failing="" pending="" okchecks="" ambiguous="" head=""
    owed="" ci_paths="" nfiles=0 code_files=0
    while IFS= read -r line; do
        case "$line" in
        draft=*) draft="${line#draft=}" ;;
        mergeable=*) mergeable="${line#mergeable=}" ;;
        failing=*) failing="${line#failing=}" ;;
        pending=*) pending="${line#pending=}" ;;
        ok=*) okchecks="${line#ok=}" ;;
        ambiguous=*) ambiguous="${line#ambiguous=}" ;;
        head=*) head="${line#head=}" ;;
        file=*)
            nfiles=$((nfiles + 1))
            path="${line#file=}"
            ignored "$path" || code_files=$((code_files + 1))
            ci_rule_path "$path" && ci_paths="${ci_paths:+$ci_paths, }$path"
            ;;
        esac
    done <<EOF
$out
EOF
    # gh may cap the file list. A PR that long counts as changing code.
    if [ "$nfiles" -ge 100 ]; then
        code_files=$((code_files + 1))
        ci_paths="${ci_paths:+$ci_paths, }(100 or more files, not all listed)"
    fi
    # The checks this PR owes: all of them when it changes code, none when CI ignores it.
    if [ "$code_files" -gt 0 ]; then
        owed="$(printf '%s,' "${REQUIRED_CHECKS[@]}")"
        owed="${owed%,}"
    fi
}

# missing_required: the owed checks that are neither ok, failing nor pending,
# so GitHub has not registered them yet. Comma separated, empty when none.
missing_required() {
    local name missing=""
    [ -n "$owed" ] || return 0
    for name in "${REQUIRED_CHECKS[@]}"; do
        case ",$owed," in *",$name,"*) ;; *) continue ;; esac
        case ",$okchecks,$failing,$pending," in *",$name,"*) continue ;; esac
        missing="${missing:+$missing,}$name"
    done
    printf '%s' "$missing"
}

# Wait on the PR's own rollup, never a filtered run list: those can lag.
# A draft skips the wait and is refused by judge.
wait_for_checks() {
    local interval start commas missing
    interval="${PR_MERGE_POLL_SECS:-15}"
    start=$SECONDS
    # Right after a push the rollup is empty: no check has registered yet, so an
    # owed check that is not listed also means wait. GitHub also reports mergeable
    # UNKNOWN until it computes it: wait that out too.
    while [ "$draft" != "true" ]; do
        if [ -z "$pending" ]; then
            missing="$(missing_required)"
            if [ -n "$missing" ] && [ -z "$failing" ] && [ "$local_mode" -eq 0 ]; then
                pending="(not registered yet: $missing)"
            elif [ "$mergeable" = "UNKNOWN" ] && [ -z "$failing" ]; then
                pending="(mergeability UNKNOWN)"
            else
                break
            fi
        fi
        if [ $((SECONDS - start)) -ge "$timeout" ]; then
            echo "pr-merge: timed out after ${timeout}s waiting on #$number, still pending: $pending" >&2
            echo "pr-merge: fix: a run that stays queued is stuck, so cancel and rerun it with gh run cancel <id>, then gh run rerun <id> (get the id from gh api \"repos/{owner}/{repo}/actions/runs?per_page=10\")" >&2
            exit 1
        fi
        commas="${pending//[^,]/}"
        echo "pr-merge: waiting on $((${#commas} + 1)) pending check(s) of #$number ($((SECONDS - start))s of ${timeout}s): $pending" >&2
        sleep "$interval"
        load || exit $?
    done
}

local_mode=0
detect_local_mode() {
    local_mode=0
    [ "$LOCAL_CHECKS" -eq 1 ] && [ "${PR_MERGE_LOCAL_CHECKS:-1}" != "0" ] || return 0
    git fetch -q origin main 2>/dev/null || return 0
    git rev-parse -q --verify "origin/main^{commit}" >/dev/null 2>&1 || return 0
    git cat-file -e "origin/main:.github/workflows/ci.yml" 2>/dev/null || local_mode=1
}

local_dir_default() {
    local common name tmp="${TMPDIR:-/tmp}"
    common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
    name="$(basename "$(dirname "${common:-$PWD/.git}")" | tr -c 'A-Za-z0-9._\n-' '_')"
    printf '%s/pr-merge-local-checks-%s' "${tmp%/}" "$name"
}

run_local_checks() {
    local dir title body holder rc=0 grc=0
    dir="${PR_MERGE_LOCAL_DIR:-$(local_dir_default)}"
    if ! git cat-file -e "$head^{commit}" 2>/dev/null && ! git fetch -q origin "pull/$number/head"; then
        echo "pr-merge: refused #$number: git could not fetch the head, so the local checks cannot run" >&2
        return 1
    fi
    title="$(gh_call api "repos/{owner}/{repo}/pulls/$number" --jq .title)" || grc=$?
    [ "$grc" -ne 0 ] || body="$(gh_call api "repos/{owner}/{repo}/pulls/$number" --jq '.body // ""')" || grc=$?
    if [ "$grc" -eq 4 ]; then
        echo "pr-merge: GitHub rate limit: gh could not read the PR title and body of #$number, nothing merged; rerun in a few minutes" >&2
        return 4
    fi
    if [ "$grc" -ne 0 ] || [ -z "$title" ]; then
        echo "pr-merge: refused #$number: gh could not read the PR title and body, so PR shape cannot be checked" >&2
        return 1
    fi
    if ! mkdir "$dir.lock" 2>/dev/null; then
        holder="$(cat "$dir.lock/pid" 2>/dev/null || true)"
        if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
            echo "pr-merge: refused #$number: another pr-merge (pid $holder) is running the local checks in $dir; rerun when it ends" >&2
            return 1
        fi
    fi
    echo $$ > "$dir.lock/pid"
    git worktree remove --force "$dir" >/dev/null 2>&1 || true
    if [ -e "$dir" ]; then
        rm -f "$dir.lock/pid"
        rmdir "$dir.lock" 2>/dev/null || true
        echo "pr-merge: refused #$number: $dir exists and is not a worktree of this repo; move it away, then rerun" >&2
        return 1
    fi
    if ! git worktree add -q --detach "$dir" "$head"; then
        rm -f "$dir.lock/pid"
        rmdir "$dir.lock" 2>/dev/null || true
        echo "pr-merge: refused #$number: git could not check out $head in $dir" >&2
        return 1
    fi
    echo "pr-merge: no CI yet, so the local checks run on $head: bash scripts/check.sh --all in $dir" >&2
    (cd "$dir" && CHECK_PR_TITLE="$title" CHECK_PR_BODY="$body" bash scripts/check.sh --all) >&2 || rc=$?
    git worktree remove --force "$dir" >/dev/null 2>&1 || true
    rm -f "$dir.lock/pid"
    rmdir "$dir.lock" 2>/dev/null || true
    if [ "$rc" -ne 0 ]; then
        echo "pr-merge: refused #$number: the local checks failed (bash scripts/check.sh --all, exit $rc); fix the first FAIL above, push, rerun" >&2
        return 1
    fi
    echo "pr-merge: local checks passed on $head" >&2
    return 0
}

# One reason per line. git_failed marks a refusal caused by a git failure, not by the PR.
refusals=""
local_owed=""
git_failed=0
stale_refused=0
nrefusals=0
refuse() {
    refusals="${refusals}${1}
"
    nrefusals=$((nrefusals + 1))
}

# Checks older than the CI rules. CI runs on the PR merged with main at run time, so a
# rule that changed on main afterwards never ran on this PR. The test is plain: the
# newest main commit that touched a rule path must be in the PR head, which forces
# an update after a rule change. Any git failure refuses (never falls open).
stale_rules() {
    local rule_commit rule_files rule_sub rc
    if ! git fetch -q origin main; then
        git_failed=1
        refuse "git could not fetch origin main, so the rules cannot be checked"
        return
    fi
    if ! rule_commit="$(git log -1 --format=%H origin/main -- "${RULE_PATHS[@]}")"; then
        git_failed=1
        refuse "git could not read the rule history of origin/main"
        return
    fi
    [ -n "$rule_commit" ] || return 0
    if ! git cat-file -e "$head^{commit}" 2>/dev/null && ! git fetch -q origin "pull/$number/head"; then
        git_failed=1
        refuse "git could not fetch the head of #$number, so the rules cannot be checked"
        return
    fi
    rc=0
    git merge-base --is-ancestor "$rule_commit" "$head" 2>/dev/null || rc=$?
    case "$rc" in
    0) return 0 ;;
    1)
        rule_files="$(git diff-tree --no-commit-id --name-only -r "$rule_commit" -- "${RULE_PATHS[@]}" | paste -sd, - | sed 's/,/, /g')"
        rule_sub="$(git log -1 --format=%s "$rule_commit")"
        refuse "checks are older than the last change to the CI rules: $rule_files changed in ${rule_commit:0:9} on main ($rule_sub) and is not in this PR. Fix: gh pr update-branch $number (merges main into the PR, no force push) or bash scripts/pr-merge.sh --refresh --wait $number, then wait for CI"
        stale_refused=1
        ;;
    *)
        git_failed=1
        refuse "git could not compare the head with the rule commit ${rule_commit:0:9}"
        ;;
    esac
}

# The one judgment, for the PR that load just read. It fills refusals and merges nothing.
judge() {
    local missing behind
    refusals=""
    local_owed=""
    nrefusals=0
    git_failed=0
    stale_refused=0
    if [ -n "$head" ]; then
        stale_rules
    fi

    [ "$draft" != "true" ] || refuse "the PR is a draft"
    if [ -n "$ci_paths" ]; then
        if [ -z "$allow_sha" ]; then
            refuse "changes CI rule paths ($ci_paths): a maintainer reviews them, then reruns with --allow-ci-change=<reviewed head sha> (it lifts only this refusal)"
        else
            case "$head" in
            "$allow_sha"*) [ -n "$head" ] || refuse "gh did not report the head commit, so --allow-ci-change=$allow_sha cannot be matched" ;;
            *) refuse "changes CI rule paths ($ci_paths) and the head is ${head:-unknown}, not the reviewed $allow_sha: review the new head, then rerun with --allow-ci-change=<its sha>" ;;
            esac
        fi
    fi
    [ -z "$failing" ] || refuse "failing check: $failing"
    [ -z "$pending" ] || refuse "pending check: $pending"
    [ -z "$ambiguous" ] || refuse "required check reported by more than one workflow or app (a PR may add a workflow that emits the same name): $ambiguous"
    # A PR that changes code owes every required check. A missing one has not run:
    # a pass with no checks at all would prove nothing.
    missing="$(missing_required)"
    if [ -n "$missing" ] && [ -z "$failing" ] && [ -z "$pending" ]; then
        if [ "$local_mode" -eq 1 ]; then
            behind=0
            git merge-base --is-ancestor origin/main "$head" 2>/dev/null || behind=$?
            if [ "$stale_refused" -eq 1 ] || [ "$git_failed" -eq 1 ]; then
                :
            elif [ "$behind" -eq 0 ]; then
                local_owed="$missing"
            elif [ "$behind" -eq 1 ]; then
                refuse "the PR is behind main, so the local checks would not test the tree that lands. Fix: gh pr update-branch $number (merges main into the PR, no force push) or bash scripts/pr-merge.sh --refresh --wait $number"
                stale_refused=1
            else
                git_failed=1
                refuse "git could not compare the head with origin/main, so the local checks cannot run"
            fi
        else
            refuse "required check has not passed (not run yet): $missing"
        fi
    fi
    case "$mergeable" in
    MERGEABLE) ;;
    CONFLICTING) refuse "merge conflicts with the base branch" ;;
    *) refuse "mergeability is $mergeable, try again in a minute" ;;
    esac

    [ -n "$head" ] || refuse "gh did not report the head commit, so the merge cannot be pinned"
    # The kit gates one head and exports it. A PR that moved since then was not gated.
    if [ -n "${KIT_MERGE_HEAD_COMMIT:-}" ] && [ -n "$head" ] && [ "$head" != "$KIT_MERGE_HEAD_COMMIT" ]; then
        refuse "the head is $head, not the ${KIT_MERGE_HEAD_COMMIT} the kit gated; nothing merged"
    fi
    return 0
}

# --dry-run --all: judge every open PR with the same functions, print one line each.
# Returns 0 all would merge (or none open), 1 some refused, 2 gh or git failed.
dry_run_all() {
    local list pn pauthor ptitle verdict reasons refused=0 broken=0 limited=0 lrc=0
    # shellcheck disable=SC2016
    list="$(gh_call api --paginate "repos/{owner}/{repo}/pulls?state=open&per_page=100" \
        --jq '.[] | "\(.number)\t\(.user.login // "ghost")\t\(.title | gsub("[\\t\\r\\n]"; " "))"')" || lrc=$?
    if [ "$lrc" -ne 0 ]; then
        echo "pr-merge: gh could not list the open PRs" >&2
        [ "$lrc" -eq 4 ] && return 4
        return 2
    fi
    if [ -z "$list" ]; then
        echo "no open PRs"
        return 0
    fi
    # The list rides fd 3 so no command in the loop can read it from stdin.
    while IFS=$'\t' read -r -u 3 pn pauthor ptitle; do
        number="$pn"
        lrc=0
        load || lrc=$?
        if [ "$lrc" -eq 4 ]; then
            limited=1
            verdict="not judged: GitHub rate limit"
        elif [ "$lrc" -ne 0 ]; then
            broken=1
            verdict="refused: gh could not read the PR"
        else
            judge
            [ "$git_failed" -eq 0 ] || broken=1
            if [ -z "$refusals" ]; then
                verdict="would merge"
                [ -z "$local_owed" ] || verdict="would merge after local checks"
            else
                refused=$((refused + 1))
                reasons="$(printf '%s' "$refusals" | awk 'NR > 1 { printf "; " } { printf "%s", $0 }')"
                verdict="refused: $reasons"
            fi
        fi
        printf '#%s %s %s | %s\n' "$pn" "$pauthor" "$verdict" "${ptitle:0:50}"
    done 3<<EOF
$list
EOF
    [ "$limited" -eq 0 ] || return 4
    [ "$broken" -eq 0 ] || return 2
    [ "$refused" -eq 0 ] || return 1
    return 0
}

# --refresh: bring the PR branch up to date with main on GitHub, then wait for the new
# run. The old head's checks are never reused: the loop waits until gh shows a new head.
refresh_branch() {
    local old_head="$head" interval start err urc=0
    if [ -n "${KIT_MERGE_HEAD_COMMIT:-}" ]; then
        echo "pr-merge: --refresh skipped: the kit gated head $KIT_MERGE_HEAD_COMMIT and an update would change it" >&2
        return 1
    fi
    err="$(gh_call pr update-branch "$number" 2>&1)" || urc=$?
    if [ "$urc" -eq 4 ]; then
        printf '%s\n' "$err" >&2
        exit 4
    elif [ "$urc" -ne 0 ]; then
        echo "pr-merge: refused #$number: gh pr update-branch failed: $err" >&2
        exit 1
    fi
    echo "pr-merge: #$number updated from main (merge commit), waiting for the new checks" >&2
    interval="${PR_MERGE_POLL_SECS:-15}"
    start=$SECONDS
    while [ "$head" = "$old_head" ]; do
        if [ $((SECONDS - start)) -ge "$timeout" ]; then
            echo "pr-merge: timed out after ${timeout}s waiting for #$number to show the updated head" >&2
            exit 1
        fi
        sleep "$interval"
        load || exit $?
    done
    wait_for_checks
}

detect_local_mode
if [ "$all" -eq 1 ]; then
    rc=0
    dry_run_all || rc=$?
    exit "$rc"
fi

load || exit $?
if [ "$wait" -eq 1 ]; then
    wait_for_checks
fi
judge
if [ "$refresh" -eq 1 ] && [ "$stale_refused" -eq 1 ] && [ "$nrefusals" -eq 1 ] && [ "$git_failed" -eq 0 ]; then
    if refresh_branch; then
        judge
    fi
fi

if [ -n "$refusals" ]; then
    while IFS= read -r reason; do
        echo "pr-merge: refused #$number: $reason" >&2
    done <<EOF
${refusals%?}
EOF
    exit 1
fi

if [ "$dry" -eq 1 ]; then
    if [ -n "$local_owed" ]; then
        echo "pr-merge: #$number would merge after local checks (dry run, nothing checked or merged)"
    else
        echo "pr-merge: #$number would merge (dry run, nothing merged)"
    fi
    exit 0
fi
if [ -n "$local_owed" ]; then
    run_local_checks || exit $?
fi
echo "pr-merge: #$number is clear, merging head $head"
merge_pr

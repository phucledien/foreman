#!/bin/bash
# pr-shape.sh - check the shape of one pull request. Runs in CI (job pr-shape)
# and by hand.
#
#   PR_TITLE='feat(x): y' PR_BODY='...' BASE_SHA=<sha> HEAD_SHA=<sha> bash scripts/pr-shape.sh
#
# Checks, each with a reason and a fix:
#   1. title      conventional commit subject, 72 characters or less
#   2. proof      a behavior path changed, so the PR adds or changes a proof file
#                 under docs/verification/ (not README.md) that holds at least
#                 one `Exit:` line, one `Output:` line followed by a non-empty
#                 line, one line that starts `Verdict: RED` or `Verdict: FAIL`
#                 (any case: the negative control), and the words "negative
#                 control". Or the body has a line
#                 `no-proof: <reason of 10+ characters>`, for a change with no
#                 behavior effect (a comment, a rename, formatting)
#   3. dashes     no em dash or en dash in added lines of text files. App and
#                 package source under apps/ and packages/ is skipped: a dash
#                 glyph there can be product copy, not prose
#   4. shellcheck severity warning on changed shell scripts
#   5. evidence   the body links nothing on an evidence branch (pr-evidence,
#                 evidence/..., or a blob/tree/raw URL whose top folder is
#                 pr-<n>/). Evidence lives in the PR: screens under
#                 docs/verification/<slug>/ linked by head sha
# Behavior path: mirrors the agent kit lib/gate/proof-ledger.sh (_nondoc_paths):
# any changed file that is not documentation. A doc is *.md, *.txt, *.markdown,
# a .kit.toml, or a file under a docs/ tree with a documentation or asset
# extension (rst adoc png jpg jpeg gif webp pdf csv; html and svg only under the
# repo-root docs/). A path that looks like a secret is never a doc. Everything
# else counts: code, project files, scripts, workflows, .claude/settings.json.
# The kit's subject-word rule is not mirrored. The diff is BASE_SHA...HEAD_SHA.
# Without shellcheck on PATH the check is skipped locally and fails when
# CI=true. Exit 1 on any failure, 2 on bad usage. bash 3.2 safe.
set -uo pipefail

title="${PR_TITLE-}"
body="${PR_BODY-}"
if [ -z "${BASE_SHA-}" ] || [ -z "${HEAD_SHA-}" ]; then
    echo "pr-shape: set BASE_SHA and HEAD_SHA (and PR_TITLE, PR_BODY)" >&2
    exit 2
fi

if ! name_status="$(git diff --name-status -M "$BASE_SHA...$HEAD_SHA" 2>&1)"; then
    echo "pr-shape: git diff $BASE_SHA...$HEAD_SHA failed: $name_status" >&2
    exit 2
fi

fails=0
ok() { printf 'ok    %s\n' "$1"; }
fail() { # fail <reason> <fix>
    printf 'FAIL  %s\n      fix: %s\n' "$1" "$2"
    fails=$((fails + 1))
}

# nondoc_paths: stdin paths minus the documentation. Copied from the agent kit
# lib/gate/proof-ledger.sh (_nondoc_paths) so kit users and CI agree.
nondoc_paths() {
    awk '{ lc = tolower($0) }
        lc ~ /(^|\/)[^\/]*credentials?[^\/]*$|(^|\/)secrets?\/|\.(pem|key|p12|pfx)$|(^|\/)\.env/ { print; next }
        $0 ~ /\.(md|txt|markdown)$/ || $0 ~ /(^|\/)\.kit\.toml$/ { next }
        ($0 ~ /(^|\/)docs\// && $0 ~ /\.(rst|adoc|png|jpe?g|gif|webp|pdf|csv)$/) || ($0 ~ /^docs\// && $0 ~ /\.(html?|svg)$/) { next }
        { print }'
}

all_paths="" proof_files="" shell_files=""
while IFS=$'\t' read -r status p1 p2; do
    [ -n "$status" ] || continue
    path="${p2:-$p1}"
    all_paths="${all_paths}${p1}
${path}
"
    case "$status" in D*) continue ;; esac
    case "$path" in
    docs/verification/README.md | docs/verification/*/README.md) ;;
    docs/verification/*.md) proof_files="${proof_files}${path}
" ;;
    esac
    first="$(git show "$HEAD_SHA:$path" 2>/dev/null | sed -n 1p)"
    is_shell=0
    if printf '%s' "$first" | grep -Eq '^#![[:space:]]*([^ ]*/)?(env +)?(ba)?sh([[:space:]]|$)'; then
        is_shell=1
    else
        case "$path" in
        scripts/*.sh) is_shell=1 ;;
        esac
    fi
    if [ "$is_shell" -eq 1 ]; then shell_files="${shell_files}${path}
"; fi
done <<EOF
$name_status
EOF
behavior=0
if [ -n "$(printf '%s' "$all_paths" | nondoc_paths)" ]; then behavior=1; fi

# 1. title
title_re='^(feat|fix|refactor|docs|test|chore|ci|build|perf)(\([a-z0-9._/-]+\))?: .+'
if [[ "$title" =~ $title_re ]] && [ "${#title}" -le 72 ]; then
    ok "title is a conventional commit subject"
else
    fail "title: \"$title\" is not type(scope): subject with a known type and 72 characters or less (${#title} now)" \
        "rename the PR, for example: gh pr edit <number> --title 'fix(scripts): short subject'"
fi

# 2. proof. The file is read from HEAD_SHA. Blocks are `Command:` / `Exit:` /
# `Output:` / `Verdict:`; a leading space or tab on a line is allowed.
proof_missing() { # proof_missing <path>: one missing part per line, nothing when complete
    local text
    text="$(git show "$HEAD_SHA:$1" 2>/dev/null | tr -d '\r')"
    printf '%s\n' "$text" | grep -Eq '^[[:space:]]*Exit:' ||
        echo 'an "Exit:" line (the real exit code of a command)'
    printf '%s\n' "$text" | awk '
        prev && /[^[:space:]]/ { found = 1 }
        { prev = ($0 ~ /^[[:space:]]*Output:/) }
        END { exit !found }' ||
        echo 'an "Output:" line followed by a non-empty line (the pasted output)'
    printf '%s\n' "$text" | grep -Eiq '^[[:space:]]*Verdict: (RED|FAIL)' ||
        echo 'a line that starts "Verdict: RED" or "Verdict: FAIL" (the end of the negative control block)'
    printf '%s\n' "$text" | grep -Eiq 'negative control' ||
        echo 'the words "negative control"'
}
noproof=0
noproof_reason=""
while IFS= read -r line; do
    line="${line%$'\r'}"
    case "$line" in
    no-proof:*)
        reason="${line#no-proof:}"
        reason="${reason#"${reason%%[![:space:]]*}"}"
        if [ "${#reason}" -ge 10 ]; then
            noproof=1
            noproof_reason="$reason"
        fi
        ;;
    esac
done <<EOF
$body
EOF
proof_howto="a proof file is docs/verification/<slug>.md with Command/Exit/Output/Verdict blocks; the negative control block: bash scripts/negctl.sh \"<test command>\" \"<command that breaks one thing>\""
if [ "$behavior" -eq 0 ]; then
    ok "proof: no behavior path changed"
elif [ "$noproof" -eq 1 ]; then
    ok "proof: skipped by the body line no-proof: $noproof_reason"
elif [ -z "$proof_files" ]; then
    fail "proof: a behavior path changed and the PR adds or changes no proof file (docs/verification/<slug>.md, not README.md)" \
        "add docs/verification/<slug>.md with a green run and a negative control that ends \`Verdict: RED, as expected\`; $proof_howto. A change with no behavior effect puts \`no-proof: <reason, 10+ characters>\` in the PR body"
else
    proof_ok=0
    proof_good=""
    proof_report=""
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        miss="$(proof_missing "$f")"
        if [ -z "$miss" ]; then
            proof_ok=1
            proof_good="$f"
            break
        fi
        proof_report="${proof_report}      $f lacks:
$(printf '%s\n' "$miss" | sed 's/^/        - /')
"
    done <<EOF
$proof_files
EOF
    if [ "$proof_ok" -eq 1 ]; then
        ok "proof: $proof_good has Exit, Output, a Verdict RED or FAIL and a negative control"
    else
        fail "proof: no proof file in this PR holds the blocks CI looks for" \
            "complete one of these files; $proof_howto. Missing:"
        printf '%s' "$proof_report"
    fi
fi

# 3. dashes in added lines (binary files have no added lines in the diff)
em="$(printf '\342\200\224')"
en="$(printf '\342\200\223')"
dashes="$(git diff -U0 --no-color --no-ext-diff "$BASE_SHA...$HEAD_SHA" -- . ':(exclude)apps' ':(exclude)packages' ':(exclude)docs/design/canvas' 2>/dev/null |
    LC_ALL=C awk -v em="$em" -v en="$en" '
        /^diff --git / { hdr = 1; next }
        hdr && /^\+\+\+ / { f = substr($0, 7); hdr = 0; next }
        /^\+/ { if (index($0, em) || index($0, en)) print "      " f ": " substr($0, 2, 80) }')"
if [ -z "$dashes" ]; then
    ok "dashes: none in added lines (source under apps/ and packages/ is not read)"
else
    fail "dashes: an em dash or en dash in added lines (the rule is no dashes of either kind)" \
        "replace each with a comma, colon, semicolon, parentheses or a new sentence; lines:"
    printf '%s\n' "$dashes" | sed -n 1,10p
fi

# 4. shellcheck on changed shell scripts, read from HEAD_SHA, not the checkout
if [ -z "$shell_files" ]; then
    ok "shellcheck: no shell script changed"
elif ! command -v shellcheck >/dev/null 2>&1; then
    if [ "${CI-}" = "true" ]; then
        fail "shellcheck: not installed on this runner, and shell scripts changed" \
            "fix the workflow step that installs the pinned shellcheck before this check"
    else
        ok "shellcheck: skipped: shellcheck not installed"
    fi
else
    work="$(mktemp -d "${TMPDIR:-/tmp}/pr-shape.XXXXXX")"
    findings=""
    count=0
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        count=$((count + 1))
        mkdir -p "$work/$(dirname "$f")"
        git show "$HEAD_SHA:$f" >"$work/$f" 2>/dev/null
        shell_opt=()
        if ! sed -n 1p "$work/$f" | grep -q '^#!'; then shell_opt=(-s bash); fi
        if ! out="$(cd "$work" && shellcheck -S warning "${shell_opt[@]+"${shell_opt[@]}"}" -- "$f" 2>&1)"; then
            findings="${findings}${out}
"
        fi
    done <<EOF
$shell_files
EOF
    if [ -z "$findings" ]; then
        ok "shellcheck: $count shell script(s) clean at severity warning"
    else
        fail "shellcheck: findings at severity warning in a changed shell script" \
            "run shellcheck -S warning <file> and fix each finding; findings:"
        printf '%s' "$findings" | sed -n 1,30p | sed 's/^/      /'
    fi
fi

# 5. evidence stays in the PR. A link into an evidence branch fails the PR: a
# blob, tree or raw URL on a branch named pr-evidence or evidence/..., or on any
# ref with a pr-<n>/ top folder.
evidence_urls="$(printf '%s\n' "$body" |
    { grep -oE "https?://[^])\"'<> [:space:]]+" || true; } |
    { grep -E '/(blob|tree|raw|blame|commits)/(pr-evidence|evidence/)|/(blob|tree|raw)/[^/]+/pr-[0-9]+/|^https?://raw\.githubusercontent\.com/[^/]+/[^/]+/[^/]+/pr-[0-9]+/' || true; } |
    sort -u)"
if [ -z "$evidence_urls" ]; then
    ok "evidence: the body links no evidence branch"
else
    fail "evidence: the body links a file on an evidence branch (pr-evidence, evidence/..., or a pr-<n>/ folder); nothing goes to a side branch" \
        "commit the image under docs/verification/<slug>/ in this PR and link it by the head sha: https://github.com/<owner>/<repo>/blob/$HEAD_SHA/docs/verification/<slug>/<file>.png?raw=true . Links:"
    printf '%s\n' "$evidence_urls" | sed -n 1,10p | sed 's/^/      /'
fi

echo "pr-shape: $fails failed"
[ "$fails" -eq 0 ]

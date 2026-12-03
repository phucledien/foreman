#!/bin/bash
# test-check.sh - run check.sh and agent-lessons.sh in temp git repos, and check
# the lesson index, the skills, the hook wiring and the AGENTS.md order in this
# repo. No network, no real gh: a fake gh and a PATH with no gh at all stand in.
# scripts/test.sh is a stub in the temp repos: this tests check.sh, not it. The
# ci.yml checks print a skipped: line until .github/workflows/ci.yml exists. A
# temp dir is left behind (the repo never deletes); its path is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
unset CI CHECK_PR_TITLE CHECK_PR_BODY CHECK_BASE_REF || true
export CHECK_SH_NESTED=1
T="$(mktemp -d "${TMPDIR:-/tmp}/check-test.XXXXXX")"
echo "test dir: $T"

fails=0
ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; fails=$((fails + 1)); }
expect() { # expect <label> <condition command...>
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then ok "$label"; else bad "$label"; fi
}
has() { grep -Fq -- "$2" "$T/out-$1"; }
lacks() { ! grep -Fq -- "$2" "$T/out-$1"; }

mkbin() { # mkbin <dir> <tool>...
    local d="$1" t p
    shift
    mkdir -p "$d"
    for t in "$@"; do
        p="$(command -v "$t" 2>/dev/null || true)"
        case "$p" in /*) ln -sf "$p" "$d/$t" ;; esac
    done
}
TOOLS="bash git python3 awk sed grep mktemp dirname basename mkdir cat printf tr head tail sort cut wc ls cp mv rm date uname env sh cmp diff find xargs readlink shellcheck"
# shellcheck disable=SC2086
mkbin "$T/bin-nogh" $TOOLS

# A fake gh: pr view answers from FAKE_TITLE and FAKE_BODY, or fails when FAKE_NOPR=1.
mkdir -p "$T/bin-gh"
cat >"$T/bin-gh/gh" <<'EOF'
#!/bin/bash
[ "${FAKE_NOPR-}" = "1" ] && exit 1
case "$*" in
*"--json title"*) printf '%s\n' "$FAKE_TITLE" ;;
*"--json body"*) printf '%s\n' "$FAKE_BODY" ;;
*) exit 1 ;;
esac
EOF
chmod +x "$T/bin-gh/gh"
# shellcheck disable=SC2086
mkbin "$T/bin-gh" $TOOLS

R=""
n=0
g() { git -C "$R" -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
put() { # put <path> <content>
    mkdir -p "$R/$(dirname "$1")"
    printf '%s\n' "$2" >"$R/$1"
}
# put_proof <path>: a proof file with the blocks pr-shape reads
put_proof() {
    put "$1" "# Verification: a change

Command: bash scripts/test-x.sh
Exit: 0
Output:
PASS  one
Verdict: PASS

## Negative control

Command: bash scripts/test-x.sh
Exit: 1
Output:
FAIL  one
Verdict: RED, as expected"
}
# stub <path> <exit code> <last output line>: a stand-in script that logs its call
stub() {
    put "$1" "#!/bin/bash
echo \"\$0 \$*\" >>\"$T/calls\"
echo \"$3\"
exit $2"
}
# new_repo: a main with the real check scripts and stubs, origin/main at that commit, then a feature branch.
# NO_TEST_STUB=1 leaves scripts/test.sh out of the base.
new_repo() {
    n=$((n + 1))
    R="$T/repo$n"
    mkdir -p "$R/scripts"
    git -C "$R" init -q --template=
    git -C "$R" symbolic-ref HEAD refs/heads/main
    cp "$ROOT/scripts/check.sh" "$ROOT/scripts/check-doc-links.sh" "$ROOT/scripts/pr-shape.sh" "$ROOT/scripts/secret-scan.sh" "$R/scripts/"
    [ "${NO_TEST_STUB-}" = "1" ] || stub scripts/test.sh 0 "** TEST SUCCEEDED **"
    put README.md "readme"
    put docs/verification/old.md "old proof"
    g add -A
    g commit -q -m base
    g update-ref refs/remotes/origin/main "$(g rev-parse HEAD)"
    g checkout -q -b feat/x
}
commit_all() { # commit_all <subject>
    g add -A
    g commit -q -m "$1"
}
# run_check <name> <PATH dir> [VAR=value ...] -- [args]: output in $T/out-<name>, exit in $rc
run_check() {
    local name="$1" bindir="$2"
    shift 2
    local vars=()
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do
        vars+=("$1")
        shift
    done
    [ $# -eq 0 ] || shift
    rc=0
    (cd "$R" && env "${vars[@]+"${vars[@]}"}" PATH="$bindir" bash scripts/check.sh "$@") >"$T/out-$name" 2>&1 || rc=$?
}

# 1. a docs-only branch, no gh at all: clean
new_repo
put docs/a.md "plain doc"
commit_all "docs: add a page"
run_check docs "$T/bin-nogh"
expect "docs-only, gh absent: exit 0" [ "$rc" -eq 0 ]
expect "docs-only: title from the first commit" has docs "the title is the first commit subject"
expect "docs-only: pr-shape ran clean" has docs "pr-shape: 0 failed"
expect "docs-only: no heavier command" has docs "none: the changed paths need no project test"
expect "docs-only: ends with 0 failed" has docs "check: 0 failed"
expect "docs-only: doc links ran" has docs "check-doc-links: 0 links checked, 0 broken"

# 1b. a broken doc link fails the check and names file:line: target
new_repo
put docs/a.md "see [the guide](gone.md)"
commit_all "docs: add a page"
run_check badlink "$T/bin-nogh"
expect "broken doc link: exit 1" [ "$rc" -eq 1 ]
expect "broken doc link: file:line: target" has badlink "docs/a.md:1: gone.md"
expect "broken doc link: names the fix" has badlink "doc links: a relative link in a doc points at nothing"

# 1c. a line shaped like a token fails the check, by file and line, without printing it
new_repo
TOKEN="gh""p_$(printf '%36s' '' | tr ' ' a)"
put docs/a.md "token: $TOKEN"
commit_all "docs: add a page"
run_check secret "$T/bin-nogh"
expect "added token: exit 1" [ "$rc" -eq 1 ]
expect "added token: file and line" has secret "docs/a.md:1: looks like a GitHub token"
expect "added token: names the check" has secret "secret-scan: a line this branch adds looks like a secret"
expect "added token: the value is not printed" lacks secret "$TOKEN"

# 2. a changed script with no proof: fails and names the fix
new_repo
printf '#!/bin/bash\necho new\n' >"$R/scripts/new.sh"
commit_all "feat(scripts): add the new script"
run_check noproof "$T/bin-nogh"
expect "script without proof: exit 1" [ "$rc" -eq 1 ]
expect "script without proof: names the proof fix" has noproof "add docs/verification/<slug>.md"
expect "script without proof: counts a failure" lacks noproof "check: 0 failed"

# 3. the same branch with a proof and a body override: clean
put_proof docs/verification/new.md
commit_all "docs: proof for the new script"
run_check override "$T/bin-nogh" "CHECK_PR_TITLE=feat(scripts): add the new script" "CHECK_PR_BODY=Summary"
expect "proof plus CHECK_PR_BODY: exit 0" [ "$rc" -eq 0 ]
expect "proof plus CHECK_PR_BODY: says overrides" has override "CHECK_PR_TITLE and CHECK_PR_BODY values"
expect "proof plus CHECK_PR_BODY: proof seen" has override "ok    proof: docs/verification/new.md"

# 4. gh finds a PR: its title and body are used
run_check withpr "$T/bin-gh" "FAKE_TITLE=fix(scripts): from the open PR" "FAKE_BODY=Summary"
expect "open PR: exit 0" [ "$rc" -eq 0 ]
expect "open PR: says so" has withpr "title and body come from the open PR"
run_check badpr "$T/bin-gh" "FAKE_TITLE=Update stuff" "FAKE_BODY=Summary"
expect "open PR with a bad title: exit 1" [ "$rc" -eq 1 ]
expect "open PR with a bad title: names the title check" has badpr "FAIL  title"

# 5. gh present but no PR for the branch: falls back to the commit subject
run_check nopr "$T/bin-gh" FAKE_NOPR=1
expect "gh without a PR: still runs" has nopr "pr-shape:"
expect "gh without a PR: first commit subject" has nopr "the title is the first commit subject"

# 6. a changed script with a test script runs that test; a red test fails the check
new_repo
printf '#!/bin/bash\necho new\n' >"$R/scripts/new.sh"
printf '#!/bin/bash\necho "PASS  one"\necho "failures: 0"\n' >"$R/scripts/test-new.sh"
put_proof docs/verification/new.md
commit_all "feat(scripts): add the new script"
run_check testgreen "$T/bin-nogh"
expect "script test: exit 0" [ "$rc" -eq 0 ]
expect "script test: the matching test ran" has testgreen "script test: scripts/test-new.sh (failures: 0)"
printf '#!/bin/bash\necho "FAIL  one"\necho "failures: 1"\nexit 1\n' >"$R/scripts/test-new.sh"
commit_all "test(scripts): break the test"
run_check testred "$T/bin-nogh"
expect "red script test: exit 1" [ "$rc" -eq 1 ]
expect "red script test: names the test" has testred "FAIL  script test: scripts/test-new.sh failed"

# 7. the scripts/test.sh hint follows the changed paths: source under apps/ or
# packages/, never a doc there, never a look-alike folder
for src in apps/ios/App.swift packages/CoreKit/Sources/A.swift; do
    new_repo
    put "$src" "x"
    commit_all "docs: touch $src"
    run_check src "$T/bin-nogh"
    expect "$src: scripts/test.sh line" has src "scripts/test.sh (the project tests CI runs)"
done
for other in apps/README.md appsx/A.swift docs/apps/a.swift tools/packages/A.swift; do
    new_repo
    put "$other" "x"
    commit_all "docs: touch $other"
    run_check other "$T/bin-nogh"
    expect "$other: no scripts/test.sh line" lacks other "scripts/test.sh (the project tests CI runs)"
    expect "$other: says none" has other "none: the changed paths need no project test run"
done

# 8. --all runs scripts/test.sh and every script test; a red one fails
new_repo
printf '#!/bin/bash\necho "failures: 0"\n' >"$R/scripts/test-one.sh"
put_proof docs/verification/one.md
commit_all "chore(scripts): a test script"
: >"$T/calls"
run_check all "$T/bin-nogh" -- --all
expect "--all: exit 0" [ "$rc" -eq 0 ]
expect "--all: scripts/test.sh ran" grep -Fq "scripts/test.sh" "$T/calls"
expect "--all: the script test ran" has all "script test: scripts/test-one.sh (failures: 0)"
new_repo
stub scripts/test.sh 1 "** TEST FAILED **"
put docs/a.md "plain doc"
commit_all "docs: add a page"
run_check allred "$T/bin-nogh" -- --all
expect "--all, red scripts/test.sh: exit 1" [ "$rc" -eq 1 ]
expect "--all, red scripts/test.sh: names the step" has allred "FAIL  scripts/test.sh failed"
: >"$T/calls"
run_check plain "$T/bin-nogh"
expect "no --all: scripts/test.sh did not run" lacks plain "run   scripts/test.sh"
# 8b. --all before scripts/test.sh exists: a note, not a failure
NO_TEST_STUB=1 new_repo
put docs/a.md "plain doc"
commit_all "docs: add a page"
run_check notest "$T/bin-nogh" -- --all
expect "--all, no scripts/test.sh: exit 0" [ "$rc" -eq 0 ]
expect "--all, no scripts/test.sh: says skipped" has notest "note  scripts/test.sh: skipped, it does not exist yet"
expect "--all, no scripts/test.sh: no failure" has notest "check: 0 failed"

# 9. no origin/main ref: exit 2 and the fix
new_repo
g update-ref -d refs/remotes/origin/main
run_check noref "$T/bin-nogh"
expect "no origin/main: exit 2" [ "$rc" -eq 2 ]
expect "no origin/main: names the fix" has noref "git fetch origin main"

# 10. an uncommitted change is flagged
new_repo
put docs/a.md "plain doc"
commit_all "docs: add a page"
put docs/b.md "not committed"
run_check dirty "$T/bin-nogh"
expect "uncommitted file: noted" has dirty "uncommitted changes are not checked"

# 11. a bad flag
new_repo
run_check badflag "$T/bin-nogh" -- --nope
expect "unknown flag: exit 2" [ "$rc" -eq 2 ]

# 12. the ignored paths: check.sh carries the pinned list, and ci.yml carries the
# same list once it exists
for frag in '(^|/)[^/]*\.md$' '^docs/' '^LICENSE$' '^\.github/ISSUE_TEMPLATE/'; do
    expect "check.sh carries the ignore: $frag" grep -Fq -- "$frag" "$ROOT/scripts/check.sh"
done
CIY="$ROOT/.github/workflows/ci.yml"
if [ -f "$CIY" ]; then
    ci_ignore="$(awk '/^  pull_request:/ { f = 1; next } f && /paths-ignore:/ { gsub(/.*\[|\].*|"/, ""); gsub(/, */, " "); print; exit }' "$CIY")"
    expect "ci.yml paths-ignore is the list check.sh and pr-merge.sh copy" [ "$ci_ignore" = '**/*.md docs/** LICENSE .github/ISSUE_TEMPLATE/**' ]

    # 12b. the CI gate scripts are read from the base revision, never the PR's checkout
    # shellcheck disable=SC2016
    expect "ci.yml reads the gate scripts with git show from the base sha" grep -Fq 'git show "$BASE_SHA:scripts/$f"' "$CIY"
    # shellcheck disable=SC2016
    expect "ci.yml runs pr-shape.sh from the gate folder" grep -Fq 'run: bash "$RUNNER_TEMP/gate/pr-shape.sh"' "$CIY"
    # shellcheck disable=SC2016
    expect "ci.yml runs check-doc-links.sh from the gate folder" grep -Fq 'run: bash "$RUNNER_TEMP/gate/check-doc-links.sh"' "$CIY"
    expect "ci.yml never runs the PR's own pr-shape.sh as the gate" bash -c "! grep -Eq 'run: bash scripts/(pr-shape|check-doc-links)\\.sh' '$CIY'"
else
    echo "skipped: sections 12 and 12b (ci.yml paths-ignore and gate checks): .github/workflows/ci.yml does not exist yet"
fi

# 13. agent-lessons.sh prints the index and never fails
LR="$T/lessons"
mkdir -p "$LR/.claude/memory"
printf '# Lessons\n- [one](one.md): the first\n' >"$LR/.claude/memory/MEMORY.md"
rc=0
CLAUDE_PROJECT_DIR="$LR" bash "$ROOT/scripts/agent-lessons.sh" >"$T/out-lessons" 2>&1 || rc=$?
expect "lessons: exit 0" [ "$rc" -eq 0 ]
expect "lessons: prints the index" has lessons "- [one](one.md): the first"
mkdir -p "$T/empty"
rc=0
CLAUDE_PROJECT_DIR="$T/empty" bash "$ROOT/scripts/agent-lessons.sh" >"$T/out-nolessons" 2>&1 || rc=$?
expect "lessons, no index file: exit 0" [ "$rc" -eq 0 ]
expect "lessons, no index file: prints nothing" [ ! -s "$T/out-nolessons" ]
rc=0
(cd "$ROOT" && env -u CLAUDE_PROJECT_DIR bash scripts/agent-lessons.sh) >"$T/out-reallessons" 2>&1 || rc=$?
expect "lessons: works from the repo with no project dir set" [ "$rc" -eq 0 ]
expect "lessons: the repo index is not empty" [ -s "$T/out-reallessons" ]

# 14. the hooks are wired: the guard before every Bash call, the lessons at session
# start, and no agent kit hook
expect "settings: SessionStart runs agent-lessons.sh" grep -Fq 'scripts/agent-lessons.sh' "$ROOT/.claude/settings.json"
expect "settings: PreToolUse runs agent-guard.sh" grep -Fq 'scripts/agent-guard.sh' "$ROOT/.claude/settings.json"
expect "settings: no dwarves-kit command" bash -c "! grep -Fq 'dwarves-kit' '$ROOT/.claude/settings.json'"
if command -v jq >/dev/null 2>&1; then
    expect "settings: the guard is a PreToolUse hook on Bash" jq -e '[.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]?.command | select(test("scripts/agent-guard\\.sh"))] | length == 1' "$ROOT/.claude/settings.json"
    expect "settings: the lessons script is a SessionStart hook" jq -e '[.hooks.SessionStart[]? | .hooks[]?.command | select(test("scripts/agent-lessons\\.sh"))] | length == 1' "$ROOT/.claude/settings.json"
else
    echo "skipped: section 14 hook shape: jq is not installed"
fi

# 15. the lesson index and its notes are well formed
MEM="$ROOT/.claude/memory"
expect "memory: MEMORY.md exists" [ -f "$MEM/MEMORY.md" ]
expect "memory: MEMORY.md is under the 10,000 character hook cap" [ "$(wc -c <"$MEM/MEMORY.md")" -lt 10000 ]
for f in "$MEM"/*.md; do
    base="$(basename "$f")"
    [ "$base" != "MEMORY.md" ] || continue
    expect "memory: $base is in the index" grep -Fq "($base)" "$MEM/MEMORY.md"
    expect "memory: $base has a name line" grep -Eq '^name: ' "$f"
    expect "memory: $base has a description line" grep -Eq '^description: ' "$f"
    expect "memory: $base is under 1200 characters" [ "$(wc -c <"$f")" -le 1200 ]
done
while IFS= read -r link; do
    [ -n "$link" ] || continue
    expect "memory: index link $link exists" [ -f "$MEM/$link" ]
done <<EOF
$(grep -Eo '\]\([a-z0-9-]+\.md\)' "$MEM/MEMORY.md" | sed 's/^](//; s/)$//')
EOF

# 16. each project skill: name matches its folder, a description, under 90 lines
for s in "$ROOT"/.claude/skills/*/SKILL.md; do
    d="$(basename "$(dirname "$s")")"
    expect "skill $d: first line is the frontmatter fence" [ "$(sed -n 1p "$s")" = "---" ]
    expect "skill $d: name matches the folder" grep -Fxq "name: $d" "$s"
    expect "skill $d: has a description" grep -Eq '^description: .{20,}' "$s"
    expect "skill $d: under 90 lines" [ "$(wc -l <"$s")" -lt 90 ]
    expect "skill $d: has a Done when check" grep -Fq 'Done when' "$s"
done
expect "skill ship-pr exists" [ -f "$ROOT/.claude/skills/ship-pr/SKILL.md" ]

# 17. AGENTS.md keeps its title on line 1 and the section order
A="$ROOT/AGENTS.md"
expect "AGENTS.md: title on line 1" [ "$(sed -n 1p "$A")" = "# AGENTS.md" ]
order="$(grep -E '^## ' "$A" | tr '\n' '|')"
want="## Commands|## Dev loop|## Rules|## Read next|## Lessons|"
expect "AGENTS.md: section order" [ "$order" = "$want" ]

echo "failures: $fails"
[ "$fails" -eq 0 ]

#!/bin/bash
# test-pr-shape.sh - run pr-shape.sh against a temp git repo built per case. No
# network. The shellcheck cases run only when shellcheck is installed here; the
# "CI without shellcheck" case runs with a PATH that has none, so it always runs.
# Dash bytes are written as octal escapes so this file holds none itself.
# Leaves its temp dir behind (the repo never deletes); the path is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
SCRIPT="$PWD/scripts/pr-shape.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/pr-shape-test.XXXXXX")"
echo "test dir: $T"
EM="$(printf '\342\200\224')"
EN="$(printf '\342\200\223')"
HAVE_SC=0
command -v shellcheck >/dev/null 2>&1 && HAVE_SC=1

fails=0
ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; fails=$((fails + 1)); }
expect() { # expect <label> <condition command...>
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then ok "$label"; else bad "$label"; fi
}

R=""
n=0
g() { git -C "$R" -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c core.autocrlf=false -c core.hooksPath=/dev/null "$@"; }
put() { # put <path> <content>
    mkdir -p "$R/$(dirname "$1")"
    printf '%s\n' "$2" >"$R/$1"
}
# put_proof <path>: a proof file with the blocks check 2 reads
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
# new_repo: a base commit with a proof, a clean script and a doc.
new_repo() {
    n=$((n + 1))
    R="$T/repo$n"
    mkdir -p "$R"
    git -C "$R" init -q --template=
    git -C "$R" symbolic-ref HEAD refs/heads/main
    put README.md "readme"
    put docs/verification/old.md "old proof"
    put apps/ios/App.swift "// old"
    mkdir -p "$R/scripts"
    printf '#!/bin/bash\necho old\n' >"$R/scripts/old.sh"
    put docs/notes.md "base line with a ${EM} dash that the PR removes"
    g add -A
    g commit -q -m base
    BASE="$(g rev-parse HEAD)"
}
finish() { # finish: commit the working changes as the PR head
    g add -A
    g commit -q -m change
    HEAD_="$(g rev-parse HEAD)"
}

# run <name> <title> <body> [VAR=value ...]: output in $T/out-<name>, exit in $rc
run() {
    local name="$1" title="$2" body="$3"
    shift 3
    rc=0
    (cd "$R" && env -u CI PR_TITLE="$title" PR_BODY="$body" BASE_SHA="$BASE" HEAD_SHA="$HEAD_" "$@" bash "$SCRIPT") \
        >"$T/out-$name" 2>&1 || rc=$?
}
has() { grep -Fq -- "$2" "$T/out-$1"; }
lacks() { ! grep -Fq -- "$2" "$T/out-$1"; }

GOOD_TITLE="feat(scripts): add the thing"

# 1. good behavioral PR
new_repo
printf '#!/bin/bash\necho new\n' >"$R/scripts/new.sh"
put_proof docs/verification/new.md
finish
run good "$GOOD_TITLE" ""
expect "good behavioral PR: exit 0" [ "$rc" -eq 0 ]
expect "good behavioral PR: final line" has good "pr-shape: 0 failed"

# 2. bad titles
new_repo
put docs/new.md "doc"
finish
run t1 "Update stuff" ""
expect "bad title (no type): exit 1" [ "$rc" -eq 1 ]
expect "bad title: names the check and the fix" has t1 "FAIL  title"
expect "bad title: one failure" has t1 "pr-shape: 1 failed"
run t2 "feat(Scripts): add the thing" ""
expect "bad title (upper-case scope): exit 1" [ "$rc" -eq 1 ]
run t3 "feat(scripts): this subject is much too long for the seventy two character limit" ""
expect "title over 72 characters: exit 1" [ "$rc" -eq 1 ]
run t4 "docs(x): fine" ""
expect "title with scope: exit 0" [ "$rc" -eq 0 ]

# 3. behavior change without proof
new_repo
printf '#!/bin/bash\necho new\n' >"$R/scripts/new.sh"
finish
run noproof "$GOOD_TITLE" ""
expect "no proof: exit 1" [ "$rc" -eq 1 ]
expect "no proof: names the fix" has noproof "add docs/verification/<slug>.md"

# 5. dashes in added lines
new_repo
put docs/new.md "a line with an em ${EM} dash"
finish
run em "docs: add a doc" ""
expect "em dash in an added line: exit 1" [ "$rc" -eq 1 ]
expect "em dash: names the file" has em "docs/new.md"
new_repo
put docs/new.md "a line with an en ${EN} dash"
finish
run en "docs: add a doc" ""
expect "en dash in an added line: exit 1" [ "$rc" -eq 1 ]

# 6. a dash only in a removed line passes
new_repo
put docs/notes.md "base line with the dash removed"
finish
run removed "docs: drop a dash" ""
expect "dash only in a removed line: exit 0" [ "$rc" -eq 0 ]

# 7. a dash in source under apps/ or packages/ is skipped, so is a binary file;
# the same dash in a look-alike folder, a script or a doc is not
for src in apps/ios/App.swift packages/CoreKit/Sources/Keymap.swift; do
    new_repo
    put "$src" "let none = \"${EM}\" // and ${EN}"
    mkdir -p "$R/docs/images"
    printf 'PNG\000\001%s\000' "$EM" >"$R/docs/images/image.png"
    put_proof docs/verification/new.md
    finish
    run skip "feat(pad): show a dash for no value" ""
    expect "dash in $src and a binary file: exit 0" [ "$rc" -eq 0 ]
    expect "dash in $src: the check says so" has skip "ok    dashes: none in added lines"
done
for look in appsx/App.swift tools/packages/Keymap.swift; do
    new_repo
    put "$look" "let none = \"${EM}\""
    put_proof docs/verification/new.md
    finish
    run look "feat(pad): show a dash for no value" ""
    expect "dash in look-alike $look: exit 1" [ "$rc" -eq 1 ]
    expect "dash in look-alike $look: names the file" has look "$look"
done
new_repo
printf '#!/bin/bash\n# a %s dash\necho new\n' "$EM" >"$R/scripts/new.sh"
put_proof docs/verification/new.md
finish
run scrdash "$GOOD_TITLE" ""
expect "dash in a script: exit 1" [ "$rc" -eq 1 ]
expect "dash in a script: names the file" has scrdash "scripts/new.sh"

# 8. docs-only PR passes checks 2, 3 and 5
new_repo
put docs/new.md "plain doc"
finish
run docs "docs: add a doc" ""
expect "docs-only PR: exit 0" [ "$rc" -eq 0 ]
expect "docs-only PR: proof is not demanded" has docs "ok    proof: no behavior path changed"

# 9. .claude/settings.json and .github count as behavior paths
new_repo
put .claude/settings.json "{}"
finish
run settings "chore: change the hook" ""
expect ".claude/settings.json without proof: exit 1" [ "$rc" -eq 1 ]
new_repo
put .github/workflows/x.yml "name: x"
finish
run wf "ci: add a job" ""
expect ".github change without proof: exit 1" [ "$rc" -eq 1 ]

# 10. shellcheck at warning severity on changed scripts
if [ "$HAVE_SC" -eq 1 ]; then
    new_repo
    printf '#!/bin/bash\nunused_var=1\n' >"$R/scripts/warn.sh"
    put_proof docs/verification/new.md
    finish
    run scwarn "$GOOD_TITLE" ""
    expect "shell script with a warning: exit 1" [ "$rc" -eq 1 ]
    expect "shell script with a warning: names the check" has scwarn "FAIL  shellcheck"
    expect "shell script with a warning: names the file" has scwarn "scripts/warn.sh"

    new_repo
    printf '#!/bin/bash\nunused_var=1\n' >"$R/scripts/old.sh"
    finish
    run scold "chore: touch an old script" ""
    expect "changed old script with a warning: fails on proof or shellcheck" [ "$rc" -eq 1 ]
    expect "changed old script with a warning: shellcheck failure shown" has scold "FAIL  shellcheck"

    new_repo
    mkdir -p "$R/tools"
    printf '#!/bin/bash\nunused_var=1\n' >"$R/tools/helper"
    finish
    run scshebang "docs: pretend" ""
    expect "file with a bash shebang outside scripts/ is linted" has scshebang "FAIL  shellcheck"

    new_repo
    # shellcheck disable=SC2016
    printf '#!/bin/bash\necho "$1"\n' >"$R/scripts/clean.sh"
    put_proof docs/verification/new.md
    finish
    run scok "$GOOD_TITLE" ""
    expect "clean shell script: exit 0" [ "$rc" -eq 0 ]
    expect "clean shell script: counted" has scok "shellcheck: 1 shell script(s) clean"
else
    echo "skipped: shellcheck cases (shellcheck is not installed here)"
fi

# 11. no shellcheck on PATH: skipped locally, a failure with CI=true
mkbin() { # mkbin <dir> <tool>...
    local d="$1" t p
    shift
    mkdir -p "$d"
    for t in "$@"; do
        p="$(command -v "$t" 2>/dev/null || true)"
        case "$p" in /*) ln -sf "$p" "$d/$t" ;; esac
    done
}
mkbin "$T/bin-nosc" bash env git awk sed grep mktemp dirname mkdir cat printf tr head
new_repo
printf '#!/bin/bash\necho new\n' >"$R/scripts/new.sh"
put_proof docs/verification/new.md
finish
rc=0
(cd "$R" && CI="" PATH="$T/bin-nosc" PR_TITLE="$GOOD_TITLE" PR_BODY="" BASE_SHA="$BASE" HEAD_SHA="$HEAD_" bash "$SCRIPT") >"$T/out-nosc" 2>&1 || rc=$?
expect "no shellcheck, local: exit 0" [ "$rc" -eq 0 ]
expect "no shellcheck, local: says skipped" has nosc "skipped: shellcheck not installed"
rc=0
(cd "$R" && PATH="$T/bin-nosc" CI=true PR_TITLE="$GOOD_TITLE" PR_BODY="" BASE_SHA="$BASE" HEAD_SHA="$HEAD_" bash "$SCRIPT") >"$T/out-nosc-ci" 2>&1 || rc=$?
expect "no shellcheck, CI=true: exit 1" [ "$rc" -eq 1 ]
expect "no shellcheck, CI=true: names the cause" has nosc-ci "not installed on this runner"
new_repo
put docs/new.md "plain doc"
finish
rc=0
(cd "$R" && PATH="$T/bin-nosc" CI=true PR_TITLE="docs: add a doc" PR_BODY="" BASE_SHA="$BASE" HEAD_SHA="$HEAD_" bash "$SCRIPT") >"$T/out-nosc-docs" 2>&1 || rc=$?
expect "no shellcheck, CI=true, no shell script changed: exit 0" [ "$rc" -eq 0 ]

# 12. usage
rc=0
(cd "$R" && env -u BASE_SHA -u HEAD_SHA PR_TITLE="x" bash "$SCRIPT") >"$T/out-usage" 2>&1 || rc=$?
expect "missing SHAs: exit 2" [ "$rc" -eq 2 ]

# 13. the proof file is read, not only counted (check 2)
FULL_PROOF="# Verification: the thing

Command: bash scripts/test-thing.sh
Exit: 0
Output:
PASS  one
Verdict: PASS

## Negative control

Command: bash scripts/test-thing.sh
Exit: 1
Output:
FAIL  one
Verdict: RED, as expected"
NOEXIT_PROOF="${FULL_PROOF//Exit: /Code: }"
NOOUT_PROOF="${FULL_PROOF//Output:/Result:}"
NORED_PROOF="${FULL_PROOF//Verdict: RED, as expected/Verdict: PASS}"
NONC_PROOF="${FULL_PROOF//egative control/egative run}"
BLANKOUT_PROOF="Command: bash scripts/test-thing.sh
Exit: 0
Output:

PASS  one
Verdict: RED, as expected
A negative control ran."
ENDOUT_PROOF="Command: bash scripts/test-thing.sh
Exit: 0
Verdict: RED, as expected
A negative control ran.
Output:"
README_ADVICE="docs/verification/<slug>.md"
NEGCTL_ADVICE="scripts/negctl.sh"

# behav_files <proof content or ->: a script change, then the proof
behav_files() {
    local content="$1"
    new_repo
    printf '#!/bin/bash\necho new\n' >"$R/scripts/new.sh"
        if [ "$content" != "-" ]; then put docs/verification/new.md "$content"; fi
}
behav_repo() {
    behav_files "$1"
    finish
}

behav_repo "$FULL_PROOF"
run pfull "$GOOD_TITLE" ""
expect "full proof file: exit 0" [ "$rc" -eq 0 ]
expect "full proof file: names the file" has pfull "ok    proof: docs/verification/new.md has Exit, Output, a Verdict RED or FAIL and a negative control"

behav_repo "-"
run pnone "$GOOD_TITLE" ""
expect "no proof file: exit 1" [ "$rc" -eq 1 ]
expect "no proof file: one failure" has pnone "pr-shape: 1 failed"
expect "no proof file: names the check" has pnone "FAIL  proof: a behavior path changed and the PR adds or changes no proof file"
expect "no proof file: names the README" has pnone "$README_ADVICE"
expect "no proof file: names negctl" has pnone "$NEGCTL_ADVICE"
expect "no proof file: names the escape line" has pnone "no-proof: <reason"

behav_repo "$NOEXIT_PROOF"
run pnoexit "$GOOD_TITLE" ""
expect "proof without an Exit line: exit 1" [ "$rc" -eq 1 ]
expect "proof without an Exit line: says Exit is missing" has pnoexit '- an "Exit:" line'
expect "proof without an Exit line: Output is not blamed" lacks pnoexit '- an "Output:" line'
expect "proof without an Exit line: names the file" has pnoexit "docs/verification/new.md lacks:"
expect "proof without an Exit line: names the README" has pnoexit "$README_ADVICE"
expect "proof without an Exit line: names negctl" has pnoexit "$NEGCTL_ADVICE"

behav_repo "$NOOUT_PROOF"
run pnoout "$GOOD_TITLE" ""
expect "proof without an Output line: exit 1" [ "$rc" -eq 1 ]
expect "proof without an Output line: says Output is missing" has pnoout '- an "Output:" line followed by a non-empty line'
expect "proof without an Output line: Exit is not blamed" lacks pnoout '- an "Exit:" line'

behav_repo "$BLANKOUT_PROOF"
run pblank "$GOOD_TITLE" ""
expect "Output followed by a blank line: exit 1" [ "$rc" -eq 1 ]
expect "Output followed by a blank line: says Output is missing" has pblank '- an "Output:" line followed by a non-empty line'

behav_repo "$ENDOUT_PROOF"
run pend "$GOOD_TITLE" ""
expect "Output as the last line: exit 1" [ "$rc" -eq 1 ]

behav_repo "$NORED_PROOF"
run pnored "$GOOD_TITLE" ""
expect "proof without Verdict: RED: exit 1" [ "$rc" -eq 1 ]
expect "proof without Verdict: RED: says so" has pnored '- a line that starts "Verdict: RED" or "Verdict: FAIL"'
expect "proof without Verdict: RED: the words are not blamed" lacks pnored '- the words "negative control"'

behav_repo "$NONC_PROOF"
run pnonc "$GOOD_TITLE" ""
expect "proof without the words negative control: exit 1" [ "$rc" -eq 1 ]
expect "proof without the words negative control: says so" has pnonc '- the words "negative control"'
expect "proof without the words negative control: Verdict is not blamed" lacks pnonc '- a line that starts "Verdict: RED" or "Verdict: FAIL"'

behav_repo "Command: x
Exit: 0
Output:
  indented output
  Verdict: RED, as expected
A NEGATIVE CONTROL ran above."
run pcase "$GOOD_TITLE" ""
expect "indented Verdict and any-case words: exit 0" [ "$rc" -eq 0 ]

behav_repo "Command: x
Exit: 0
Output:
text
the Verdict: RED came later
negative control"
run pmid "$GOOD_TITLE" ""
expect "Verdict: RED in the middle of a line: exit 1" [ "$rc" -eq 1 ]

behav_repo "$(printf '%s\n' "$FULL_PROOF" | awk '{ printf "%s\r\n", $0 }')"
run pcrlf "$GOOD_TITLE" ""
expect "proof with CRLF line ends: exit 0" [ "$rc" -eq 0 ]

# only a proof file counts: not the README, not an image, not a deleted file
behav_files "-"
put docs/verification/README.md "$FULL_PROOF"
finish
run pread "$GOOD_TITLE" ""
expect "a full README as the only proof: exit 1" [ "$rc" -eq 1 ]
expect "a full README as the only proof: no proof file" has pread "adds or changes no proof file"

behav_files "-"
put docs/verification/new/README.md "$FULL_PROOF"
mkdir -p "$R/docs/verification/new"
printf 'PNG\n' >"$R/docs/verification/new/shot.png"
finish
run pimg "$GOOD_TITLE" ""
expect "a nested README and an image only: exit 1" [ "$rc" -eq 1 ]

behav_files "-"
g rm -q docs/verification/old.md
finish
run pdel "$GOOD_TITLE" ""
expect "a deleted proof file only: exit 1" [ "$rc" -eq 1 ]

behav_files "-"
put docs/verification/old.md "$FULL_PROOF"
finish
run pedit "$GOOD_TITLE" ""
expect "an old proof file changed to a full one: exit 0" [ "$rc" -eq 0 ]

behav_files "-"
put docs/verification/old.md "$NOEXIT_PROOF"
put docs/verification/new.md "$NORED_PROOF"
finish
run ptwo "$GOOD_TITLE" ""
expect "two incomplete proof files: exit 1" [ "$rc" -eq 1 ]
expect "two incomplete proof files: both are listed" has ptwo "docs/verification/old.md lacks:"
expect "two incomplete proof files: second is listed" has ptwo "docs/verification/new.md lacks:"

behav_files "-"
put docs/verification/old.md "$NOEXIT_PROOF"
put docs/verification/new.md "$FULL_PROOF"
finish
run pone "$GOOD_TITLE" ""
expect "one complete proof file among two: exit 0" [ "$rc" -eq 0 ]

# the no-proof escape line
behav_repo "-"
run npok "$GOOD_TITLE" "Summary
no-proof: comment rewording, no behavior effect"
expect "no-proof line with a reason: exit 0" [ "$rc" -eq 0 ]
expect "no-proof line: prints the reason" has npok "ok    proof: skipped by the body line no-proof: comment rewording, no behavior effect"
run npshort "$GOOD_TITLE" "no-proof: n/a"
expect "no-proof with a short reason: exit 1" [ "$rc" -eq 1 ]
run npmid "$GOOD_TITLE" "see no-proof: a reason that is long enough"
expect "no-proof not at the line start: exit 1" [ "$rc" -eq 1 ]
run npcrlf "$GOOD_TITLE" "$(printf 'Summary\r\nno-proof: comment rewording, no behavior effect\r\n')"
expect "no-proof line with CRLF line ends: exit 0" [ "$rc" -eq 0 ]
behav_repo "$NOEXIT_PROOF"
run npover "$GOOD_TITLE" "no-proof: comment rewording, no behavior effect"
expect "no-proof skips the content check too: exit 0" [ "$rc" -eq 0 ]
new_repo
printf '#!/bin/bash\necho new\n' >"$R/scripts/new.sh"
finish

# what counts as a behavior path follows the kit: any file that is not documentation
for bp in apps/ios/App.swift project.yml apps/mac/Info.plist packages/CoreKit/Package.swift scripts/test.sh .github/workflows/ci.yml fixtures/a.json web/index.html docs/secrets/notes.md docs/archive.zip; do
    new_repo
    mkdir -p "$R/$(dirname "$bp")"
    printf 'changed\n' >"$R/$bp"
    finish
    run bp "chore: touch $bp" ""
    expect "behavior path $bp without proof: exit 1" [ "$rc" -eq 1 ]
    expect "behavior path $bp without proof: proof fails" has bp "FAIL  proof"
done
for dp in README.md docs/STATES.md docs/note.txt docs/images/shot.png docs/design/a.html docs/images/a.svg docs/data.csv .github/pull_request_template.md .claude/skills/x/SKILL.md .claude/memory/a.md apps/README.md docs/verification/x/shot.png .kit.toml CHANGELOG.md; do
    new_repo
    mkdir -p "$R/$(dirname "$dp")"
    printf 'changed\n' >"$R/$dp"
    finish
    run dp "docs: touch $dp" ""
    expect "documentation path $dp: no proof demanded" has dp "ok    proof: no behavior path changed"
done

# 14. evidence stays in the PR (check 5)
doc_repo() {
    new_repo
    put docs/new.md "plain doc"
    finish
}
EV_FIX="docs/verification/<slug>/<file>.png?raw=true"
doc_repo
EV_SHA="1111111111111111111111111111111111111111"
for ev in \
    "https://github.com/o/r/blob/pr-evidence/pr-84/a-before.png?raw=true" \
    "https://github.com/o/r/blob/${EV_SHA}/pr-84/a-after.png?raw=true" \
    "https://github.com/o/r/tree/evidence/pr-90" \
    "https://github.com/o/r/blob/evidence/pr-90/pr-90/b.png" \
    "https://github.com/o/r/raw/${EV_SHA}/pr-12/c.png" \
    "https://raw.githubusercontent.com/o/r/${EV_SHA}/pr-12/c.png" \
    "https://github.com/o/r/tree/pr-evidence"; do
    run ev "docs: add a doc" "Screens
![x]($ev)
done"
    expect "evidence link $ev: exit 1" [ "$rc" -eq 1 ]
    expect "evidence link $ev: names the check" has ev "FAIL  evidence"
    expect "evidence link $ev: prints the link" has ev "$ev"
    expect "evidence link $ev: names the fix" has ev "$EV_FIX"
done
run evhead "docs: add a doc" "![x](https://github.com/o/r/blob/pr-evidence/pr-84/a.png)"
expect "evidence fix names the head sha" has evhead "blob/$HEAD_/docs/verification/"
expect "evidence fix: one failure" has evhead "pr-shape: 1 failed"
run evtwo "docs: add a doc" "![x](https://github.com/o/r/blob/pr-evidence/pr-84/a.png) and <img src=\"https://github.com/o/r/blob/${EV_SHA}/pr-85/b.png?raw=true\">"
expect "two evidence links: both are printed" has evtwo "pr-85/b.png"
expect "two evidence links: first is printed" has evtwo "pr-84/a.png"
run evcrlf "docs: add a doc" "$(printf 'x\r\n![x](https://github.com/o/r/blob/pr-evidence/pr-84/a.png)\r\n')"
expect "evidence link with CRLF line ends: exit 1" [ "$rc" -eq 1 ]

for okbody in \
    "![x](https://github.com/o/r/blob/${EV_SHA}/docs/verification/slug/a.png?raw=true)" \
    "see https://github.com/o/r/pull/5 and https://github.com/o/r/blob/main/docs/STATES.md" \
    "We no longer use pr-evidence or evidence/pr-12 branches." \
    "https://github.com/o/r/blob/chore/pr-52-shots/fb18-1-stories.png?raw=true" \
    "https://github.com/o/r/blob/${EV_SHA}/docs/verification/slug/a.png" \
    ""; do
    run evok "docs: add a doc" "$okbody"
    expect "no evidence link in [$okbody]: exit 0" [ "$rc" -eq 0 ]
    expect "no evidence link: says so" has evok "ok    evidence: the body links no evidence branch"
done

# 15. the verdict word: RED or FAIL in any case, the style of this repo's proofs
FAIL_PROOF="${FULL_PROOF//Verdict: RED, as expected/Verdict: FAIL as expected; the change was reverted}"
LOWER_PROOF="${FULL_PROOF//Verdict: RED, as expected/Verdict: red as expected}"
behav_repo "$FAIL_PROOF"
run vfail "$GOOD_TITLE" ""
expect "Verdict: FAIL as expected: exit 0" [ "$rc" -eq 0 ]
behav_repo "$LOWER_PROOF"
run vlower "$GOOD_TITLE" ""
expect "Verdict: red as expected: exit 0" [ "$rc" -eq 0 ]

# 16. a PR shaped like the open feature PR: Swift source with dash glyphs in
# string literals, several SPEC-named proofs with FAIL verdicts, a body that links
# images on a feature-named shots branch, a changed shell script and docs. It must pass.
new_repo
put apps/mac/Menu/StatusPanel.swift "KeyValues(rows: [(\"points\", \"${EM}\"), (\"by\", \"${EN}\")])"
put packages/CoreKit/Tests/StashTests.swift "func testStash() {}"
printf '#!/bin/bash\necho ui\n' >"$R/scripts/old.sh"
put docs/specs/SPEC-012-stash.md "# SPEC-012"
put docs/design/reader-themes-stash.md "design"
put README.md "readme changed"
put docs/verification/SPEC-012-stash.md "# Verification: SPEC-012 Stash

## Green run

Command: scripts/test.sh test
Exit: 0
Output:
  ** TEST SUCCEEDED **
Verdict: PASS

## Negative control

Command: scripts/test.sh test
Exit: 65
Output:
  error: StashTests failed
Verdict: FAIL as expected; the change was reverted and the green run above was taken after it."
put docs/verification/SPEC-013-replies.md "# Verification: SPEC-013 Replies

Command: scripts/test.sh test
Exit: 0
Output:
  ** TEST SUCCEEDED **
Verdict: PASS"
finish
run shaped "feat: Stash, Replies, Glance reader and themes" "Four features.

![a](https://github.com/your-login/your-repo/blob/chore/pr-52-shots/fb18-1-stories-cmd-held.png?raw=true)
<img src=\"https://github.com/your-login/your-repo/blob/chore/pr-52-shots/fb18-9-reader-window.png?raw=true\" width=\"800\">"
expect "a PR shaped like the feature PR: exit 0" [ "$rc" -eq 0 ]
expect "feature PR shape: proof passes on the FAIL verdict" has shaped "ok    proof: docs/verification/SPEC-012-stash.md"
expect "feature PR shape: dashes in app source pass" has shaped "ok    dashes"
expect "feature PR shape: the shots branch passes" has shaped "ok    evidence"

echo "failures: $fails"
[ "$fails" -eq 0 ]

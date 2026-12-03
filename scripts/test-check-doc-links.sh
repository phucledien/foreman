#!/bin/bash
# test-check-doc-links.sh - run check-doc-links.sh against a temp git repo built
# per case. No network. Leaves its temp dir behind (the repo never deletes); the
# path is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
SCRIPT="$PWD/scripts/check-doc-links.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/doc-links-test.XXXXXX")"
echo "test dir: $T"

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
put() { # put <path> <content>
    mkdir -p "$R/$(dirname "$1")"
    printf '%s\n' "$2" >"$R/$1"
}
# new_repo: a repo with a few tracked targets
new_repo() {
    n=$((n + 1))
    R="$T/repo$n"
    mkdir -p "$R"
    git -C "$R" init -q --template=
    put README.md "# Title"
    put docs/team/guide.md "# Guide

## Setup steps

## Setup steps

## Run \`it\` now"
    put docs/assets/pic.png "png"
}
# run <name>: output in $T/out-<name>, exit code in $rc. Tracks every file first.
run() {
    git -C "$R" add -A
    rc=0
    (cd "$R" && bash "$SCRIPT") >"$T/out-$1" 2>&1 || rc=$?
}
has() { grep -Fq -- "$2" "$T/out-$1"; }
lacks() { ! grep -Fq -- "$2" "$T/out-$1"; }

# 1. every kind of good link
new_repo
put docs/README.md "[guide](team/guide.md) and ![pic](assets/pic.png) and [folder](team/) and [up](../README.md)
[anchor](team/guide.md#setup-steps) [second](team/guide.md#setup-steps-1) [code](team/guide.md#run-it-now)
[self](#top-part) [web](https://example.com/x) [mail](mailto:a@b.c) [titled](team/guide.md \"a title\")
[ref]: team/guide.md

## Top part"
run good
expect "good links: exit 0" [ "$rc" -eq 0 ]
expect "good links: count line" has good "10 links checked, 0 broken"

# 2. a broken file link names file:line: target
new_repo
put docs/README.md "line one
[gone](team/missing.md)"
run b1
expect "missing file: exit 1" [ "$rc" -eq 1 ]
expect "missing file: file:line: target" has b1 "docs/README.md:2: team/missing.md"
expect "missing file: count" has b1 "1 broken"

# 3. a broken image, a broken reference definition, a link to an untracked file
new_repo
put docs/README.md "![pic](assets/gone.png)
[ref]: team/gone.md
[loose](team/loose.md)"
git -C "$R" add -A
put docs/team/loose.md "created after the add, so untracked"
rc=0
(cd "$R" && bash "$SCRIPT") >"$T/out-b2" 2>&1 || rc=$?
expect "broken image, ref and untracked target: exit 1" [ "$rc" -eq 1 ]
expect "broken image is named" has b2 "docs/README.md:1: assets/gone.png"
expect "broken reference is named" has b2 "docs/README.md:2: team/gone.md"
expect "untracked target is named" has b2 "docs/README.md:3: team/loose.md"

# 4. a bad anchor fails; a good duplicate-heading anchor passes
new_repo
put docs/README.md "[bad](team/guide.md#no-such-heading)
[bad self](#nothing-here)
[good](team/guide.md#setup-steps-1)"
run b3
expect "bad anchors: exit 1" [ "$rc" -eq 1 ]
expect "bad anchor in another file is named" has b3 "docs/README.md:1: team/guide.md#no-such-heading"
expect "bad anchor in the same file is named" has b3 "docs/README.md:2: #nothing-here"
expect "good duplicate-heading anchor is not named" lacks b3 "setup-steps-1"

# 5. links in code fences and code spans are examples
new_repo
put docs/README.md "\`[x](nowhere.md)\`

\`\`\`
[y](nowhere.md)
\`\`\`

~~~md
[z](nowhere.md)
~~~"
run code
expect "code fence and span are skipped: exit 0" [ "$rc" -eq 0 ]
expect "code fence and span are skipped: 0 checked" has code "0 links checked"

# 6. html under docs/ is checked for href and src; html elsewhere is not
new_repo
put docs/product/page.html "<a href=\"../team/guide.md\">ok</a> <img src='../assets/pic.png'>
<a href=\"gone.html\">bad</a> <script src=\"https://cdn.example.com/x.js\"></script>
<a href=\"#top\">top</a> <a href=\"/abs\">abs</a> <a href=\"\${x}\">tpl</a>"
put web/page.html "<a href=\"gone.html\">not under docs</a>"
run h1
expect "html: exit 1" [ "$rc" -eq 1 ]
expect "html: broken href is named" has h1 "docs/product/page.html:2: gone.html"
expect "html: good links and web links pass" lacks h1 "pic.png"
expect "html outside docs/ is not read" lacks h1 "web/page.html"
expect "html: 4 links checked" has h1 "4 links checked, 1 broken"

# 7. dated evidence, the changelog and build output are skipped
new_repo
for sp in docs/verification/p.md docs/specs/SPEC-1.md docs/implementation-notes/n.md CHANGELOG.md build/x.md node_modules/p/README.md apps/ios/build/y.md; do
    put "$sp" "[old](nowhere.md)"
done
put docs/design/canvas/Main.dc.html '<script src="./support.js"></script>'
run skip
expect "skipped paths: exit 0" [ "$rc" -eq 0 ]
expect "skipped paths: 0 checked" has skip "0 links checked"

# 8. other docs and other folders are checked
new_repo
put docs/design/note.md "[gone](../team/gone.md)"
put docs/retro/r.md "[gone](nowhere.md)"
put apps/ios/README.md "[gone](nowhere.md)"
run chk
expect "other docs and other folders: exit 1" [ "$rc" -eq 1 ]
expect "design link is named" has chk "docs/design/note.md:1: ../team/gone.md"
expect "retro link is named" has chk "docs/retro/r.md:1: nowhere.md"
expect "app readme is named" has chk "apps/ios/README.md:1: nowhere.md"

# 9. a root-relative link in markdown and a query string
new_repo
put docs/README.md "[root](/README.md) [query](team/guide.md?plain=1) [badroot](/nowhere.md)"
run root
expect "root-relative: exit 1" [ "$rc" -eq 1 ]
expect "root-relative: only the bad one is named" has root "docs/README.md:1: /nowhere.md"
expect "root-relative: 3 links checked, 1 broken" has root "3 links checked, 1 broken"

# 10. outside a git repo
rc=0
(cd "$T" && GIT_CEILING_DIRECTORIES="$T" bash "$SCRIPT") >"$T/out-nogit" 2>&1 || rc=$?
expect "outside a git repo: exit 2" [ "$rc" -eq 2 ]

echo "failures: $fails"
[ "$fails" -eq 0 ]

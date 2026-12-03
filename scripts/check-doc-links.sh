#!/bin/bash
# check-doc-links.sh - fail when a relative link in a tracked doc points at nothing.
#
#   bash scripts/check-doc-links.sh
#
# Checked: every relative link and image in a tracked .md file, and every
# relative href or src in a tracked .html file under docs/. The target must be
# a tracked file, or a folder that holds tracked files. A #anchor into a
# markdown file must match one of its headings. Links in code fences and code
# spans are examples and are skipped, as are web and mail links.
# Skipped paths (dated records and build output): docs/verification/,
# docs/specs/, docs/implementation-notes/, docs/design/canvas/ (canvas exports
# that link the canvas runtime), CHANGELOG.md, and any path under
# build/ or node_modules/.
# Prints each broken link as file:line: target, then a count line. Exit 0 all
# links resolve, 1 a link is broken, 2 not run inside a git repo.
# Runs in the current git repo, from its top folder. Needs git and python3.
set -euo pipefail
if ! root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
    echo "check-doc-links: not inside a git repo" >&2
    exit 2
fi
cd "$root"

git ls-files -z | python3 -I -c '
import os, re, sys, urllib.parse

files = [f for f in sys.stdin.buffer.read().decode("utf-8", "surrogateescape").split("\0") if f]
tracked = set(files)
folders = set()
for f in files:
    d = os.path.dirname(f)
    while d:
        folders.add(d)
        d = os.path.dirname(d)

SKIP_PREFIX = ("docs/verification/", "docs/specs/", "docs/implementation-notes/", "docs/design/canvas/")
SKIP_FILES = {"CHANGELOG.md"}
SKIP_PARTS = {"build", "node_modules"}


def skipped(path):
    if path in SKIP_FILES or path.startswith(SKIP_PREFIX):
        return True
    return any(part in SKIP_PARTS for part in path.split("/"))


def wanted(path):
    if skipped(path):
        return False
    if path.endswith(".md"):
        return True
    return path.startswith("docs/") and path.endswith((".html", ".htm"))


FENCE = re.compile(r"^\s{0,3}(```+|~~~+)")
CODE_SPAN = re.compile(r"(`+)(?:(?!\1).)+?\1")
MD_LINK = re.compile(r"!?\[(?:[^\]\\]|\\.)*\]\(\s*(<[^>]*>|[^)\s]*)")
MD_REF = re.compile(r"^\s{0,3}\[[^\]]+\]:\s*(<[^>]*>|\S+)")
HTML_ATTR = re.compile(r"""\b(?:href|src)\s*=\s*(?:"([^"]*)"|\x27([^\x27]*)\x27)""", re.I)
HEADING = re.compile(r"^ {0,3}(#{1,6})[ \t]+(.*?)[ \t]*#*[ \t]*$")
HTML_ANCHOR = re.compile(r"""<a\s[^>]*\b(?:name|id)\s*=\s*["\x27]([^"\x27]+)["\x27]""", re.I)

anchor_cache = {}


def slug(text):
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = text.replace("`", "")
    text = re.sub(r"<[^>]+>", "", text).strip().lower()
    out = []
    for ch in text:
        if ch.isalnum() or ch in "-_":
            out.append(ch)
        elif ch == " ":
            out.append("-")
    return "".join(out)


def anchors(path):
    if path in anchor_cache:
        return anchor_cache[path]
    seen, found = {}, set()
    in_fence = False
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    except OSError:
        lines = []
    for line in lines:
        if FENCE.match(line):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        m = HEADING.match(line)
        if m:
            base = slug(m.group(2))
            n = seen.get(base, 0)
            seen[base] = n + 1
            found.add(base if n == 0 else "%s-%d" % (base, n))
        for a in HTML_ANCHOR.findall(line):
            found.add(a)
    anchor_cache[path] = found
    return found


def targets_in(path, text):
    """yield (line number, raw target) for each link candidate in the file"""
    if path.endswith(".md"):
        in_fence = False
        for no, line in enumerate(text.splitlines(), 1):
            if FENCE.match(line):
                in_fence = not in_fence
                continue
            if in_fence:
                continue
            bare = CODE_SPAN.sub("", line)
            for m in MD_LINK.finditer(bare):
                yield no, m.group(1)
            m = MD_REF.match(bare)
            if m:
                yield no, m.group(1)
            for m in HTML_ATTR.finditer(bare):
                yield no, m.group(1) if m.group(1) is not None else m.group(2)
    else:
        for no, line in enumerate(text.splitlines(), 1):
            for m in HTML_ATTR.finditer(line):
                yield no, m.group(1) if m.group(1) is not None else m.group(2)


EXTERNAL = re.compile(r"^([a-zA-Z][a-zA-Z0-9+.-]*:|//)")
checked = 0
broken = []
for path in sorted(files):
    if not wanted(path):
        continue
    is_html = path.endswith((".html", ".htm"))
    try:
        text = open(path, encoding="utf-8", errors="replace").read()
    except OSError:
        continue
    for no, raw in targets_in(path, text):
        tgt = raw.strip()
        if tgt.startswith("<") and tgt.endswith(">"):
            tgt = tgt[1:-1]
        if not tgt or EXTERNAL.match(tgt):
            continue
        if re.search(r"[\s\x27\"`{}$+<>\\|]", tgt):
            continue
        if is_html and tgt.startswith("/"):
            continue
        m = re.match(r"^([^#?]*)(\?[^#]*)?(?:#(.*))?$", tgt)
        rel, frag = urllib.parse.unquote(m.group(1)), m.group(3)
        checked += 1
        if rel == "":
            dest = path
        elif rel.startswith("/"):
            dest = os.path.normpath(rel.lstrip("/"))
        else:
            dest = os.path.normpath(os.path.join(os.path.dirname(path), rel))
        if dest.startswith("..") or not (dest in tracked or dest in folders or dest == "."):
            broken.append("%s:%d: %s" % (path, no, raw))
            continue
        if frag and not is_html and dest in tracked and dest.endswith(".md"):
            if urllib.parse.unquote(frag).lower() not in {a.lower() for a in anchors(dest)}:
                broken.append("%s:%d: %s" % (path, no, raw))

for b in broken:
    print(b)
print("check-doc-links: %d links checked, %d broken" % (checked, len(broken)))
sys.exit(1 if broken else 0)
'

#!/bin/bash
# test-agent.sh - agent.sh with a fake claude: tool detection, the plain (headless)
# tool, the rex tool against a fake rex that keeps its blocks in files and, when tmux is
# installed, the tmux tool on a private tmux server. No network, no real agent, no real
# Rex pane.
#
#   bash .claude/skills/run-tickets/test-agent.sh
#
# Exit 0 when every case passes.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/run-tickets-agent.XXXXXX")"
echo "test dir: $T"
fails=0
expect() {
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then echo "PASS  $label"; else echo "FAIL  $label"; fails=$((fails + 1)); fi
}

mkdir -p "$T/repo/.claude/skills" "$T/repo/.claude/worktrees/x" "$T/bin" "$T/tmp"
cp -R "$src" "$T/repo/.claude/skills/run-tickets"
git -c init.templateDir= init -q -b main "$T/repo"
A="$T/repo/.claude/skills/run-tickets/agent.sh"

cat > "$T/bin/claude" <<FAKE
#!/bin/bash
printf 'ARGS' >> "$T/claude.log"
for a in "\$@"; do printf ' [%s]' "\$(printf '%s' "\$a" | head -1)" >> "$T/claude.log"; done
echo >> "$T/claude.log"
if [ "\$1" = "-p" ]; then
    sleep 2
    exit 0
fi
echo "working (esc to interrupt)"
sleep 2
clear
if [ -f "$T/dialog" ]; then
    printf 'Do you want to proceed?\n❯ 1. Yes\n  2. No\n'
else
    printf '❯ \n'
fi
while IFS= read -r line; do echo "GOT \$line" >> "$T/claude.log"; done
FAKE
chmod +x "$T/bin/claude"
mkdir -p "$T/rex/blocks" "$T/rex/windows"
cat > "$T/bin/rex" <<'FAKE'
#!/bin/bash
d="$FAKE_REX"
echo "$*" >> "$d/calls"
obj=""
case "$1" in block | window) obj=$1; shift ;; esac
verb=$1
shift
blk="" win="" pos=""
while [ $# -gt 0 ]; do
    case "$1" in
    --) break ;;
    -b) blk=$2; shift ;;
    -w) win=$2; shift ;;
    -s | -c | --label | --split) shift ;;
    -*) ;;
    *) [ -n "$pos" ] || pos=$1 ;;
    esac
    shift
done
new_block() {
    local n
    n=$(( $(cat "$d/next" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$d/next"
    echo "$1" > "$d/blocks/block:$n"
    printf '{"block_ids":["block:%s"]}\n' "$n"
}
case "$obj $verb" in
" window"|"window new")
    n=$(( $(cat "$d/next" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$d/next"
    touch "$d/windows/window:$n"
    new_block "window:$n" ;;
" split") [ -f "$d/blocks/$blk" ] || exit 1; new_block "$(cat "$d/blocks/$blk")" ;;
" capture") [ -f "$d/blocks/$blk" ] || exit 1; printf '❯ \n' ;;
"block inspect") [ -f "$d/blocks/$pos" ] || exit 1; printf '{"block":{"block_id":"%s","window_id":"%s"}}\n' "$pos" "$(cat "$d/blocks/$pos")" ;;
"block close") [ -f "$d/blocks/$pos" ] || exit 1; rm "$d/blocks/$pos" ;;
"block ls") [ -f "$d/windows/$win" ] || exit 1; grep -lx "$win" "$d"/blocks/* 2>/dev/null | xargs -n1 basename 2>/dev/null; true ;;
"window close") [ -f "$d/windows/$pos" ] || exit 1; rm "$d/windows/$pos" ;;
*) exit 0 ;;
esac
FAKE
chmod +x "$T/bin/rex"
export PATH="$T/bin:$PATH" TMPDIR="$T/tmp" RUN_TICKETS_CLAUDE="$T/bin/claude" FAKE_REX="$T/rex"
unset REX_SESSION TMUX RUN_TICKETS_TOOL RUN_TICKETS_FLAGS RUN_TICKETS_MODEL

expect "no multiplexer in the environment: plain" [ "$(bash "$A" tool)" = plain ]
expect "REX_SESSION set: rex" [ "$(REX_SESSION=s bash "$A" tool)" = rex ]
expect "RUN_TICKETS_TOOL wins over the environment" [ "$(REX_SESSION=s RUN_TICKETS_TOOL=plain bash "$A" tool)" = plain ]
rc=0
RUN_TICKETS_TOOL=screen bash "$A" tool >/dev/null 2>&1 || rc=$?
expect "an unknown tool: exit 2" [ "$rc" -eq 2 ]
rc=0
bash "$A" start impl TK-1 1 docs/missing implementer >/dev/null 2>&1 || rc=$?
expect "no worktree for the branch: exit 2" [ "$rc" -eq 2 ]

h="$(RUN_TICKETS_SIM="iPhone 17" RUN_TICKETS_FLAGS="--flag-a" bash "$A" start impl TK-1 41 docs/x implementer 2>/dev/null)"
expect "plain start: a plain handle" bash -c "case '$h' in plain:*-*) ;; *) exit 1 ;; esac"
sleep 1
expect "plain start: headless, with the model, the flags and a session id" grep -q "^ARGS \[-p\] \[--model\] \[claude-opus-5-5\] \[--flag-a\] \[--session-id\] \[${h#plain:}\] \[-n\] \[TK-1 impl\]" "$T/claude.log"
expect "plain start: the prompt names the ticket" grep -q "implementer for TK-1 (GitHub issue #41)" "$T/tmp/run-tickets/TK-1-impl.md"
expect "plain start: the simulator is filled in, an unset placeholder reads none" bash -c "grep -q 'TK_SIM=\"iPhone 17\"' '$T/tmp/run-tickets/TK-1-impl.md' && grep -q '^- none$' '$T/tmp/run-tickets/TK-1-impl.md' && ! grep -q '{{' '$T/tmp/run-tickets/TK-1-impl.md'"
expect "plain: busy while the agent runs" bash "$A" busy "$h"
rc=0
bash "$A" tell "$h" "too early" >/dev/null 2>&1 || rc=$?
expect "plain: tell while busy is refused" bash -c "[ $rc -eq 1 ] && ! grep -q 'too early' '$T/claude.log'"
sleep 2
rc=0
bash "$A" busy "$h" || rc=$?
expect "plain: not busy once the agent stops" [ "$rc" -eq 1 ]
rc=0
bash "$A" busy plain:00000000-0000-0000-0000-000000000000 || rc=$?
expect "plain: an unknown session is gone, exit 3" [ "$rc" -eq 3 ]
rc=0
bash "$A" start review TK-1 41 docs/x reviewer --beside >/dev/null 2>&1 || rc=$?
expect "--beside with no handle: exit 2" [ "$rc" -eq 2 ]
RUN_TICKETS_NOTE="The PR is #9 and round 1 is answered." bash "$A" start review TK-1 41 docs/x reviewer >/dev/null 2>&1
expect "RUN_TICKETS_NOTE ends the prompt of an agent that takes over" bash -c "tail -1 '$T/tmp/run-tickets/TK-1-review.md' | grep -q '^You are taking over from an agent that is gone. The PR is #9 and round 1 is answered.$'"
bash "$A" tell "$h" "round 1 was posted"
sleep 0.3
expect "plain: tell resumes the same session with the message" grep -q "\[--resume\] \[${h#plain:}\] \[round 1 was posted\]" "$T/claude.log"

expect "--help lists close" bash -c "bash '$A' --help | grep -q 'agent.sh close <handle>'"
rc=0
bash "$A" close >/dev/null 2>&1 || rc=$?
expect "close with no handle: exit 2" [ "$rc" -eq 2 ]
hp="$(bash "$A" start impl TK-5 45 docs/x implementer 2>/dev/null)"
read -r hp_pid _ < "$T/tmp/run-tickets/${hp#plain:}.pid"
expect "plain close: the session runs before the close" kill -0 "$hp_pid"
expect "plain close: exit 0" bash "$A" close "$hp"
expect "plain close: the background session has ended" bash -c "! kill -0 $hp_pid"
rc=0
bash "$A" busy "$hp" || rc=$?
expect "plain close: busy reads not running" [ "$rc" -ne 0 ]
expect "plain close: closing it again, already gone: exit 0" bash "$A" close "$hp"
sleep 30 &
stray=$!
stray_sid=11111111-1111-1111-1111-111111111111
printf '%s %s\n' "$stray" "$(ps -o lstart= -p "$stray" | sed 's/^ *//; s/ *$//')" > "$T/tmp/run-tickets/$stray_sid.pid"
rc=0
bash "$A" close "plain:$stray_sid" >/dev/null 2>&1 || rc=$?
expect "plain close: a session agent.sh did not start: exit 1" [ "$rc" -eq 1 ]
expect "plain close: that session is left running" kill -0 "$stray"
kill "$stray" 2>/dev/null || true
wait "$stray" 2>/dev/null || true
expect "plain close: a handle agent.sh did not start that is gone already: exit 0" bash "$A" close plain:22222222-2222-2222-2222-222222222222

r1="$(REX_SESSION=s RUN_TICKETS_TOOL=rex bash "$A" start impl TK-4 44 docs/x implementer)"
r2="$(REX_SESSION=s RUN_TICKETS_TOOL=rex bash "$A" start review TK-4 44 docs/x reviewer --beside "$r1")"
expect "rex start: block handles, the reviewer split beside in one tab" bash -c "[ '$r1' = rex:block:2 ] && [ '$r2' = rex:block:3 ] && [ \"\$(cat '$T/rex/blocks/block:3')\" = window:1 ]"
expect "rex close: exit 0" env REX_SESSION=s bash "$A" close "$r1"
expect "rex close: the pane is closed" bash -c "[ ! -f '$T/rex/blocks/block:2' ] && grep -qx 'block close -s s block:2' '$T/rex/calls'"
expect "rex close: the tab stays while another pane is in it" bash -c "[ -f '$T/rex/windows/window:1' ] && ! grep -q '^window close' '$T/rex/calls'"
expect "rex close: the last pane: exit 0" env REX_SESSION=s bash "$A" close "$r2"
expect "rex close: the last pane closes its tab" bash -c "[ ! -f '$T/rex/blocks/block:3' ] && [ ! -f '$T/rex/windows/window:1' ]"
expect "rex close: closing it again, already gone: exit 0" env REX_SESSION=s bash "$A" close "$r2"
echo window:1 > "$T/rex/blocks/block:99"
touch "$T/rex/windows/window:1"
rc=0
REX_SESSION=s bash "$A" close rex:block:99 >/dev/null 2>&1 || rc=$?
expect "rex close: a pane agent.sh did not start: exit 1" [ "$rc" -eq 1 ]
expect "rex close: a handle agent.sh did not start that is gone already: exit 0" env REX_SESSION=s bash "$A" close rex:block:77
expect "rex close: that pane and its tab are left open" bash -c "[ -f '$T/rex/blocks/block:99' ] && [ -f '$T/rex/windows/window:1' ] && ! grep -q 'close -s s block:99' '$T/rex/calls'"

if command -v tmux >/dev/null 2>&1; then
    real_tmux="$(command -v tmux)"
    printf '#!/bin/bash\nexec "%s" -L "tk-test-%s" -f /dev/null "$@"\n' "$real_tmux" "$$" > "$T/bin/tmux"
    chmod +x "$T/bin/tmux"
    tmux new-session -d -s t -x 200 -y 50
    : > "$T/claude.log"
    export RUN_TICKETS_TOOL=tmux
    h="$(bash "$A" start impl TK-2 42 docs/x implementer)"
    expect "tmux start: a tmux pane handle" bash -c "case '$h' in tmux:%*) ;; *) exit 1 ;; esac"
    sleep 0.7
    expect "tmux start: interactive, named, with the prompt" grep -q "^ARGS \[--model\] \[claude-opus-5-5\] \[-n\] \[TK-2 impl\] \[You are the implementer for TK-2" "$T/claude.log"
    expect "tmux: a window named for the agent" bash -c "tmux list-windows -F '#{window_name}' | grep -qx 'TK-2 impl'"
    expect "tmux: busy while the agent works" bash "$A" busy "$h"
    rc=0
    bash "$A" tell "$h" "too early" >/dev/null 2>&1 || rc=$?
    expect "tmux: tell while busy is refused" [ "$rc" -eq 1 ]
    sleep 2.5
    bash "$A" tell "$h" "round 1 was posted"
    sleep 0.5
    expect "tmux: tell types the message and Return into the pane" grep -qx "GOT round 1 was posted" "$T/claude.log"
    expect "tmux: nothing from the refused tell arrived" bash -c "! grep -q 'too early' '$T/claude.log'"
    h2="$(bash "$A" start review TK-2 42 docs/x reviewer --beside "$h")"
    sleep 0.5
    expect "tmux --beside: a second pane in the same window" bash -c "[ \"\$(tmux list-panes -t '${h#tmux:}' -F '#{pane_id}' | wc -l | tr -d ' ')\" = 2 ] && [ '$h2' != '$h' ]"
    touch "$T/dialog"
    h3="$(bash "$A" start impl TK-3 43 docs/x implementer)"
    sleep 3
    rc=0
    bash "$A" tell "$h3" "not into a dialog" >/dev/null 2>&1 || rc=$?
    expect "tmux: an agent showing a dialog is never typed into" bash -c "[ $rc -eq 1 ] && ! grep -q 'not into a dialog' '$T/claude.log'"
    rm -f "$T/dialog"
    tmux kill-pane -t "${h3#tmux:}"
    rc=0
    bash "$A" tell "$h3" "anyone there" >/dev/null 2>&1 || rc=$?
    expect "tmux: a pane that is gone: exit 3, not busy" [ "$rc" -eq 3 ]
    expect "tmux close: exit 0" bash "$A" close "$h"
    expect "tmux close: the pane is killed, its window stays with the other pane" bash -c "! tmux list-panes -a -F '#{pane_id}' | grep -qx '${h#tmux:}' && tmux list-panes -a -F '#{pane_id}' | grep -qx '${h2#tmux:}'"
    expect "tmux close: the last pane: exit 0" bash "$A" close "$h2"
    expect "tmux close: the last pane takes its window with it" bash -c "! tmux list-windows -F '#{window_name}' | grep -qx 'TK-2 impl'"
    expect "tmux close: closing it again, already gone: exit 0" bash "$A" close "$h2"
    other="$(tmux new-window -d -n other -P -F '#{pane_id}' sleep 30)"
    rc=0
    bash "$A" close "tmux:$other" >/dev/null 2>&1 || rc=$?
    expect "tmux close: a pane agent.sh did not start: exit 1" [ "$rc" -eq 1 ]
    expect "tmux close: that pane is left open" bash -c "tmux list-panes -a -F '#{pane_id}' | grep -qx '$other'"
    expect "tmux close: a handle agent.sh did not start that is gone already: exit 0" bash "$A" close tmux:%999
    echo "tmux:$other 1" >> "$T/tmp/run-tickets/started"
    expect "tmux close: a handle saved under another tmux server is gone: exit 0" bash "$A" close "tmux:$other"
    expect "tmux close: the pane now under that id is left open" bash -c "tmux list-panes -a -F '#{pane_id}' | grep -qx '$other'"
    tmux kill-server || true
else
    echo "skipped: tmux cases, tmux is not installed"
fi
echo "failures: $fails"
[ "$fails" -eq 0 ]

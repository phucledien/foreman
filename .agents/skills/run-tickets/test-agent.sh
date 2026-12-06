#!/bin/bash
# test-agent.sh - agent.sh with a fake claude, codex and opencode: tool detection, the
# harness and model per role from agents.toml, orchestrator.sh, the plain (headless)
# tool, the rex tool against a fake rex that keeps its blocks in files and, when tmux is
# installed, the tmux tool on a private tmux server. No network, no real agent, no real
# Rex pane.
#
#   bash .agents/skills/run-tickets/test-agent.sh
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
pane_id() {
    local ref
    IFS= read -r ref <"$1" || return 1
    printf '%s\n' "${ref##*|}"
}

mkdir -p "$T/repo/.agents/skills" "$T/repo/.claude/worktrees/x" "$T/bin" "$T/tmp"
cp -R "$src" "$T/repo/.agents/skills/run-tickets"
rm "$T/repo/.agents/skills/run-tickets/agents.toml"
git -c init.templateDir= init -q -b main "$T/repo"
A="$T/repo/.agents/skills/run-tickets/agent.sh"

cat > "$T/bin/claude" <<FAKE
#!/bin/bash
printf 'ARGS' >> "$T/claude.log"
for a in "\$@"; do printf ' [%s]' "\$(printf '%s' "\$a" | head -1)" >> "$T/claude.log"; done
echo >> "$T/claude.log"
echo "ENV advisor-off=\${CLAUDE_CODE_DISABLE_ADVISOR_TOOL:-} compact=\${CLAUDE_CODE_AUTO_COMPACT_WINDOW:-}" >> "$T/claude.log"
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
"block inspect") [ ! -f "$d/fail-inspect" ] || { echo "rex: the server did not answer" >&2; exit 1; }; [ -f "$d/blocks/$pos" ] || { echo "block target \"${pos#block:}\" not found" >&2; exit 1; }; printf '{"block":{"block_id":"%s","window_id":"%s"}}\n' "$pos" "$(cat "$d/blocks/$pos")" ;;
"block close") [ -f "$d/blocks/$pos" ] || exit 1; rm "$d/blocks/$pos" ;;
"block ls") [ -f "$d/windows/$win" ] || exit 1; grep -lx "$win" "$d"/blocks/* 2>/dev/null | xargs -n1 basename 2>/dev/null; true ;;
"window close") [ -f "$d/windows/$pos" ] || exit 1; rm "$d/windows/$pos" ;;
*) exit 0 ;;
esac
FAKE
chmod +x "$T/bin/rex"
export PATH="$T/bin:$PATH" TMPDIR="$T/tmp" RUN_TICKETS_CLAUDE="$T/bin/claude" FAKE_REX="$T/rex"
unset REX_SESSION TMUX RUN_TICKETS_TOOL RUN_TICKETS_FLAGS RUN_TICKETS_MODEL
unset RUN_TICKETS_IMPL_MODEL RUN_TICKETS_REVIEW_MODEL RUN_TICKETS_ADVISOR RUN_TICKETS_COMPACT_AT
unset CLAUDE_CODE_DISABLE_ADVISOR_TOOL CLAUDE_CODE_AUTO_COMPACT_WINDOW
unset BOARD_OWNER BOARD_OWNER_KIND BOARD_NUMBER
unset RUN_TICKETS_CONFIG RUN_TICKETS_IMPL_HARNESS RUN_TICKETS_REVIEW_HARNESS RUN_TICKETS_CODEX RUN_TICKETS_OPENCODE RUN_TICKETS_CODEX_FLAGS RUN_TICKETS_OPENCODE_FLAGS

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
expect "plain start: the advisor is off and the context is summarized at 200000" bash -c "[ \"\$(grep -c '^ENV' '$T/claude.log')\" = 1 ] && grep -qx 'ENV advisor-off=1 compact=200000' '$T/claude.log'"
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
expect "plain: the resumed session has the same two limits" bash -c "tail -1 '$T/claude.log' | grep -qx 'ENV advisor-off=1 compact=200000'"

sleep 2.5
: > "$T/claude.log"
hr="$(RUN_TICKETS_REVIEW_MODEL=claude-sonnet-5-5 bash "$A" start review TK-7 47 docs/x reviewer 2>/dev/null)"
RUN_TICKETS_REVIEW_MODEL=claude-sonnet-5-5 bash "$A" start impl TK-7 47 docs/x implementer >/dev/null 2>&1
sleep 0.5
expect "a role model: the reviewer runs on RUN_TICKETS_REVIEW_MODEL" grep -q "^ARGS \[-p\] \[--model\] \[claude-sonnet-5-5\] \[--session-id\] \[${hr#plain:}\] \[-n\] \[TK-7 review\]" "$T/claude.log"
expect "a role model: the implementer keeps the default model" grep -q "^ARGS \[-p\] \[--model\] \[claude-opus-5-5\] .*\[TK-7 impl\]" "$T/claude.log"
sleep 2.5
bash "$A" tell "$hr" "the author responded"
sleep 0.3
expect "a role model: tell resumes the reviewer on its own model, with the setting gone" grep -q "^ARGS \[-p\] \[--model\] \[claude-sonnet-5-5\] \[--resume\] \[${hr#plain:}\] \[the author responded\]" "$T/claude.log"
sleep 2.5
: > "$T/claude.log"
RUN_TICKETS_IMPL_MODEL=claude-sonnet-5-5 RUN_TICKETS_MODEL=claude-haiku-5-5 bash "$A" start impl TK-8 48 docs/x implementer >/dev/null 2>&1
RUN_TICKETS_IMPL_MODEL=claude-sonnet-5-5 RUN_TICKETS_MODEL=claude-haiku-5-5 bash "$A" start review TK-8 48 docs/x reviewer >/dev/null 2>&1
sleep 0.5
expect "a role model: RUN_TICKETS_IMPL_MODEL is the implementer's, RUN_TICKETS_MODEL the other role's" bash -c "grep -q '^ARGS \[-p\] \[--model\] \[claude-sonnet-5-5\] .*\[TK-8 impl\]' '$T/claude.log' && grep -q '^ARGS \[-p\] \[--model\] \[claude-haiku-5-5\] .*\[TK-8 review\]' '$T/claude.log'"
sleep 2.5
: > "$T/claude.log"
RUN_TICKETS_ADVISOR=1 RUN_TICKETS_COMPACT_AT=off bash "$A" start impl TK-9 49 docs/x implementer >/dev/null 2>&1
sleep 0.5
expect "RUN_TICKETS_ADVISOR=1 and RUN_TICKETS_COMPACT_AT=off: neither limit is set" grep -qx "ENV advisor-off= compact=" "$T/claude.log"
sleep 2.5
: > "$T/claude.log"
RUN_TICKETS_COMPACT_AT=150000 bash "$A" start impl TK-9 49 docs/x implementer >/dev/null 2>&1
sleep 0.5
expect "RUN_TICKETS_COMPACT_AT=150000 reaches the agent" grep -qx "ENV advisor-off=1 compact=150000" "$T/claude.log"
sleep 2.5
: > "$T/claude.log"
for bad in 200k 5000; do
    rc=0
    RUN_TICKETS_COMPACT_AT="$bad" bash "$A" start impl TK-9 49 docs/x implementer >/dev/null 2>&1 || rc=$?
    expect "RUN_TICKETS_COMPACT_AT=$bad: exit 2 and no agent started" bash -c "[ $rc -eq 2 ] && [ ! -s '$T/claude.log' ]"
done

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
expect "rex start: the pane command carries the two limits" bash -c "[ \"\$(grep -c 'exec env .* CLAUDE_CODE_DISABLE_ADVISOR_TOOL=1 CLAUDE_CODE_AUTO_COMPACT_WINDOW=200000\$' '$T/rex/calls')\" = 2 ]"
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

seen() {
    local n=0
    while [ "$n" -lt 80 ]; do
        [ "$(grep -c "${3:-^ARGS}" "$1" 2>/dev/null)" -ge "$2" ] && return 0
        sleep 0.1
        n=$((n + 1))
    done
    return 0
}
export FAKE_DIR="$T"
cat > "$T/bin/codex" <<'FAKE'
#!/bin/bash
echo $$ >> "$FAKE_DIR/codex.pids"
line=ARGS
for a in "$@"; do line="$line [$(printf '%s' "$a" | head -1)]"; done
printf '%s\nENV advisor-off=%s cwd=%s\n' "$line" "${CLAUDE_CODE_DISABLE_ADVISOR_TOOL:-}" "$(basename "$PWD")" >> "$FAKE_DIR/codex.log"
if [ -f "$FAKE_DIR/dead" ]; then
    echo "error: not logged in"
    exit 1
fi
echo "Reading additional input from stdin..."
echo '{"type":"thread.started","thread_id":"thread-123"}'
echo '{"type":"turn.started"}'
sleep 1
FAKE
cat > "$T/bin/opencode" <<'FAKE'
#!/bin/bash
line=ARGS
for a in "$@"; do line="$line [$(printf '%s' "$a" | head -1)]"; done
echo "$line" >> "$FAKE_DIR/opencode.log"
echo '{"type":"step_start","sessionID":"ses_abc","part":{"sessionID":"ses_abc"}}'
sleep 1
FAKE
chmod +x "$T/bin/codex" "$T/bin/opencode"
cat > "$T/mixed.toml" <<'CFG'
[roles.implementer]
harness = "opencode"
model = "opencode/deepseek-v4.1-flash"

[roles.reviewer]
harness = "codex"
model = "gpt-6.2-sol"

[roles.spec-reviewer]
harness = "claude"
model = "claude-sonnet-5-5"

[harness.claude]
advisor = true
compact_at = "off"
CFG
sleep 2.5
: > "$T/claude.log"
: > "$T/codex.log"
: > "$T/opencode.log"
export RUN_TICKETS_CONFIG="$T/mixed.toml"
hc="$(RUN_TICKETS_FLAGS="--claude-flag" RUN_TICKETS_CODEX_FLAGS="-c sandbox_mode=x" bash "$A" start review TK-10 50 docs/x reviewer 2>/dev/null)"
seen "$T/codex.log" 1
expect "codex reviewer: a plain handle" bash -c "case '$hc' in plain:*-*) ;; *) exit 1 ;; esac"
expect "codex reviewer: codex exec with its model and its own flags, none of Claude's" grep -q "^ARGS \[exec\] \[--json\] \[-m\] \[gpt-6.2-sol\] \[-c\] \[sandbox_mode=x\] \[You are the reviewer for TK-10 " "$T/codex.log"
expect "codex reviewer: no claude started, it runs in the worktree with no Claude limit" bash -c "[ ! -s '$T/claude.log' ] && grep -qx 'ENV advisor-off= cwd=x' '$T/codex.log'"
expect "codex reviewer: busy while it runs" bash "$A" busy "$hc"
sleep 1.5
bash "$A" tell "$hc" "the author responded"
seen "$T/codex.log" 2
expect "codex reviewer: tell resumes the thread its log named" grep -qx "ARGS \[exec\] \[resume\] \[--json\] \[-m\] \[gpt-6.2-sol\] \[thread-123\] \[the author responded\]" "$T/codex.log"
sleep 1.5
touch "$T/dead"
hd="$(bash "$A" start review TK-11 51 docs/x reviewer 2>/dev/null)"
seen "$T/codex.log" 3
sleep 0.5
rm "$T/dead"
before="$(grep -c '^ARGS' "$T/codex.log")"
rc=0
bash "$A" tell "$hd" "hello" >/dev/null 2>&1 || rc=$?
expect "codex: a start that died gave no session id, tell exits 3 and starts nothing" bash -c "[ $rc -eq 3 ] && [ \"\$(grep -c '^ARGS' '$T/codex.log')\" = $before ]"

ho="$(RUN_TICKETS_OPENCODE_FLAGS="--auto" bash "$A" start impl TK-10 50 docs/x implementer 2>/dev/null)"
seen "$T/opencode.log" 1
expect "opencode implementer: opencode run with its model, its flags and a title" grep -q "^ARGS \[run\] \[--format\] \[json\] \[-m\] \[opencode/deepseek-v4.1-flash\] \[--auto\] \[--title\] \[TK-10 impl\] \[You are the implementer for TK-10 " "$T/opencode.log"
sleep 1.5
bash "$A" tell "$ho" "round 1 was posted"
seen "$T/opencode.log" 2
expect "opencode implementer: tell continues the session its log named" grep -qx "ARGS \[run\] \[--format\] \[json\] \[-m\] \[opencode/deepseek-v4.1-flash\] \[-s\] \[ses_abc\] \[round 1 was posted\]" "$T/opencode.log"
read -r ho_pid _ < "$T/tmp/run-tickets/${ho#plain:}.pid"
expect "opencode implementer: close ends it like any plain agent" bash -c "kill -0 $ho_pid && bash '$A' close '$ho' && ! kill -0 $ho_pid"

bash "$A" start review SPEC-1 60 docs/x spec-reviewer >/dev/null 2>&1
seen "$T/claude.log" 1 '^ENV'
expect "a role named after a prompt wins for that prompt, with the file's Claude settings" bash -c "grep -q '^ARGS \[-p\] \[--model\] \[claude-sonnet-5-5\] .*\[SPEC-1 review\]' '$T/claude.log' && grep -qx 'ENV advisor-off= compact=' '$T/claude.log'"
sleep 2.5
: > "$T/claude.log"
: > "$T/codex.log"
RUN_TICKETS_REVIEW_HARNESS=claude RUN_TICKETS_ADVISOR=0 bash "$A" start review TK-12 52 docs/x reviewer >/dev/null 2>&1
seen "$T/claude.log" 1 '^ENV'
expect "the environment's harness wins, the file's model for the other harness is dropped, RUN_TICKETS_ADVISOR=0 turns the advisor off" bash -c "[ ! -s '$T/codex.log' ] && grep -q '^ARGS \[-p\] \[--model\] \[claude-opus-5-5\] ' '$T/claude.log' && grep -qx 'ENV advisor-off=1 compact=' '$T/claude.log'"
RUN_TICKETS_MODEL=claude-haiku-5-5 bash "$A" start review TK-12 52 docs/x reviewer >/dev/null 2>&1
seen "$T/codex.log" 1
expect "RUN_TICKETS_MODEL is for Claude roles: a codex role keeps its own model" grep -q "^ARGS \[exec\] \[--json\] \[-m\] \[gpt-6.2-sol\] \[You are" "$T/codex.log"
sleep 2.5
: > "$T/codex.log"
printf '{"roles":{"reviewer":{"harness":"codex"}}}\n' > "$T/mixed.json"
RUN_TICKETS_CONFIG="$T/mixed.json" bash "$A" start review TK-12 52 docs/x reviewer >/dev/null 2>&1
seen "$T/codex.log" 1
expect "a .json config of the same shape works, and no model means none is passed" grep -q "^ARGS \[exec\] \[--json\] \[You are the reviewer" "$T/codex.log"
sleep 1.5
: > "$T/codex.log"
: > "$T/claude.log"
printf '[roles.reviewer]\nharness = "cursor"\n' > "$T/bad.toml"
printf '[roles\n' > "$T/broken.toml"
for cfg in bad.toml broken.toml none.toml; do
    rc=0
    RUN_TICKETS_CONFIG="$T/$cfg" bash "$A" start review TK-12 52 docs/x reviewer >/dev/null 2>&1 || rc=$?
    expect "config $cfg (an unknown harness, a file that does not parse, no file): exit 2 and no agent" bash -c "[ $rc -eq 2 ] && [ ! -s '$T/codex.log' ] && [ ! -s '$T/claude.log' ]"
done
rc=0
RUN_TICKETS_CODEX=no-such-codex bash "$A" start review TK-12 52 docs/x reviewer >/dev/null 2>&1 || rc=$?
expect "a harness that is not installed: exit 2" [ "$rc" -eq 2 ]

calls="$(wc -l < "$T/rex/calls" | tr -d ' ')"
x1="$(REX_SESSION=s RUN_TICKETS_TOOL=rex RUN_TICKETS_IMPL_HARNESS=claude bash "$A" start impl TK-13 53 docs/x implementer)"
x2="$(REX_SESSION=s RUN_TICKETS_TOOL=rex bash "$A" start review TK-13 53 docs/x reviewer --beside "$x1" 2>/dev/null)"
expect "rex: a Claude implementer gets a pane, the codex reviewer beside it gets a pane that splits" bash -c "case '$x1' in rex:*) ;; *) exit 1 ;; esac; case '$x2' in plain:*) ;; *) exit 1 ;; esac; [ -f '$T/tmp/run-tickets/${x2#plain:}.pane' ] && [ \"\$(tail -n +$((calls + 1)) '$T/rex/calls' | grep -c '^split')\" = 1 ]"
x3="$(REX_SESSION=s RUN_TICKETS_TOOL=rex RUN_TICKETS_REVIEW_HARNESS=claude bash "$A" start review TK-13 53 docs/x reviewer --beside "$x2")"
expect "rex: a Claude reviewer beside a codex pane splits that pane" bash -c "case '$x3' in rex:*) ;; *) exit 1 ;; esac; tail -1 '$T/rex/calls' | grep -q '^split'"

: > "$T/rex/calls"
: > "$T/codex.log"
: > "$T/opencode.log"
rc="$(REX_SESSION=s RUN_TICKETS_TOOL=rex bash "$A" start review TK-14 54 docs/x reviewer 2>/dev/null)"
seen "$T/codex.log" 1
expect "rex: a codex reviewer is plain and gets a labelled pane tailing its log" bash -c "case '$rc' in plain:*) ;; *) exit 1 ;; esac; [ -f '$T/tmp/run-tickets/${rc#plain:}.pane' ] && grep -q '^window new -s s TK-14 review' '$T/rex/calls'"
sleep 1.2
bash "$A" tell "$rc" "one line"
seen "$T/codex.log" 2
expect "rex: tell reaches the codex agent in a pane by resuming its session" grep -qx "ARGS \[exec\] \[resume\] \[--json\] \[-m\] \[gpt-6.2-sol\] \[thread-123\] \[one line\]" "$T/codex.log"
expect "rex: close of a codex agent closes its pane and ends the run" bash -c "pane=\$(cat '$T/tmp/run-tickets/${rc#plain:}.pane') && REX_SESSION=s bash '$A' close '$rc' && [ ! -f '$T/rex/blocks/\${pane#rex:}' ]"
rl="$(REX_SESSION=s RUN_TICKETS_TOOL=rex bash "$A" start review TK-19 59 docs/x reviewer 2>/dev/null)"
rl_pane="$(cat "$T/tmp/run-tickets/${rl#plain:}.pane")"
touch "$T/rex/fail-inspect"
rc=0
REX_SESSION=s bash "$A" close "$rl" >/dev/null 2>&1 || rc=$?
rm -f "$T/rex/fail-inspect"
expect "rex close: a block lookup that fails is not taken as gone" [ "$rc" -eq 1 ]
expect "rex close: after a failed lookup the record and the pane are kept" bash -c "[ -f '$T/tmp/run-tickets/${rl#plain:}.pane' ] && [ -f '$T/rex/blocks/${rl_pane#rex:}' ]"
expect "rex close: a retry once the lookup works closes the pane" bash -c "REX_SESSION=s bash '$A' close '$rl' && [ ! -f '$T/rex/blocks/${rl_pane#rex:}' ] && [ ! -f '$T/tmp/run-tickets/${rl#plain:}.pane' ]"
ro="$(REX_SESSION=s RUN_TICKETS_TOOL=rex bash "$A" start impl TK-15 55 docs/x implementer 2>/dev/null)"
seen "$T/opencode.log" 1
expect "rex: an opencode implementer is plain and gets a labelled pane tailing its log" bash -c "case '$ro' in plain:*) ;; *) exit 1 ;; esac; [ -f '$T/tmp/run-tickets/${ro#plain:}.pane' ] && grep -q '^window new -s s TK-15 impl' '$T/rex/calls'"
sleep 1.2
bash "$A" tell "$ro" "one line"
seen "$T/opencode.log" 2
expect "rex: tell reaches the opencode agent in a pane by continuing its session" grep -qx "ARGS \[run\] \[--format\] \[json\] \[-m\] \[opencode/deepseek-v4.1-flash\] \[-s\] \[ses_abc\] \[one line\]" "$T/opencode.log"
expect "rex: close of an opencode agent closes its pane and ends the run" bash -c "pane=\$(cat '$T/tmp/run-tickets/${ro#plain:}.pane') && REX_SESSION=s bash '$A' close '$ro' && [ ! -f '$T/rex/blocks/\${pane#rex:}' ]"
unset RUN_TICKETS_CONFIG
for r in impl review orchestrator; do
    expect "the shipped agents.toml gives $r a harness the loop knows" bash -c "RUN_TICKETS_CONFIG='$src/agents.toml' python3 -I '$src/agents.py' $r | head -1 | grep -Eqx 'claude|codex|opencode'"
done
cat > "$T/odd.toml" <<'CFG'
# who reviews
[roles.reviewer]   # a note
harness="codex"   # another
model = "a#b"

[harness.claude]
advisor = true # on
compact_at   =   150000
CFG
cat > "$T/same.py" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import agents
small = agents.small_toml(open(sys.argv[2]).read(), sys.argv[2])
try:
    import tomllib
except ImportError:
    sys.exit(0)
with open(sys.argv[2], "rb") as f:
    sys.exit(0 if small == tomllib.load(f) else 1)
PY
cat > "$T/refuse.py" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import agents
taken = []
for text in ['a = [1]', 'a = {b = 1}', 'a = "x\\n"', "a = 'x'", 'a = 1\na = 2', 'a = 1.5', '["a"]', '[a', 'a = "x', 'a', '[a]\nb = 1\n[a.b]']:
    try:
        agents.small_toml(text, "x")
        taken.append(text)
    except ValueError:
        pass
print(taken)
sys.exit(1 if taken else 0)
PY
for f in "$src/agents.toml" "$T/mixed.toml" "$T/odd.toml"; do
    expect "the small TOML reader for Python before 3.11 reads $(basename "$f") as tomllib does" python3 -I -B "$T/same.py" "$src" "$f"
done
expect "the small TOML reader refuses what it does not know (a list, an inline table, an escape, a number with a point)" python3 -I -B "$T/refuse.py" "$src"
RUN_TICKETS_CONFIG="$T/odd.toml" python3 -I "$src/agents.py" review > "$T/odd.out"
expect "a file with notes after its values is read: harness, model, advisor and size" bash -c "[ \"\$(tr '\n' ' ' < '$T/odd.out')\" = 'codex a#b 1 150000 ' ]"
old="00000000-0000-0000-0000-00000000000a"
printf '%s\n' "$T/repo/.claude/worktrees/x" > "$T/tmp/run-tickets/$old.dir"
printf '1 x\n' > "$T/tmp/run-tickets/$old.pid"
: > "$T/claude.log"
RUN_TICKETS_CONFIG="$T/mixed.toml" bash "$A" tell "plain:$old" "still there"
seen "$T/claude.log" 1 '^ENV'
expect "a plain session from before the file, with no saved harness: tell resumes it on Claude with the default model" grep -qx "ARGS \[-p\] \[--model\] \[claude-opus-5-5\] \[--resume\] \[$old\] \[still there\]" "$T/claude.log"
sleep 2.5

O="$T/repo/.agents/skills/run-tickets/orchestrator.sh"
: > "$T/claude.log"
printf '[roles.orchestrator]\nmodel = "claude-sonnet-5-5"\n' > "$T/orch.toml"
RUN_TICKETS_CONFIG="$T/orch.toml" RUN_TICKETS_MODEL=claude-haiku-5-5 bash "$O" --flag-x </dev/null >/dev/null 2>&1 || true
expect "orchestrator.sh: claude on the file's model, the other arguments passed on" grep -qx "ARGS \[--model\] \[claude-sonnet-5-5\] \[--flag-x\]" "$T/claude.log"
printf '[roles.orchestrator]\nharness = "codex"\n' > "$T/orch2.toml"
rc=0
RUN_TICKETS_CONFIG="$T/orch2.toml" bash "$O" </dev/null >/dev/null 2>&1 || rc=$?
expect "orchestrator.sh: another harness for the orchestrator: exit 2" [ "$rc" -eq 2 ]

if command -v tmux >/dev/null 2>&1; then
    real_tmux="$(command -v tmux)"
    cat > "$T/bin/tmux" <<WRAP
#!/bin/bash
if [ -f "$T/fail-split" ] && [ "\$1" = split-window ]; then exit 1; fi
if [ -f "$T/fail-list" ]; then
    for a in "\$@"; do
        [ "\$a" = list-panes ] && { echo "tmux: lost the server" >&2; exit 1; }
    done
fi
exec "$real_tmux" -L "tk-test-$$" -f /dev/null "\$@"
WRAP
    chmod +x "$T/bin/tmux"
    tmux new-session -d -s t -x 200 -y 50
    : > "$T/claude.log"
    export RUN_TICKETS_TOOL=tmux
    h="$(bash "$A" start impl TK-2 42 docs/x implementer)"
    expect "tmux start: a tmux pane handle" bash -c "case '$h' in tmux:%*) ;; *) exit 1 ;; esac"
    sleep 0.7
    expect "tmux start: interactive, named, with the prompt" grep -q "^ARGS \[--model\] \[claude-opus-5-5\] \[-n\] \[TK-2 impl\] \[You are the implementer for TK-2" "$T/claude.log"
    expect "tmux start: the pane has the two limits" grep -qx "ENV advisor-off=1 compact=200000" "$T/claude.log"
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
    expect "tmux --beside: a Claude reviewer beside a Claude implementer keeps the default pane title" [ "$(tmux display-message -p -t "${h2#tmux:}" '#{pane_title}')" != "TK-2 review" ]
    expect "tmux --beside: a Claude split leaves the window's pane borders as they were" [ -z "$(tmux show-options -w -t "${h2#tmux:}" pane-border-status)" ]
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
    rc=0
    bash "$A" close "tmux:" >/dev/null 2>&1 || rc=$?
    expect "tmux close: an empty pane id is refused" [ "$rc" -eq 2 ]
    expect "tmux close: an empty pane id kills nothing" bash -c "tmux list-panes -a -F '#{pane_id}' | grep -qx '$other'"
    printf 'tmux:%s 1 -\n' "$other" >> "$T/tmp/run-tickets/started"
    rc=0
    bash "$A" close "tmux:$other" >/dev/null 2>&1 || rc=$?
    expect "tmux close: a record from another server: exit 1, nothing closed" [ "$rc" -eq 1 ]
    expect "tmux close: the pane now under that id is left open" bash -c "tmux list-panes -a -F '#{pane_id}' | grep -qx '$other'"
    printf 'tmux:%%999 1 /nonexistent/tmux-socket\n' >> "$T/tmp/run-tickets/started"
    expect "tmux close: a pane whose server is gone: exit 0" bash "$A" close tmux:%999
    export RUN_TICKETS_CONFIG="$T/mixed.toml"
    : > "$T/codex.log"
    tc="$(bash "$A" start review TK-16 56 docs/x reviewer 2>/dev/null)"
    seen "$T/codex.log" 1
    expect "tmux: a codex reviewer is plain, in a window named for the agent that tails its log" bash -c "case '$tc' in plain:*) ;; *) exit 1 ;; esac; [ -f '$T/tmp/run-tickets/${tc#plain:}.pane' ] && tmux list-windows -F '#{window_name}' | grep -qx 'TK-16 review'"
    sleep 1.2
    bash "$A" tell "$tc" "one line"
    seen "$T/codex.log" 2
    expect "tmux: tell reaches the codex agent by resuming its session" grep -qx "ARGS \[exec\] \[resume\] \[--json\] \[-m\] \[gpt-6.2-sol\] \[thread-123\] \[one line\]" "$T/codex.log"
    tc_pane="$(pane_id "$T/tmp/run-tickets/${tc#plain:}.pane")"
    expect "tmux: close of a codex agent kills the pane that tailed its log" bash -c "bash '$A' close '$tc' && ! tmux list-panes -a -F '#{pane_id}' | grep -qx '$tc_pane'"
    : > "$T/opencode.log"
    to="$(bash "$A" start impl TK-17 57 docs/x implementer 2>/dev/null)"
    seen "$T/opencode.log" 1
    expect "tmux: an opencode implementer is plain, in a window named for the agent" bash -c "case '$to' in plain:*) ;; *) exit 1 ;; esac; [ -f '$T/tmp/run-tickets/${to#plain:}.pane' ] && tmux list-windows -F '#{window_name}' | grep -qx 'TK-17 impl'"
    sleep 1.2
    bash "$A" tell "$to" "one line"
    seen "$T/opencode.log" 2
    expect "tmux: tell reaches the opencode agent by continuing its session" grep -qx "ARGS \[run\] \[--format\] \[json\] \[-m\] \[opencode/deepseek-v4.1-flash\] \[-s\] \[ses_abc\] \[one line\]" "$T/opencode.log"
    to_pane="$(pane_id "$T/tmp/run-tickets/${to#plain:}.pane")"
    expect "tmux: close of an opencode agent kills the pane that tailed its log" bash -c "bash '$A' close '$to' && ! tmux list-panes -a -F '#{pane_id}' | grep -qx '$to_pane'"
    : > "$T/opencode.log"
    : > "$T/codex.log"
    ti="$(bash "$A" start impl TK-18 58 docs/x implementer 2>/dev/null)"
    seen "$T/opencode.log" 1
    tr="$(bash "$A" start review TK-18 58 docs/x reviewer --beside "$ti" 2>/dev/null)"
    seen "$T/codex.log" 1
    ti_pane="$(pane_id "$T/tmp/run-tickets/${ti#plain:}.pane")"
    tr_pane="$(pane_id "$T/tmp/run-tickets/${tr#plain:}.pane")"
    expect "tmux --beside: a codex reviewer splits beside an opencode implementer" bash -c "[ '$ti_pane' != '$tr_pane' ] && [ \"\$(tmux display-message -p -t '$ti_pane' '#{window_id}')\" = \"\$(tmux display-message -p -t '$tr_pane' '#{window_id}')\" ]"
    expect "tmux --beside: the split reviewer pane is labelled" [ "$(tmux display-message -p -t "$tr_pane" '#{pane_title}')" = "TK-18 review" ]
    expect "tmux --beside: the split label sits on a visible border" [ "$(tmux show-options -w -t "$tr_pane" pane-border-status)" = "pane-border-status top" ]
    sleep 1.2
    expect "tmux --beside: the reviewer pane shows its agent's log" bash -c "tmux capture-pane -p -t '$tr_pane' | grep -q 'thread-123'"
    expect "tmux --beside: the implementer pane shows its agent's log" bash -c "tmux capture-pane -p -t '$ti_pane' | grep -q 'ses_abc'"
    expect "tmux --beside: close kills the reviewer pane" bash -c "bash '$A' close '$tr' && ! tmux list-panes -a -F '#{pane_id}' | grep -qx '$tr_pane'"
    expect "tmux --beside: close kills the implementer pane" bash -c "bash '$A' close '$ti' && ! tmux list-panes -a -F '#{pane_id}' | grep -qx '$ti_pane'"
    keep="$(tmux new-window -d -n keep -P -F '#{pane_id}' sleep 30)"
    : > "$T/codex.pids"
    before_pids="$(find "$T/tmp/run-tickets" -name '*.pid' | wc -l | tr -d ' ')"
    touch "$T/fail-split"
    rc=0
    RUN_TICKETS_CONFIG="$T/mixed.toml" bash "$A" start review TK-20 60 docs/x reviewer --beside "tmux:$keep" >/dev/null 2>&1 || rc=$?
    rm -f "$T/fail-split"
    sleep 0.2
    expect "tmux --beside: a split that fails fails the start" [ "$rc" -ne 0 ]
    expect "tmux --beside: the failed start left no agent process" bash -c "[ ! -s '$T/codex.pids' ] || ! kill -0 \"\$(tail -1 '$T/codex.pids')\""
    expect "tmux --beside: the failed start left no pid record" [ "$(find "$T/tmp/run-tickets" -name '*.pid' | wc -l | tr -d ' ')" = "$before_pids" ]
    expect "tmux --beside: the failed start left the target pane open" bash -c "tmux list-panes -a -F '#{pane_id}' | grep -qx '$keep'"
    touch "$T/fail-split"
    rc=0
    RUN_TICKETS_CONFIG="$T/mixed.toml" RUN_TICKETS_REVIEW_HARNESS=claude bash "$A" start review TK-21 61 docs/x reviewer --beside "tmux:$keep" >/dev/null 2>&1 || rc=$?
    rm -f "$T/fail-split"
    expect "tmux --beside: a split that fails fails a Claude start too" [ "$rc" -ne 0 ]
    expect "tmux --beside: the failed Claude start left the target pane open" bash -c "tmux list-panes -a -F '#{pane_id}' | grep -qx '$keep'"
    before_windows="$(tmux list-windows -a | wc -l | tr -d ' ')"
    : > "$T/codex.pids"
    rc=0
    RUN_TICKETS_CONFIG="$T/mixed.toml" bash "$A" start review TK-24 64 docs/x reviewer --beside "tmux:%9999" >/dev/null 2>&1 || rc=$?
    expect "tmux --beside: a stale pane fails a codex start" [ "$rc" -ne 0 ]
    expect "tmux --beside: a stale pane opens no window of its own" [ "$(tmux list-windows -a | wc -l | tr -d ' ')" = "$before_windows" ]
    expect "tmux --beside: a stale pane starts no agent" [ ! -s "$T/codex.pids" ]
    rc=0
    RUN_TICKETS_CONFIG="$T/mixed.toml" RUN_TICKETS_REVIEW_HARNESS=claude bash "$A" start review TK-25 65 docs/x reviewer --beside "tmux:%9999" >/dev/null 2>&1 || rc=$?
    expect "tmux --beside: a stale pane fails a Claude start" [ "$rc" -ne 0 ]
    expect "tmux --beside: a stale pane opens no Claude window" [ "$(tmux list-windows -a | wc -l | tr -d ' ')" = "$before_windows" ]
    : > "$T/codex.log"
    tl="$(bash "$A" start review TK-26 66 docs/x reviewer 2>/dev/null)"
    seen "$T/codex.log" 1
    tl_pane="$(pane_id "$T/tmp/run-tickets/${tl#plain:}.pane")"
    touch "$T/fail-list"
    rc=0
    bash "$A" close "$tl" >/dev/null 2>&1 || rc=$?
    rm -f "$T/fail-list"
    expect "tmux close: a pane lookup that fails is not taken as gone" [ "$rc" -eq 1 ]
    expect "tmux close: after a failed lookup the record and the pane are kept" bash -c "[ -f '$T/tmp/run-tickets/${tl#plain:}.pane' ] && tmux list-panes -a -F '#{pane_id}' | grep -qx '$tl_pane'"
    expect "tmux close: a retry once the lookup works closes the pane" bash -c "bash '$A' close '$tl' && ! tmux list-panes -a -F '#{pane_id}' | grep -qx '$tl_pane' && [ ! -f '$T/tmp/run-tickets/${tl#plain:}.pane' ]"
    : > "$T/codex.log"
    hk="$(bash "$A" start review TK-22 62 docs/x reviewer 2>/dev/null)"
    seen "$T/codex.log" 1
    hk_pane="$(pane_id "$T/tmp/run-tickets/${hk#plain:}.pane")"
    mkdir -p "$T/bin2"
    cat > "$T/bin2/tmux" <<WRAP
#!/bin/bash
for a in "\$@"; do
    [ "\$a" = -S ] && exec "$real_tmux" -f /dev/null "\$@"
done
exec "$real_tmux" -L "tk-test-b-$$" -f /dev/null "\$@"
WRAP
    chmod +x "$T/bin2/tmux"
    "$T/bin2/tmux" new-session -d -s b -x 100 -y 30
    n=0
    while [ "$n" -lt 30 ] && ! "$T/bin2/tmux" list-panes -a -F '#{pane_id}' | grep -qx "$hk_pane"; do
        "$T/bin2/tmux" new-window -d sleep 30
        n=$((n + 1))
    done
    rc=0
    PATH="$T/bin2:$PATH" bash "$A" close "$hk" >/dev/null 2>&1 || rc=$?
    expect "tmux close: a handle closes on the server that holds its pane" [ "$rc" -eq 0 ]
    expect "tmux close: the pane on the recorded server is gone" bash -c "! tmux list-panes -a -F '#{pane_id}' | grep -qx '$hk_pane'"
    expect "tmux close: the same pane id on another server is left open" bash -c "'$T/bin2/tmux' list-panes -a -F '#{pane_id}' | grep -qx '$hk_pane'"
    : > "$T/codex.log"
    tp="$(bash "$A" start review TK-23 63 docs/x reviewer 2>/dev/null)"
    seen "$T/codex.log" 1
    ref="$(cat "$T/tmp/run-tickets/${tp#plain:}.pane")"
    IFS='|' read -r _ sock tp_pane <<< "${ref#tmux:}"
    printf 'tmux:0|%s|%s\n' "$sock" "$tp_pane" > "$T/tmp/run-tickets/${tp#plain:}.pane"
    rc=0
    bash "$A" close "$tp" >/dev/null 2>&1 || rc=$?
    expect "tmux close: a pane whose server record does not match is left open" [ "$rc" -eq 1 ]
    expect "tmux close: the cleanup record is kept for a retry" bash -c "[ -f '$T/tmp/run-tickets/${tp#plain:}.pane' ] && tmux list-panes -a -F '#{pane_id}' | grep -qx '$tp_pane'"
    printf 'tmux:%s|%s|%s\n' "$(tmux display-message -p '#{pid}')" "$sock" "$tp_pane" > "$T/tmp/run-tickets/${tp#plain:}.pane"
    expect "tmux close: a retry with the right record closes the pane" bash -c "bash '$A' close '$tp' && ! tmux list-panes -a -F '#{pane_id}' | grep -qx '$tp_pane'"
    before_windows="$(tmux list-windows -a | wc -l | tr -d ' ')"
    : > "$T/codex.pids"
    printf 'tmux:%s|%s|%s\n' "$("$T/bin2/tmux" display-message -p '#{pid}')" "$("$T/bin2/tmux" display-message -p '#{socket_path}')" "$hk_pane" > "$T/tmp/run-tickets/elsewhere.pane"
    rc=0
    RUN_TICKETS_CONFIG="$T/mixed.toml" bash "$A" start review TK-27 67 docs/x reviewer --beside plain:elsewhere >/dev/null 2>&1 || rc=$?
    expect "tmux --beside: a pane on another server fails the start" [ "$rc" -ne 0 ]
    expect "tmux --beside: a pane on another server opens no window of its own" [ "$(tmux list-windows -a | wc -l | tr -d ' ')" = "$before_windows" ]
    expect "tmux --beside: a pane on another server starts no agent" [ ! -s "$T/codex.pids" ]
    rm -f "$T/tmp/run-tickets/elsewhere.pane"
    unset RUN_TICKETS_CONFIG
    ha="$(bash "$A" start impl TK-30 70 docs/x implementer)"
    ha_pane="${ha#tmux:}"
    mkdir -p "$T/bin3"
    cat > "$T/bin3/tmux" <<WRAP
#!/bin/bash
for a in "\$@"; do
    [ "\$a" = -S ] && exec "$real_tmux" -f /dev/null "\$@"
done
exec "$real_tmux" -L "tk-test-c-$$" -f /dev/null "\$@"
WRAP
    chmod +x "$T/bin3/tmux"
    "$T/bin3/tmux" new-session -d -s c -x 100 -y 30 sleep 60
    last="$("$T/bin3/tmux" list-panes -a -F '#{pane_id}' | tail -1)"
    n=0
    while [ "$n" -lt 300 ] && [ "${last#%}" -lt "$((${ha_pane#%} - 1))" ]; do
        last="$("$T/bin3/tmux" new-window -d -P -F '#{pane_id}' sleep 60)"
        n=$((n + 1))
    done
    hc="$(PATH="$T/bin3:$PATH" bash "$A" start impl TK-31 71 docs/x implementer)"
    expect "tmux: a second server gives a Claude agent the same pane handle" [ "$hc" = "$ha" ]
    sleep 3
    rc=0
    bash "$A" busy "$ha" >/dev/null 2>&1 || rc=$?
    expect "tmux busy: a live Claude agent whose handle another server reused is not gone" [ "$rc" -ne 3 ]
    rc=0
    PATH="$T/bin3:$PATH" bash "$A" busy "$hc" >/dev/null 2>&1 || rc=$?
    expect "tmux busy: the other server's agent under that handle is not gone either" [ "$rc" -ne 3 ]
    expect "tmux close: a reused Claude handle closes on this server" bash "$A" close "$ha"
    expect "tmux close: this server's pane is gone" bash -c "! tmux list-panes -a -F '#{pane_id}' | grep -qx '$ha_pane'"
    expect "tmux close: the other server's pane with that id is left open" bash -c "'$T/bin3/tmux' list-panes -a -F '#{pane_id}' | grep -qx '$ha_pane'"
    expect "tmux close: the other server closes its own agent" env PATH="$T/bin3:$PATH" bash "$A" close "$hc"
    expect "tmux close: the other server's pane is gone then" bash -c "! '$T/bin3/tmux' list-panes -a -F '#{pane_id}' | grep -qx '$ha_pane'"
    "$T/bin3/tmux" kill-server 2>/dev/null || true
    "$T/bin2/tmux" kill-server 2>/dev/null || true
    tmux kill-server || true
else
    echo "skipped: tmux cases, tmux is not installed"
fi
rb="$(BOARD_OWNER=acme BOARD_OWNER_KIND=orgs BOARD_NUMBER=7 REX_SESSION=s RUN_TICKETS_TOOL=rex bash "$A" start impl TK-12 52 docs/x implementer)"
expect "rex start: the board settings go to the pane" grep -q 'CLAUDE_CODE_AUTO_COMPACT_WINDOW=200000 BOARD_OWNER=acme BOARD_OWNER_KIND=orgs BOARD_NUMBER=7$' "$T/rex/calls"
expect "rex start: no board setting, none passed" bash -c "[ \"\$(grep -c 'BOARD_' '$T/rex/calls')\" = 1 ]"
env REX_SESSION=s bash "$A" close "$rb" >/dev/null 2>&1 || true
echo "failures: $fails"
[ "$fails" -eq 0 ]

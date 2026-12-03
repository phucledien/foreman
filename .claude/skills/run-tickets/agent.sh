#!/bin/bash
# agent.sh - start one loop agent, or message one that is waiting, in whatever terminal
# tool the developer runs.
#
#   agent.sh tool
#       prints the tool it will use: rex, tmux or plain.
#   agent.sh start <role> <id> <issue> <branch> <prompt-name> [--beside <handle>]
#       role is impl or review. Renders prompts/<prompt-name>.md and starts Claude
#       (model RUN_TICKETS_MODEL, default claude-opus-5-5) in the branch's worktree.
#       Prints a handle for the agent. With --beside the agent opens next to that one.
#   agent.sh tell <handle> <message>
#       gives <message> to a waiting agent. Nothing is sent, and it exits 1, while the
#       agent works or shows a dialog; it exits 3 when the agent is gone.
#   agent.sh busy <handle>
#       exit 0 while the agent is working or shows a dialog, 1 when it waits for a
#       message, 3 when it is gone (its pane closed, or no such session).
#   agent.sh close <handle>
#       ends the agent: in rex it closes the agent's pane, and its tab when no pane is
#       left there; in tmux it kills the pane; in plain mode it stops the background
#       session if one runs. Exit 0 when the agent is gone afterwards, also when it was
#       gone already; exit 1, with nothing closed, for a handle agent.sh did not start
#       (it keeps a list of the handles it printed).
#   agent.sh --help
#
# The tool is RUN_TICKETS_TOOL when set, else found from the environment:
#   rex    REX_SESSION is set. A tab per agent ("<id> <role>"), --beside is a split.
#   tmux   TMUX is set. A window per agent, --beside is a split of that pane.
#   plain  anything else, any terminal or none. No panes: the agent runs headless
#          (claude -p) in the background, its output goes to a log file, and tell
#          resumes its session. Follow it with: tail -f <log> (the path is printed).
# Another multiplexer (herdr, orca, zellij) works as plain today. To give it panes, add
# a case to open_agent, tell_agent, agent_busy and close_agent below: open a pane running
# a command in a directory, type text plus Return into it, read its screen, and close it.
#
# Placeholders in a prompt: {{ID}} {{ISSUE}} {{BRANCH}} {{SIM}} {{DEVICE}} {{REFS}},
# from RUN_TICKETS_SIM, RUN_TICKETS_DEVICE and RUN_TICKETS_REFS; an empty one renders
# as "none". RUN_TICKETS_NOTE, when set, is added at the end of the prompt: use it to
# tell an agent that takes over mid-loop where the loop stands. RUN_TICKETS_FLAGS holds
# extra claude flags (the owner's permission choice), split on spaces, so no flag value
# may hold a space. RUN_TICKETS_CLAUDE names the claude binary (the test uses it).
# Rendered prompts, logs, pid files and the list of started handles are kept in
# ${TMPDIR:-/tmp}/run-tickets/.
# A pane agent counts as waiting only when its screen shows the input prompt and no
# dialog, so a message is never typed into a permission question.
# Exit 0 ok, 1 not sent, not busy or not closed, 2 usage, 3 the agent is gone.
set -euo pipefail
usage() { sed -n '2,45p' "$0" | sed 's/^# \{0,1\}//'; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$(git -C "$here" rev-parse --path-format=absolute --git-common-dir)/.." && pwd)"
out="${TMPDIR:-/tmp}/run-tickets"
claude_bin="${RUN_TICKETS_CLAUDE:-claude}"
model="${RUN_TICKETS_MODEL:-claude-opus-5-5}"

tool="${RUN_TICKETS_TOOL:-}"
if [ -z "$tool" ]; then
    if [ -n "${REX_SESSION:-}" ] && command -v rex >/dev/null 2>&1; then
        tool=rex
    elif [ -n "${TMUX:-}" ] && command -v tmux >/dev/null 2>&1; then
        tool=tmux
    else
        tool=plain
    fi
fi
case "$tool" in rex | tmux | plain) ;; *) echo "agent: unknown tool \"$tool\" (rex, tmux or plain)" >&2; exit 2 ;; esac

first_block() { python3 -I -c 'import json,sys; print(json.load(sys.stdin)["block_ids"][0])'; }

open_agent() { # open_agent <label> <dir> <prompt file> <beside or empty>
    local label=$1 dir=$2 prompt=$3 beside=$4 sid pane
    # shellcheck disable=SC2016
    local runner='exec "$1" --model "$2" $4 -n "$5" "$(cat "$3")"'
    case "$tool" in
    rex)
        if [ -n "$beside" ]; then
            rex split -s "$REX_SESSION" -b "${beside#rex:}" --split=right --label "$label" --focus=false -c "$dir" --keep-open --json \
                -- bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" | first_block | sed 's/^/rex:/'
        else
            rex window new -s "$REX_SESSION" "$label" -c "$dir" --keep-open --focus=false --json \
                -- bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" | first_block | sed 's/^/rex:/'
        fi
        ;;
    tmux)
        if [ -n "$beside" ]; then
            pane="$(tmux split-window -d -h -t "${beside#tmux:}" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label")"
        else
            pane="$(tmux new-window -d -n "$label" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label")"
        fi
        echo "tmux:$pane"
        ;;
    plain)
        sid="$(python3 -I -c 'import uuid; print(uuid.uuid4())')"
        # shellcheck disable=SC2086
        (cd "$dir" && exec nohup "$claude_bin" -p --model "$model" ${RUN_TICKETS_FLAGS:-} --session-id "$sid" -n "$label" "$(cat "$prompt")") \
            >"$out/$sid.log" 2>&1 </dev/null &
        save_pid "$sid" $!
        printf '%s\n' "$dir" >"$out/$sid.dir"
        echo "agent: $label runs headless, follow it with: tail -f $out/$sid.log" >&2
        echo "plain:$sid"
        ;;
    esac
}

save_pid() {
    printf '%s %s\n' "$2" "$(ps -o lstart= -p "$2" 2>/dev/null | sed 's/^ *//; s/ *$//')" >"$out/$1.pid"
}

screen_state() {
    local screen=$1 tail_lines
    tail_lines="$(printf '%s\n' "$screen" | grep -v '^[[:space:]]*$' | tail -12)"
    if printf '%s\n' "$tail_lines" | grep -q "esc to interrupt"; then return 0; fi
    if printf '%s\n' "$tail_lines" | grep -Eq '❯ [0-9]+\.|Esc to cancel|Do you want'; then return 0; fi
    if printf '%s\n' "$tail_lines" | grep -q '^❯'; then return 1; fi
    return 0
}

agent_busy() {
    local h=$1 pid started screen
    case "$h" in
    rex:*)
        screen="$(rex capture -s "$REX_SESSION" -b "${h#rex:}" --trim 2>/dev/null)" || return 3
        screen_state "$screen"
        ;;
    tmux:*)
        screen="$(tmux capture-pane -p -t "${h#tmux:}" 2>/dev/null)" || return 3
        screen_state "$screen"
        ;;
    plain:*)
        [ -f "$out/${h#plain:}.pid" ] || return 3
        read -r pid started <"$out/${h#plain:}.pid" || true
        [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ "$(ps -o lstart= -p "$pid" 2>/dev/null | sed 's/^ *//; s/ *$//')" = "$started" ]
        ;;
    *) echo "agent: unknown handle $h" >&2; exit 2 ;;
    esac
}

remember() {
    local h=$1 tag=-
    case "$h" in tmux:*) tag="$(tmux display-message -p -t "${h#tmux:}" '#{pid}' 2>/dev/null)" || tag=- ;; esac
    printf '%s %s\n' "$h" "${tag:--}" >>"$out/started"
}

started_tag() {
    [ -f "$out/started" ] && awk -v h="$1" '$1 == h { t = $2 } END { if (t == "") exit 1; print t }' "$out/started"
}

gone() {
    local rc=0
    agent_busy "$1" >/dev/null 2>&1 || rc=$?
    case "$1" in plain:*) [ "$rc" -ne 0 ] ;; *) [ "$rc" -eq 3 ] ;; esac
}

close_agent() {
    local h=$1 tag win left pid started
    case "$h" in rex:* | tmux:* | plain:*) ;; *) echo "agent: unknown handle $h" >&2; exit 2 ;; esac
    gone "$h" && return 0
    tag="$(started_tag "$h")" || { echo "agent: $h was not started by agent.sh, nothing closed" >&2; return 1; }
    case "$h" in
    rex:*)
        win="$(rex block inspect -s "$REX_SESSION" "${h#rex:}" --json 2>/dev/null | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["block"]["window_id"])' 2>/dev/null)" || win=""
        rex block close -s "$REX_SESSION" "${h#rex:}" >/dev/null 2>&1 || true
        if [ -n "$win" ] && left="$(rex block ls -s "$REX_SESSION" -w "$win" -q 2>/dev/null)" && [ -z "$left" ]; then
            rex window close -s "$REX_SESSION" "$win" >/dev/null 2>&1 || true
        fi
        ;;
    tmux:*)
        [ "$(tmux display-message -p -t "${h#tmux:}" '#{pid}' 2>/dev/null)" = "$tag" ] || return 0
        tmux kill-pane -t "${h#tmux:}" 2>/dev/null || true
        ;;
    plain:*)
        read -r pid started <"$out/${h#plain:}.pid" || true
        kill "$pid" 2>/dev/null || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do gone "$h" && break; sleep 0.2; done
        gone "$h" || kill -9 "$pid" 2>/dev/null || true
        ;;
    esac
    for _ in 1 2 3 4 5 6 7 8 9 10; do gone "$h" && return 0; sleep 0.2; done
    echo "agent: $h is still there after close" >&2
    return 1
}

tell_agent() { # tell_agent <handle> <message>
    local h=$1 msg=$2 sid dir
    case "$h" in
    rex:*)
        rex send -s "$REX_SESSION" -b "${h#rex:}" "$msg"
        rex send-key -s "$REX_SESSION" -b "${h#rex:}" enter
        ;;
    tmux:*)
        tmux send-keys -t "${h#tmux:}" -l -- "$msg"
        tmux send-keys -t "${h#tmux:}" Enter
        ;;
    plain:*)
        sid="${h#plain:}"
        dir="$(cat "$out/$sid.dir")"
        # shellcheck disable=SC2086
        (cd "$dir" && exec nohup "$claude_bin" -p --model "$model" ${RUN_TICKETS_FLAGS:-} --resume "$sid" "$msg") \
            >>"$out/$sid.log" 2>&1 </dev/null &
        save_pid "$sid" $!
        ;;
    esac
}

case "${1:-}" in
-h | --help) usage ;;
tool) echo "$tool" ;;
start)
    [ $# -ge 6 ] || { usage >&2; exit 2; }
    role=$2 id=$3 issue=$4 branch=$5 prompt=$6 beside=""
    if [ "${7:-}" = "--beside" ]; then
        beside="${8:-}"
        [ -n "$beside" ] || { echo "agent: --beside needs a handle" >&2; exit 2; }
    fi
    src="$here/prompts/$prompt.md"
    [ -f "$src" ] || { echo "agent: no prompt $src" >&2; exit 2; }
    wt="$root/.claude/worktrees/${branch#*/}"
    [ -d "$wt" ] || { echo "agent: no worktree $wt (git worktree add it first)" >&2; exit 2; }
    mkdir -p "$out"
    rendered="$out/$id-$role.md"
    ID="$id" ISSUE="$issue" BRANCH="$branch" NOTE="${RUN_TICKETS_NOTE:-}" SIM="${RUN_TICKETS_SIM:-}" DEVICE="${RUN_TICKETS_DEVICE:-}" REFS="${RUN_TICKETS_REFS:-}" \
        python3 -I -c '
import os, sys
s = open(sys.argv[1]).read()
for k in ("ID", "ISSUE", "BRANCH", "SIM", "DEVICE", "REFS"):
    s = s.replace("{{%s}}" % k, os.environ.get(k) or "none")
if os.environ.get("NOTE"):
    s += "\nYou are taking over from an agent that is gone. " + os.environ["NOTE"] + "\n"
open(sys.argv[2], "w").write(s)' "$src" "$rendered"
    handle="$(open_agent "$id $role" "$wt" "$rendered" "$beside")"
    [ -n "$handle" ] || exit 1
    remember "$handle"
    echo "$handle"
    ;;
busy)
    [ $# -eq 2 ] || { usage >&2; exit 2; }
    rc=0
    agent_busy "$2" || rc=$?
    exit "$rc"
    ;;
close)
    [ $# -eq 2 ] || { usage >&2; exit 2; }
    close_agent "$2"
    ;;
tell)
    [ $# -eq 3 ] || { usage >&2; exit 2; }
    rc=0
    agent_busy "$2" || rc=$?
    if [ "$rc" -eq 0 ]; then
        echo "agent: the agent is busy or shows a dialog, nothing sent" >&2
        exit 1
    fi
    if [ "$rc" -eq 3 ]; then
        echo "agent: the agent is gone, nothing sent; start a new one with RUN_TICKETS_NOTE" >&2
        exit 3
    fi
    tell_agent "$2" "$3"
    ;;
*) usage >&2; exit 2 ;;
esac

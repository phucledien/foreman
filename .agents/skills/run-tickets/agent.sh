#!/bin/bash
# agent.sh - start one loop agent, or message one that is waiting, in whatever terminal
# tool the developer runs.
#
#   agent.sh tool
#       prints the tool it will use: rex, tmux or plain.
#   agent.sh start <role> <id> <issue> <branch> <prompt-name> [--beside <handle>]
#       role is impl or review. Renders prompts/<prompt-name>.md and starts the agent
#       in the branch's worktree, on the harness (claude, codex or opencode) and the
#       model that agents.toml names for the role (agents.py; the file lists the
#       environment names that override it for one run).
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
# A codex or opencode agent always runs headless (codex exec, opencode run), its
# events as JSON lines in the log, and tell resumes the session whose id the first of
# those lines gave. Its handle is plain whatever the tool. In rex or tmux it also gets
# a labelled tab or pane that tails the log, so it shows the agent working and
# --beside opens the reviewer beside it. That tab takes no typing: a message goes
# through tell's resume, not the keyboard. Close ends the background run and its tab.
# Another multiplexer (herdr, orca, zellij) works as plain today. To give it panes, add
# a case to open_agent, tell_agent, agent_busy and close_agent below: open a pane running
# a command in a directory, type text plus Return into it, read its screen, and close it.
#
# Placeholders in a prompt: {{ID}} {{ISSUE}} {{BRANCH}} {{SIM}} {{DEVICE}} {{REFS}},
# from RUN_TICKETS_SIM, RUN_TICKETS_DEVICE and RUN_TICKETS_REFS; an empty one renders
# as "none". RUN_TICKETS_NOTE, when set, is added at the end of the prompt: use it to
# tell an agent that takes over mid-loop where the loop stands. RUN_TICKETS_FLAGS holds
# extra claude flags (the owner's permission choice), split on spaces, so no flag value
# may hold a space. RUN_TICKETS_CODEX_FLAGS and RUN_TICKETS_OPENCODE_FLAGS do the same
# for codex and opencode, on the start and on the resume, so give codex only what
# "codex exec resume" also takes (-c key=value, not -s). RUN_TICKETS_CLAUDE,
# RUN_TICKETS_CODEX and RUN_TICKETS_OPENCODE name the binaries (the test uses them).
# BOARD_OWNER, BOARD_OWNER_KIND and BOARD_NUMBER, when set, go to a Claude agent in a
# tab or a pane too, which does not inherit this script's environment.
# Two limits keep a Claude agent's token use down. Its advisor is off, because each
# advisor call sends the whole session again at the full input price and the reviewer
# is the second opinion here. Its context is summarized once it passes 200000 tokens
# (the least is 100000), because every call reads the whole context again. agents.toml
# holds both ([harness.claude]); RUN_TICKETS_ADVISOR=1 and RUN_TICKETS_COMPACT_AT
# (a count, or "off") change them for one run.
# Rendered prompts, logs, pid files and the list of started handles are kept in
# ${TMPDIR:-/tmp}/run-tickets/.
# A pane agent counts as waiting only when its screen shows the input prompt and no
# dialog, so a message is never typed into a permission question.
# Exit 0 ok, 1 not sent, not busy or not closed, 2 usage, 3 the agent is gone.
set -euo pipefail
usage() { sed -n '2,60p' "$0" | sed 's/^# \{0,1\}//'; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$(git -C "$here" rev-parse --path-format=absolute --git-common-dir)/.." && pwd)"
out="${TMPDIR:-/tmp}/run-tickets"
claude_bin="${RUN_TICKETS_CLAUDE:-claude}"
codex_bin="${RUN_TICKETS_CODEX:-codex}"
opencode_bin="${RUN_TICKETS_OPENCODE:-opencode}"
harness="" model="" claude_limits=""
settings() { # settings <role> [<prompt-name>]: sets harness, model and claude_limits
    local found advisor compact_at
    found="$(python3 -I "$here/agents.py" "$@")" || exit 2
    { read -r harness; read -r model; read -r advisor; read -r compact_at; } <<<"$found"
    [ "$model" != - ] || model=""
    claude_limits=""
    [ "$advisor" = 1 ] || claude_limits="CLAUDE_CODE_DISABLE_ADVISOR_TOOL=1"
    [ "$compact_at" = off ] || claude_limits="$claude_limits CLAUDE_CODE_AUTO_COMPACT_WINDOW=$compact_at"
    local name
    for name in BOARD_OWNER BOARD_OWNER_KIND BOARD_NUMBER; do
        [ -z "${!name:-}" ] || claude_limits="$claude_limits $name=${!name}"
    done
}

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

pane_of() { # pane_of <plain handle>: prints the pane it opened, if any
    [ -f "$out/${1#plain:}.pane" ] || return 0
    cat "$out/${1#plain:}.pane"
}

resolve_beside() { # resolve_beside <handle or empty>: prints a pane handle in this tool
    local h=$1 ref=""
    [ -n "$h" ] || return 0
    case "$h" in
    rex:* | tmux:*) ref=$h ;;
    plain:*) ref="$(pane_of "$h")" ;;
    esac
    case "$ref" in "$tool":*) printf '%s\n' "$ref" ;; esac
}

open_view() { # open_view <label> <dir> <log> <beside pane or empty>: prints the pane handle
    local label=$1 dir=$2 log=$3 beside=$4 pane
    # shellcheck disable=SC2016
    local tailer='exec tail -f "$1"'
    case "$tool" in
    rex)
        if [ -n "$beside" ]; then
            rex split -s "$REX_SESSION" -b "${beside#rex:}" --split=right --label "$label" --focus=false -c "$dir" --json \
                -- bash -c "$tailer" _ "$log" | first_block | sed 's/^/rex:/'
        else
            rex window new -s "$REX_SESSION" "$label" -c "$dir" --focus=false --json \
                -- bash -c "$tailer" _ "$log" | first_block | sed 's/^/rex:/'
        fi
        ;;
    tmux)
        if [ -n "$beside" ]; then
            pane="$(tmux split-window -d -h -t "${beside#tmux:}" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$tailer" _ "$log")"
        else
            pane="$(tmux new-window -d -n "$label" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$tailer" _ "$log")"
        fi
        echo "tmux:$pane"
        ;;
    esac
}

run_headless() { # run_headless <key> <session or empty> <text> <label>: becomes the harness
    local key=$1 session=$2 text=$3 label=$4 pick=""
    [ -z "$model" ] || pick="-m $model"
    cd "$(cat "$out/$key.dir")"
    # shellcheck disable=SC2086
    case "$harness:${session:+resume}" in
    claude:) exec nohup env $claude_limits "$claude_bin" -p --model "$model" ${RUN_TICKETS_FLAGS:-} --session-id "$key" -n "$label" "$text" ;;
    claude:resume) exec nohup env $claude_limits "$claude_bin" -p --model "$model" ${RUN_TICKETS_FLAGS:-} --resume "$session" "$text" ;;
    codex:) exec nohup "$codex_bin" exec --json $pick ${RUN_TICKETS_CODEX_FLAGS:-} "$text" ;;
    codex:resume) exec nohup "$codex_bin" exec resume --json $pick ${RUN_TICKETS_CODEX_FLAGS:-} "$session" "$text" ;;
    opencode:) exec nohup "$opencode_bin" run --format json $pick ${RUN_TICKETS_OPENCODE_FLAGS:-} --title "$label" "$text" ;;
    opencode:resume) exec nohup "$opencode_bin" run --format json $pick ${RUN_TICKETS_OPENCODE_FLAGS:-} -s "$session" "$text" ;;
    esac
}

session_of() { # session_of <key>: the harness's own id of the session, exit 1 when its log has none
    case "$harness" in
    claude) echo "$1" ;;
    *)
        python3 -I -c '
import json, sys
for line in open(sys.argv[1], errors="replace"):
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if isinstance(event, dict) and isinstance(event.get(sys.argv[2]), str):
        print(event[sys.argv[2]])
        sys.exit(0)
sys.exit(1)' "$out/$1.log" "$([ "$harness" = codex ] && echo thread_id || echo sessionID)"
        ;;
    esac
}

open_headless() { # open_headless <label> <dir> <prompt file> <beside pane or empty>
    local label=$1 dir=$2 prompt=$3 beside=$4 key pane
    key="$(python3 -I -c 'import uuid; print(uuid.uuid4())')"
    printf '%s\n' "$dir" >"$out/$key.dir"
    printf '%s\n' "$model" >"$out/$key.model"
    printf '%s\n' "$harness" >"$out/$key.harness"
    : >"$out/$key.log"
    (run_headless "$key" "" "$(cat "$prompt")" "$label") >"$out/$key.log" 2>&1 </dev/null &
    save_pid "$key" $!
    if [ "$tool" != plain ]; then
        pane="$(open_view "$label" "$dir" "$out/$key.log" "$beside")"
        [ -z "$pane" ] || printf '%s\n' "$pane" >"$out/$key.pane"
    fi
    echo "agent: $label runs headless on $harness, follow it with: tail -f $out/$key.log" >&2
    echo "plain:$key"
}

open_agent() { # open_agent <label> <dir> <prompt file> <beside handle or empty>
    local label=$1 dir=$2 prompt=$3 beside=$4 mode=$tool
    beside="$(resolve_beside "$beside")"
    if [ "$harness" != claude ]; then
        open_headless "$label" "$dir" "$prompt" "$beside"
        return
    fi
    case "$beside" in "$mode":*) ;; *) beside="" ;; esac
    # shellcheck disable=SC2016
    local runner='exec env $6 "$1" --model "$2" $4 -n "$5" "$(cat "$3")"'
    case "$mode" in
    rex)
        if [ -n "$beside" ]; then
            rex split -s "$REX_SESSION" -b "${beside#rex:}" --split=right --label "$label" --focus=false -c "$dir" --keep-open --json \
                -- bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" "$claude_limits" | first_block | sed 's/^/rex:/'
        else
            rex window new -s "$REX_SESSION" "$label" -c "$dir" --keep-open --focus=false --json \
                -- bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" "$claude_limits" | first_block | sed 's/^/rex:/'
        fi
        ;;
    tmux)
        if [ -n "$beside" ]; then
            pane="$(tmux split-window -d -h -t "${beside#tmux:}" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" "$claude_limits")"
        else
            pane="$(tmux new-window -d -n "$label" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" "$claude_limits")"
        fi
        echo "tmux:$pane"
        ;;
    plain)
        open_headless "$label" "$dir" "$prompt" ""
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

close_pane() { # close_pane <pane handle>: closes a pane, and its tab when it was the last
    local p=$1 win left
    case "$p" in
    rex:*)
        win="$(rex block inspect -s "${REX_SESSION:-}" "${p#rex:}" --json 2>/dev/null | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["block"]["window_id"])' 2>/dev/null)" || win=""
        rex block close -s "${REX_SESSION:-}" "${p#rex:}" >/dev/null 2>&1 || true
        if [ -n "$win" ] && left="$(rex block ls -s "${REX_SESSION:-}" -w "$win" -q 2>/dev/null)" && [ -z "$left" ]; then
            rex window close -s "${REX_SESSION:-}" "$win" >/dev/null 2>&1 || true
        fi
        ;;
    tmux:*)
        tmux kill-pane -t "${p#tmux:}" 2>/dev/null || true
        ;;
    esac
}

close_pane_of() { # close_pane_of <plain handle>: closes the pane it opened, if any
    local pane
    pane="$(pane_of "$1")"
    [ -n "$pane" ] || return 0
    close_pane "$pane"
    rm -f "$out/${1#plain:}.pane"
}

close_agent() {
    local h=$1 tag pid started
    case "$h" in rex:* | tmux:* | plain:*) ;; *) echo "agent: unknown handle $h" >&2; exit 2 ;; esac
    if gone "$h"; then
        close_pane_of "$h"
        return 0
    fi
    tag="$(started_tag "$h")" || { echo "agent: $h was not started by agent.sh, nothing closed" >&2; return 1; }
    case "$h" in
    rex:*)
        close_pane "$h"
        ;;
    tmux:*)
        [ "$(tmux display-message -p -t "${h#tmux:}" '#{pid}' 2>/dev/null)" = "$tag" ] || return 0
        tmux kill-pane -t "${h#tmux:}" 2>/dev/null || true
        ;;
    plain:*)
        read -r pid started <"$out/${h#plain:}.pid" || true
        close_pane_of "$h"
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
    local h=$1 msg=$2 key session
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
        key="${h#plain:}"
        settings orchestrator
        if [ -f "$out/$key.harness" ]; then
            harness="$(cat "$out/$key.harness")"
            model="$(cat "$out/$key.model")"
        else
            harness=claude
            model="${RUN_TICKETS_MODEL:-claude-opus-5-5}"
        fi
        session="$(session_of "$key")" || {
            echo "agent: the $harness agent never gave a session id (its start failed, see $out/$key.log), nothing sent; start a new one with RUN_TICKETS_NOTE" >&2
            exit 3
        }
        (run_headless "$key" "$session" "$msg" "") >>"$out/$key.log" 2>&1 </dev/null &
        save_pid "$key" $!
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
    settings "$role" "$prompt"
    case "$harness" in codex) bin=$codex_bin ;; opencode) bin=$opencode_bin ;; *) bin=$claude_bin ;; esac
    command -v "$bin" >/dev/null 2>&1 || { echo "agent: $harness is not installed (no \"$bin\" on the PATH)" >&2; exit 2; }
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

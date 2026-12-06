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
#       Prints a handle for the agent. With --beside the agent opens next to that one;
#       a --beside pane that is gone or on another tmux server fails the start.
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
#       (it keeps a list of the handles it printed); exit 1, with the record kept, when
#       its pane could not be looked up or closed, so close can be run again.
#   agent.sh --help
#
# The tool is RUN_TICKETS_TOOL when set, else found from the environment:
#   rex    REX_SESSION is set. A tab per agent ("<id> <role>"), --beside is a split.
#   tmux   TMUX is set. A window per agent, --beside is a split of that pane.
#          A tmux handle is resolved on the current tmux server, so several tmux
#          servers with reused pane ids are not supported yet.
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

tmux_pane_ok() { [[ $1 =~ ^%[0-9]+$ ]]; }

tmux_server_pid() { tmux display-message -p '#{pid}' 2>/dev/null; }

tmux_server_socket() { tmux display-message -p '#{socket_path}' 2>/dev/null; }

tmux_gone_msg() {
    case "$1" in *"No such file or directory"* | *"Connection refused"* | *"no server running"*) return 0 ;; esac
    return 1
}

tmux_panes_at() {
    local res
    if res="$(tmux -S "$1" list-panes -a -F '#{pane_id}' 2>&1)"; then
        printf '%s\n' "$res"
        return 0
    fi
    tmux_gone_msg "$res"
}

tmux_record() {
    local cur
    [ -f "$out/started" ] || return 1
    cur="$(tmux_server_pid || true)"
    awk -v h="$1" -v cur="$cur" '$1 == h { last = $2 " " (NF >= 3 ? $3 : "-"); if (cur != "" && $2 == cur) mine = last } END { if (mine != "") print mine; else if (last != "") print last; else exit 1 }' "$out/started"
}

tmux_at() {
    local h=$1 rec pid sock
    shift
    if ! rec="$(tmux_record "$h")"; then
        tmux "$@"
        return
    fi
    read -r pid sock <<<"$rec"
    if [ "$sock" = - ]; then
        [ "$pid" = - ] || [ "$(tmux_server_pid)" = "$pid" ] || return 1
        tmux "$@"
        return
    fi
    [ "$(tmux -S "$sock" display-message -p '#{pid}' 2>/dev/null)" = "$pid" ] || return 1
    tmux -S "$sock" "$@"
}

label_tmux_pane() {
    tmux select-pane -t "$1" -T "$2" 2>/dev/null || true
    tmux set-option -w -t "$1" pane-border-status top 2>/dev/null || true
    tmux set-option -w -t "$1" pane-border-format ' #{?pane_title,#{pane_title},#{window_name}} ' 2>/dev/null || true
}

pane_of() {
    [ -f "$out/${1#plain:}.pane" ] || return 0
    cat "$out/${1#plain:}.pane"
}

resolve_beside() {
    local h=$1 ref="" spid sock pane
    [ -n "$h" ] || return 0
    case "$h" in
    rex:*) ref=$h ;;
    tmux:*) ref=$h ;;
    plain:*) ref="$(pane_of "$h")" ;;
    esac
    [ -n "$ref" ] || return 0
    case "$tool:$ref" in
    rex:rex:*)
        printf '%s\n' "$ref"
        ;;
    tmux:tmux:*)
        case "$ref" in
        *'|'*)
            IFS='|' read -r spid sock pane <<< "${ref#tmux:}"
            if [ "$spid" != "$(tmux_server_pid)" ] || [ "$sock" != "$(tmux_server_socket)" ]; then
                echo "agent: the pane to sit beside is on another tmux server" >&2
                return 1
            fi
            ;;
        *) pane="${ref#tmux:}" ;;
        esac
        if ! tmux_pane_ok "$pane" || ! tmux list-panes -a -F '#{pane_id}' 2>/dev/null | grep -qx "$pane"; then
            echo "agent: the pane to sit beside is gone" >&2
            return 1
        fi
        printf 'tmux:%s\n' "$pane"
        ;;
    esac
}

open_view() {
    local label=$1 dir=$2 log=$3 beside=$4 pane="" ref=""
    # shellcheck disable=SC2016
    local tailer='exec tail -f "$1"'
    case "$tool" in
    rex)
        if [ -n "$beside" ]; then
            ref="$(rex split -s "$REX_SESSION" -b "${beside#rex:}" --split=right --label "$label" --focus=false -c "$dir" --json \
                -- bash -c "$tailer" _ "$log" | first_block | sed 's/^/rex:/')" || ref=""
        else
            ref="$(rex window new -s "$REX_SESSION" "$label" -c "$dir" --focus=false --json \
                -- bash -c "$tailer" _ "$log" | first_block | sed 's/^/rex:/')" || ref=""
        fi
        case "$ref" in
        rex:block:*) printf '%s\n' "$ref" ;;
        *)
            echo "agent: rex did not open a view for $label" >&2
            return 1
            ;;
        esac
        ;;
    tmux)
        if [ -n "$beside" ]; then
            pane="$(tmux split-window -d -h -t "${beside#tmux:}" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$tailer" _ "$log")" || pane=""
        else
            pane="$(tmux new-window -d -n "$label" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$tailer" _ "$log")" || pane=""
        fi
        if ! tmux_pane_ok "$pane"; then
            echo "agent: tmux did not open a view for $label" >&2
            return 1
        fi
        [ -z "$beside" ] || label_tmux_pane "$pane" "$label"
        printf 'tmux:%s|%s|%s\n' "$(tmux_server_pid)" "$(tmux_server_socket)" "$pane"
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

open_headless() {
    local label=$1 dir=$2 prompt=$3 beside=$4 key pane="" pid
    key="$(python3 -I -c 'import uuid; print(uuid.uuid4())')"
    printf '%s\n' "$dir" >"$out/$key.dir"
    printf '%s\n' "$model" >"$out/$key.model"
    printf '%s\n' "$harness" >"$out/$key.harness"
    : >"$out/$key.log"
    (run_headless "$key" "" "$(cat "$prompt")" "$label") >"$out/$key.log" 2>&1 </dev/null &
    save_pid "$key" $!
    if [ "$tool" != plain ]; then
        if ! pane="$(open_view "$label" "$dir" "$out/$key.log" "$beside")"; then
            read -r pid _ <"$out/$key.pid" || true
            if [ -n "$pid" ]; then
                kill "$pid" 2>/dev/null || true
                for _ in 1 2 3 4 5 6 7 8 9 10; do
                    kill -0 "$pid" 2>/dev/null || break
                    sleep 0.1
                done
                kill -9 "$pid" 2>/dev/null || true
            fi
            rm -f "$out/$key.pid" "$out/$key.pane"
            echo "agent: no $tool view for $label; the run was stopped" >&2
            return 1
        fi
        printf '%s\n' "$pane" >"$out/$key.pane"
    fi
    echo "agent: $label runs headless on $harness, follow it with: tail -f $out/$key.log" >&2
    echo "plain:$key"
}

open_agent() {
    local label=$1 dir=$2 prompt=$3 beside=$4 mode=$tool pane="" ref=""
    beside="$(resolve_beside "$beside")" || return 1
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
            ref="$(rex split -s "$REX_SESSION" -b "${beside#rex:}" --split=right --label "$label" --focus=false -c "$dir" --keep-open --json \
                -- bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" "$claude_limits" | first_block | sed 's/^/rex:/')" || ref=""
        else
            ref="$(rex window new -s "$REX_SESSION" "$label" -c "$dir" --keep-open --focus=false --json \
                -- bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" "$claude_limits" | first_block | sed 's/^/rex:/')" || ref=""
        fi
        case "$ref" in
        rex:block:*) printf '%s\n' "$ref" ;;
        *)
            echo "agent: rex did not open a pane for $label" >&2
            return 1
            ;;
        esac
        ;;
    tmux)
        if [ -n "$beside" ]; then
            pane="$(tmux split-window -d -h -t "${beside#tmux:}" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" "$claude_limits")" || pane=""
        else
            pane="$(tmux new-window -d -n "$label" -c "$dir" -P -F '#{pane_id}' \
                bash -c "$runner" run "$claude_bin" "$model" "$prompt" "${RUN_TICKETS_FLAGS:-}" "$label" "$claude_limits")" || pane=""
        fi
        if ! tmux_pane_ok "$pane"; then
            echo "agent: tmux did not open a pane for $label" >&2
            return 1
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
        tmux_pane_ok "${h#tmux:}" || {
            echo "agent: no pane id in $h" >&2
            exit 2
        }
        screen="$(tmux_at "$h" capture-pane -p -t "${h#tmux:}" 2>/dev/null)" || return 3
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
    local h=$1 tag=- sock=-
    case "$h" in
    tmux:*)
        tag="$(tmux_server_pid)" || tag=-
        sock="$(tmux_server_socket)" || sock=-
        ;;
    esac
    printf '%s %s %s\n' "$h" "${tag:--}" "${sock:--}" >>"$out/started"
}

started_field() {
    [ -f "$out/started" ] && awk -v h="$1" -v n="$2" '$1 == h { v = (n <= NF ? $n : ""); found = 1 } END { if (!found) exit 1; print v }' "$out/started"
}

gone() {
    local rc=0
    agent_busy "$1" >/dev/null 2>&1 || rc=$?
    case "$1" in plain:*) [ "$rc" -ne 0 ] ;; *) [ "$rc" -eq 3 ] ;; esac
}

close_pane() {
    local p=$1 pid sock pane win left info spid panes
    case "$p" in
    rex:*)
        if ! info="$(rex block inspect -s "${REX_SESSION:-}" "${p#rex:}" --json 2>&1)"; then
            case "$info" in *"not found"*) return 0 ;; esac
            echo "agent: rex could not look up ${p#rex:}, nothing closed; run close again" >&2
            return 1
        fi
        win="$(printf '%s\n' "$info" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["block"]["window_id"])' 2>/dev/null)" || win=""
        if [ -z "$win" ]; then
            echo "agent: rex gave no window for ${p#rex:}, nothing closed; run close again" >&2
            return 1
        fi
        rex block close -s "${REX_SESSION:-}" "${p#rex:}" >/dev/null 2>&1 || {
            echo "agent: rex did not close ${p#rex:}" >&2
            return 1
        }
        if [ -n "$win" ] && left="$(rex block ls -s "${REX_SESSION:-}" -w "$win" -q 2>/dev/null)" && [ -z "$left" ]; then
            rex window close -s "${REX_SESSION:-}" "$win" >/dev/null 2>&1 || true
        fi
        ;;
    tmux:*)
        case "$p" in
        *'|'*) IFS='|' read -r pid sock pane <<< "${p#tmux:}" ;;
        *)
            echo "agent: $p has no tmux server record, not closing it" >&2
            return 1
            ;;
        esac
        if ! tmux_pane_ok "$pane"; then
            echo "agent: $p has no pane id, not closing anything" >&2
            return 1
        fi
        [ -n "$sock" ] && [ "$sock" != - ] || {
            echo "agent: $p has no tmux socket, not closing it" >&2
            return 1
        }
        if ! spid="$(tmux -S "$sock" display-message -p '#{pid}' 2>&1)"; then
            tmux_gone_msg "$spid" && return 0
            echo "agent: could not reach the tmux server at $sock, nothing closed; run close again" >&2
            return 1
        fi
        if [ "$spid" != "$pid" ]; then
            echo "agent: the tmux server for $pane changed, not closing it" >&2
            return 1
        fi
        if ! panes="$(tmux_panes_at "$sock")"; then
            echo "agent: could not list the panes at $sock, nothing closed; run close again" >&2
            return 1
        fi
        printf '%s\n' "$panes" | grep -qx "$pane" || return 0
        tmux -S "$sock" kill-pane -t "$pane" 2>/dev/null || true
        if ! panes="$(tmux_panes_at "$sock")"; then
            echo "agent: could not check that $pane closed; run close again" >&2
            return 1
        fi
        if printf '%s\n' "$panes" | grep -qx "$pane"; then
            echo "agent: tmux did not close $pane" >&2
            return 1
        fi
        ;;
    esac
}

close_pane_of() {
    local pane
    pane="$(pane_of "$1")"
    [ -n "$pane" ] || return 0
    close_pane "$pane" || return 1
    rm -f "$out/${1#plain:}.pane"
}

close_agent() {
    local h=$1 tag pid started sock rec
    case "$h" in rex:* | tmux:* | plain:*) ;; *) echo "agent: unknown handle $h" >&2; exit 2 ;; esac
    if [ "${h#tmux:}" != "$h" ]; then
        tmux_pane_ok "${h#tmux:}" || {
            echo "agent: no pane id in $h, nothing closed" >&2
            exit 2
        }
        if rec="$(tmux_record "$h")"; then
            read -r tag sock <<<"$rec"
            [ "$sock" != - ] || sock="$(tmux_server_socket)"
            if [ -z "$sock" ]; then
                gone "$h" && return 0
                echo "agent: no tmux server to close $h on" >&2
                return 1
            fi
            close_pane "tmux:$tag|$sock|${h#tmux:}" || return 1
            for _ in 1 2 3 4 5 6 7 8 9 10; do gone "$h" && return 0; sleep 0.2; done
            echo "agent: $h is still there after close" >&2
            return 1
        fi
        gone "$h" && return 0
        echo "agent: $h was not started by agent.sh, nothing closed" >&2
        return 1
    fi
    if gone "$h"; then
        close_pane_of "$h" || return 1
        return 0
    fi
    tag="$(started_field "$h" 2)" || { echo "agent: $h was not started by agent.sh, nothing closed" >&2; return 1; }
    case "$h" in
    rex:*)
        close_pane "$h" || return 1
        ;;
    plain:*)
        read -r pid started <"$out/${h#plain:}.pid" || true
        close_pane_of "$h" || return 1
        kill "$pid" 2>/dev/null || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do gone "$h" && break; sleep 0.2; done
        gone "$h" || kill -9 "$pid" 2>/dev/null || true
        ;;
    esac
    for _ in 1 2 3 4 5 6 7 8 9 10; do gone "$h" && return 0; sleep 0.2; done
    echo "agent: $h is still there after close" >&2
    return 1
}

tell_agent() {
    local h=$1 msg=$2 key session
    case "$h" in
    rex:*)
        rex send -s "$REX_SESSION" -b "${h#rex:}" "$msg"
        rex send-key -s "$REX_SESSION" -b "${h#rex:}" enter
        ;;
    tmux:*)
        tmux_at "$h" send-keys -t "${h#tmux:}" -l -- "$msg"
        tmux_at "$h" send-keys -t "${h#tmux:}" Enter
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

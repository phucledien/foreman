#!/bin/bash
# agent-guard.sh - Claude Code PreToolUse hook for the Bash tool. It stops four
# wrong actions at the moment they happen and says what to do instead.
#
#   1. a bare `gh pr merge`, or a `gh api` call to a PR's merge endpoint
#                                     -> merge with: bash scripts/pr-merge.sh --wait <number>
#   2. `git push` that targets main   -> push a branch and open a PR
#   3. `git commit` while on main     -> create a branch first
#   4. `git push` to pr-evidence or evidence/...
#                                     -> evidence goes in the PR, not on a side branch
#
# Wired in .claude/settings.json. Claude Code sends the hook JSON on stdin
# (tool_input.command, cwd) and treats exit 2 as "block", with stderr shown to
# the agent. Exit 0 allows. Any other failure also allows, so a broken guard
# never traps a session.
#
# JSON is read with jq when present, else python3, else the command is allowed
# with a one-line note on stderr. Nothing else is needed: no network, and no git
# call unless the command contains `git commit` or `git push`.
#
# Limits: this is text matching on the command line, not a shell parser. It
# splits on && || ; | and newlines outside quotes, skips heredoc bodies, and
# judges the first word of each part, so `echo "gh pr merge"` and `rg 'git push'`
# pass. It also looks inside `bash -c` and `eval`. It cannot see a command built
# from variables or a script that runs git itself. CI (`pr-shape`) is the second
# line; a check on the PR catches what a text match misses.
# The guard reads command text, not behavior, so a gh alias or a script that merges is a
# known limit: CI plus scripts/pr-merge.sh are the real stop.
set -o pipefail

input="$(cat)"

cmd="" cwd=""
parsed=""
if command -v jq >/dev/null 2>&1; then
    parsed="$(printf '%s' "$input" | jq -r '(.cwd // ""), (.tool_input.command // "")' 2>/dev/null)" || {
        echo "agent-guard: could not read the hook input, allowing" >&2
        exit 0
    }
elif command -v python3 >/dev/null 2>&1; then
    parsed="$(printf '%s' "$input" | python3 -c 'import json,sys
d = json.load(sys.stdin)
print(d.get("cwd") or "")
print((d.get("tool_input") or {}).get("command") or "")' 2>/dev/null)" || {
        echo "agent-guard: could not read the hook input, allowing" >&2
        exit 0
    }
else
    echo "agent-guard: neither jq nor python3 is installed, so the guard is off" >&2
    exit 0
fi
case "$parsed" in
*"
"*)
    cwd="${parsed%%
*}"
    cmd="${parsed#*
}"
    ;;
esac
[ -n "$cmd" ] || exit 0

# Fast path: most commands never mention gh, git or a shell string.
case "$cmd" in
*gh* | *git* | *" -c"* | *eval*) ;;
*) exit 0 ;;
esac

eff_dir="${cwd:-$PWD}"
branch_override=""
branch_prev=""
depth=0

block() { # block <rule> <fix>
    printf 'agent-guard: %s\nFix: %s\n' "$1" "$2" >&2
    exit 2
}

# One part per line; separators inside quotes become control characters, so a
# quoted `;` or `&&` does not split. Heredoc bodies are dropped.
split_parts() {
    awk '
    BEGIN { inq = ""; hd = "" }
    function flush() { if (seg ~ /[^ \t]/) print seg; seg = "" }
    {
        if (hd != "") {
            t = $0
            gsub(/^[ \t]+|[ \t]+$/, "", t)
            if (t == hd) hd = ""
            next
        }
        line = $0
        n = length(line)
        pending = ""
        for (i = 1; i <= n; i++) {
            c = substr(line, i, 1)
            if (inq != "") {
                if (c == inq) { inq = ""; seg = seg c }
                else if (inq == "\"" && c == "\\") { seg = seg c substr(line, i + 1, 1); i++ }
                else if (c == ";") seg = seg "\001"
                else if (c == "&") seg = seg "\002"
                else if (c == "|") seg = seg "\003"
                else seg = seg c
                continue
            }
            if (c == "\\") { seg = seg c substr(line, i + 1, 1); i++; continue }
            if (c == "\"" || c == "\047") { inq = c; seg = seg c; continue }
            if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t]/)) break
            if (c == ";" || c == "&" || c == "|") { flush(); continue }
            if (c == "<" && substr(line, i, 2) == "<<" && substr(line, i, 3) != "<<<") {
                j = i + 2
                if (substr(line, j, 1) == "-") j++
                while (substr(line, j, 1) == " ") j++
                q = substr(line, j, 1)
                if (q == "\"" || q == "\047") j++
                w = ""
                while (j <= n && substr(line, j, 1) ~ /[A-Za-z0-9_]/) { w = w substr(line, j, 1); j++ }
                if (w != "") pending = w
                seg = seg "<<"
                i++
                continue
            }
            seg = seg c
        }
        if (inq != "") seg = seg "\004"
        else flush()
        if (pending != "") hd = pending
    }
    END { flush() }'
}

branch_of() { # branch_of <dir>
    if [ -n "$branch_override" ]; then
        printf '%s' "$branch_override"
        return
    fi
    git -C "$1" symbolic-ref --short -q HEAD 2>/dev/null || true
}

resolve_dir() { # resolve_dir <path>: relative to the current effective dir
    local d="$1"
    case "$d" in
    "~"*) d="$HOME${d#\~}" ;;
    esac
    case "$d" in
    /*) printf '%s' "$d" ;;
    *) printf '%s/%s' "$eff_dir" "$d" ;;
    esac
}

check_git() { # check_git <words...>, the words after `git`
    local dir="$eff_dir" sub="" i=0
    local -a w=("$@")
    while [ "$i" -lt "${#w[@]}" ]; do
        case "${w[$i]}" in
        -C)
            dir="$(resolve_dir "${w[$((i + 1))]:-.}")"
            i=$((i + 2))
            ;;
        -c)
            i=$((i + 2))
            ;;
        -*) i=$((i + 1)) ;;
        *)
            sub="${w[$i]}"
            i=$((i + 1))
            break
            ;;
        esac
    done
    local -a rest=("${w[@]:$i}")

    case "$sub" in
    switch | checkout)
        # A branch change earlier in the same command decides the later parts.
        # `git checkout <tree> -- <paths>` restores files and switches nothing, but only
        # when a path follows the `--` and no flag creates a branch (-b, -B, --orphan).
        local target="" prev="" a seen_dd=0 paths_after=0 creates=0
        for a in "${rest[@]}"; do
            if [ "$seen_dd" -eq 1 ]; then
                paths_after=1
                continue
            fi
            case "$a" in
            --) seen_dd=1 ;;
            -b | -B | --orphan) creates=1 ;;
            esac
        done
        if [ "$sub" = "checkout" ] && [ "$paths_after" -eq 1 ] && [ "$creates" -eq 0 ]; then
            return 0
        fi
        for a in "${rest[@]}"; do
            [ "$a" != "--" ] || break
            case "$prev" in
            -c | -b | -B | -C | --create | --orphan)
                target="$a"
                break
                ;;
            esac
            case "$a" in
            -) [ -n "$target" ] || target="-" ;;
            -*) ;;
            *) [ -n "$target" ] || target="$a" ;;
            esac
            prev="$a"
        done
        # Track the branch we came from, so `switch -` can swap back. With nothing
        # tracked yet, `-` drops the override and the real branch is read again.
        if [ "$target" = "-" ]; then
            if [ -n "$branch_prev" ]; then
                local swap="$branch_override"
                branch_override="$branch_prev"
                branch_prev="$swap"
            else
                branch_override=""
            fi
        elif [ -n "$target" ]; then
            branch_prev="$(branch_of "$dir")"
            branch_override="$target"
        fi
        ;;
    commit)
        local b
        b="$(branch_of "$dir")"
        if [ "$b" = "main" ]; then
            block "you are on main, and nothing commits to main directly." \
                "git switch -c <type>/<slug>   (your changes come with you), then commit again"
        fi
        ;;
    push)
        local a skip=0 dry=0 tags=0 remote_seen=0
        local -a refs=()
        for a in "${rest[@]}"; do
            if [ "$skip" -eq 1 ]; then
                skip=0
                continue
            fi
            case "$a" in
            -n | --dry-run) dry=1 ;;
            --tags) tags=1 ;;
            -o | --push-option | --repo | --receive-pack | --exec) skip=1 ;;
            -*) ;;
            *)
                if [ "$remote_seen" -eq 0 ]; then
                    remote_seen=1
                else
                    refs+=("$a")
                fi
                ;;
            esac
        done
        [ "$dry" -eq 0 ] || return 0
        local b
        b="$(branch_of "$dir")"
        local msg="a push to main skips review, and nothing lands on main except through a PR."
        local fix="git switch -c <type>/<slug>; git push -u origin <type>/<slug>; gh pr create   (open a PR from a branch)"
        local evmsg="evidence does not go on a side branch (pr-evidence or evidence/...)."
        local evfix="commit it in the PR itself: screens go under docs/verification/<slug>/ and the PR body links them by the head sha (https://github.com/<owner>/<repo>/blob/<head sha>/docs/verification/<slug>/<file>.png?raw=true); command output is trimmed into the proof file"
        if [ "${#refs[@]}" -eq 0 ]; then
            if [ "$tags" -eq 0 ] && [ "$b" = "main" ]; then block "$msg" "$fix"; fi
            case "$b" in
            pr-evidence | evidence/*) block "$evmsg" "$evfix" ;;
            esac
            return 0
        fi
        local r dst
        for r in "${refs[@]}"; do
            r="${r#+}"
            case "$r" in
            *:*) dst="${r#*:}" ;;
            *) dst="$r" ;;
            esac
            dst="${dst#refs/heads/}"
            if [ "$dst" = "main" ]; then block "$msg" "$fix"; fi
            if [ "$dst" = "HEAD" ] && [ "$b" = "main" ]; then block "$msg" "$fix"; fi
            case "$dst" in
            pr-evidence | evidence/*) block "$evmsg" "$evfix" ;;
            HEAD)
                case "$b" in
                pr-evidence | evidence/*) block "$evmsg" "$evfix" ;;
                esac
                ;;
            esac
        done
        ;;
    esac
    return 0
}

check_segment() { # check_segment <one part>
    local seg="$1" word i=0
    local -a w=()
    # shellcheck disable=SC2162
    read -a w <<<"$seg" || true
    local n="${#w[@]}"
    local -a c=()
    for ((i = 0; i < n; i++)); do
        word="${w[$i]//\"/}"
        c+=("${word//\'/}")
    done

    i=0
    while [ "$i" -lt "$n" ]; do
        word="${c[$i]#(}"
        case "$word" in
        "" | sudo | env | command | exec | nohup | time | if | then | else | do | while | until | '!' | '{') i=$((i + 1)) ;;
        [A-Za-z_]*=*) i=$((i + 1)) ;;
        *) break ;;
        esac
    done
    [ "$i" -lt "$n" ] || return 0
    local first="${c[$i]#(}"
    first="${first##*/}"
    local -a args=("${c[@]:$((i + 1))}")

    case "$first" in
    cd | pushd)
        case "${args[0]:-}" in
        "" | - | *'$'*) ;;
        *) eff_dir="$(resolve_dir "${args[0]}")" ;;
        esac
        ;;
    gh)
        # Fail closed: `pr` followed by `merge` anywhere in a gh command blocks it, even
        # inside a --body or --title string (a known false positive: put the text in a
        # file and use --body-file). Flags and the value of -R/--repo between the two
        # words are skipped, so `gh pr -R o/r merge 5` is still caught.
        local j=0 k m="${#args[@]}" a first_word="" lc
        while [ "$j" -lt "$m" ]; do
            if [ "${args[$j]}" = "pr" ]; then
                k=$((j + 1))
                while [ "$k" -lt "$m" ]; do
                    case "${args[$k]}" in
                    -R | --repo) k=$((k + 2)) ;;
                    -*) k=$((k + 1)) ;;
                    *) break ;;
                    esac
                done
                if [ "${args[$k]:-}" = "merge" ]; then
                    block "a bare gh pr merge skips the merge guard (checks, conflicts, one-way doors)." \
                        "bash scripts/pr-merge.sh --wait <number>"
                fi
            fi
            if [ -z "$first_word" ]; then
                case "${args[$j]}" in
                -*) ;;
                *) first_word="${args[$j]}" ;;
                esac
            fi
            j=$((j + 1))
        done
        # The same merge through the API: the REST merge endpoint, or a GraphQL merge,
        # auto-merge or merge-queue mutation (matched in any case).
        if [ "$first_word" = "api" ]; then
            lc="$(printf '%s' "${args[*]}" | tr '[:upper:]' '[:lower:]')"
            case "$lc" in
            *pulls/[0-9]*/merge* | *mergepullrequest* | *enablepullrequestautomerge* | *enqueuepullrequest*)
                block "a gh api call that merges, auto-merges or queues a pull request skips the merge guard (checks, conflicts, one-way doors)." \
                    "bash scripts/pr-merge.sh --wait <number>"
                ;;
            esac
        fi
        ;;
    git)
        check_git "${args[@]+"${args[@]}"}"
        ;;
    bash | sh | zsh | dash | ksh | eval)
        [ "$depth" -lt 3 ] || return 0
        local k=0 m="${#args[@]}" found=0
        if [ "$first" = "eval" ]; then
            found=1
        else
            while [ "$k" -lt "$m" ]; do
                case "${args[$k]}" in
                -c | -[a-z]*c)
                    found=1
                    k=$((k + 1))
                    break
                    ;;
                esac
                k=$((k + 1))
            done
        fi
        if [ "$found" -eq 1 ]; then
            local payload="${args[*]:$k}"
            payload="$(printf '%s' "$payload" | tr '\001\002\003\004' ';&|\n')"
            depth=$((depth + 1))
            check_command "$payload"
            depth=$((depth - 1))
        fi
        ;;
    esac
    return 0
}

check_command() { # check_command <command string>
    local line
    while IFS= read -r line; do
        check_segment "$line"
    done <<EOF
$(printf '%s\n' "$1" | split_parts)
EOF
    return 0
}

check_command "$cmd"
exit 0

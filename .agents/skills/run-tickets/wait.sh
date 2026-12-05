#!/bin/bash
# wait.sh - block until a branch's review state changes.
#
#   wait.sh <branch> <state it has now> [issue]
#
# Polls state.sh every RUN_TICKETS_POLL_SECS (default 60) and exits 0 printing the new
# state lines once the first line differs from <state it has now>. Exits 1 after
# RUN_TICKETS_WAIT_SECS (default 10800) with "timeout", and 3 with the error once
# state.sh has failed 5 times in a row (gh signed out, no network). Run it in the
# background, one per branch.
set -euo pipefail
[ $# -ge 2 ] || { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
start=$SECONDS
bad=0
err="$(mktemp "${TMPDIR:-/tmp}/run-tickets-wait.XXXXXX")"
while [ $((SECONDS - start)) -lt "${RUN_TICKETS_WAIT_SECS:-10800}" ]; do
    if now="$(bash "$here/state.sh" "$1" ${3:+"$3"} 2>"$err")"; then
        bad=0
        if [ "$(printf '%s\n' "$now" | head -1)" != "$2" ]; then
            printf '%s %s\n' "$1" "$now"
            exit 0
        fi
    else
        bad=$((bad + 1))
        if [ "$bad" -ge 5 ]; then
            echo "$1 state.sh keeps failing: $(cat "$err")"
            exit 3
        fi
    fi
    sleep "${RUN_TICKETS_POLL_SECS:-60}"
done
echo "$1 timeout: still $2"
exit 1

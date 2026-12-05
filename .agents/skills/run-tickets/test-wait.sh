#!/bin/bash
# test-wait.sh - wait.sh against a stub state.sh that reads its answer from a file.
# No network.
#
#   bash .agents/skills/run-tickets/test-wait.sh
#
# Exit 0 when every case passes.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/run-tickets-wait-test.XXXXXX")"
fails=0
expect() {
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then echo "PASS  $label"; else echo "FAIL  $label"; fails=$((fails + 1)); fi
}
cp "$src/wait.sh" "$T/wait.sh"
cat > "$T/state.sh" <<STUB
#!/bin/bash
echo "\$*" >> "$T/args"
if [ -f "$T/noise" ]; then echo "warning: a new gh release is out" >&2; fi
if [ -f "$T/fail" ]; then echo "state: gh could not read the PR" >&2; exit 3; fi
cat "$T/answer"
STUB
export RUN_TICKETS_POLL_SECS=0.2 TMPDIR="$T"

printf 'review 1\npr 7\n' > "$T/answer"
(sleep 0.7 && printf 'respond 1\npr 7\n' > "$T/answer") &
rc=0
out="$(bash "$T/wait.sh" docs/x "review 1" 41)" || rc=$?
expect "the state changes: exit 0 with the branch and the new state" bash -c "[ $rc -eq 0 ] && [ '$(printf '%s' "$out" | head -1)' = 'docs/x respond 1' ]"
expect "the issue is passed on to state.sh" grep -qx "docs/x 41" "$T/args"

touch "$T/noise"
printf 'review 1\npr 7\n' > "$T/answer"
rc=0
out="$(RUN_TICKETS_WAIT_SECS=1 bash "$T/wait.sh" docs/x "review 1")" || rc=$?
expect "a warning on stderr is no state change: it times out, exit 1" bash -c "[ $rc -eq 1 ] && [ '$out' = 'docs/x timeout: still review 1' ]"
rm -f "$T/noise"

touch "$T/fail"
rc=0
out="$(bash "$T/wait.sh" docs/x "review 1")" || rc=$?
expect "state.sh failing 5 times in a row: exit 3 with its error" bash -c "[ $rc -eq 3 ] && printf '%s' '$out' | grep -q 'keeps failing: state: gh could not read the PR'"
rm -f "$T/fail"

touch "$T/fail"
(sleep 0.5 && rm -f "$T/fail" && printf 'resolved 1\npr 7\n' > "$T/answer") &
rc=0
out="$(bash "$T/wait.sh" docs/x "review 1")" || rc=$?
expect "a failure that passes is forgiven: exit 0 on the next change" bash -c "[ $rc -eq 0 ] && [ '$(printf '%s' "$out" | head -1)' = 'docs/x resolved 1' ]"
rc=0
bash "$T/wait.sh" docs/x >/dev/null 2>&1 || rc=$?
expect "no state given: exit 2" [ "$rc" -eq 2 ]
echo "failures: $fails"
[ "$fails" -eq 0 ]

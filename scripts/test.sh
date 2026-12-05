#!/bin/bash
# test.sh - build and test the project the way CI does. Here that is the terminal
# app's tests and every script test. In a copy of the kit, replace the body of
# run_tests with your own build and test commands.
#
#   scripts/test.sh
#   scripts/test.sh --help
#
# scripts/check.sh --all runs it, and scripts/pr-merge.sh runs that on a PR head before
# a merge while CI is deferred, so it must exit 0 only when the project builds and
# every test passes. Print summary lines, not full logs, and keep build output out of
# the repo (under ${TMPDIR:-/tmp}) so parallel worktrees do not share it.
# Exit 0 green, the failing step's code otherwise, 2 bad usage.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

case "${1-}" in
-h | --help)
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
"") ;;
*)
    echo "test: unknown option $1 (use --help)" >&2
    exit 2
    ;;
esac

run_tests() {
    local failed=0 t
    cargo test --quiet --manifest-path apps/foreman/Cargo.toml || failed=1
    for t in scripts/test-*.sh .agents/skills/run-tickets/test-*.sh; do
        if bash "$t" >/dev/null 2>&1; then echo "ok   $t"; else echo "FAIL $t"; failed=1; fi
    done
    return "$failed"
}

run_tests

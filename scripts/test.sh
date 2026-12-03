#!/bin/bash
# test.sh - build and test the project the way CI does. This is the starting stub:
# replace the body of run_tests with your own build and test commands.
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
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
"") ;;
*)
    echo "test: unknown option $1 (use --help)" >&2
    exit 2
    ;;
esac

run_tests() {
    echo "test: no project tests yet (edit scripts/test.sh)"
    return 0
}

run_tests

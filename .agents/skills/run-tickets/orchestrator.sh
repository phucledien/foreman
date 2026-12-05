#!/bin/bash
# orchestrator.sh - start the orchestrator session on the model agents.toml names for it.
#
#   bash .agents/skills/run-tickets/orchestrator.sh [claude arguments]
#   bash .agents/skills/run-tickets/orchestrator.sh --help
#
# Run it from the main checkout, in the terminal the loop's tabs should open in. It
# reads [roles.orchestrator] (agents.py) and replaces itself with Claude Code on that
# model; every other argument goes to claude as it is. Only the claude harness can be
# the orchestrator: it needs the run-tickets skill, a background task for the driver
# and a watch on its log. RUN_TICKETS_CLAUDE names the claude binary (the test uses it).
# Exit 2 for another harness or a config that cannot be read.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
case "${1:-}" in -h | --help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
settings="$(python3 -I "$here/agents.py" orchestrator)" || exit 2
{ read -r harness; read -r model; } <<<"$settings"
if [ "$harness" != claude ]; then
    echo "orchestrator: the orchestrator runs on claude, not \"$harness\"" >&2
    exit 2
fi
exec "${RUN_TICKETS_CLAUDE:-claude}" --model "$model" "$@"

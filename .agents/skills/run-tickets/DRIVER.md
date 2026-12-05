# While the loop driver runs

Read with `SKILL.md`, section "The driver". Run every command from the main checkout.

## Waiting

- Let the driver poll GitHub and check the agents. While the driver and its watcher are healthy, wait for an alert, the driver's exit, or a message from the owner. A turn of yours that checks the same state loads your whole context again and learns nothing new.
- Follow the log from your own session, so the owner's lines reach you without anyone asking. With the Monitor tool, each matching line arrives as an event:

  ```sh
  tail -n 0 -F "${RUN_TICKETS_STATE_DIR:-$TMPDIR/ticket-loop}/loop.log" | grep --line-buffered -E '^[0-9:]+ (OWNER MERGE|NEED HUMAN|STALL) '
  ```

  After starting the watcher, read the current run's log once for owner decisions that are already waiting.
- Handle `OWNER MERGE` and `NEED HUMAN` as the skill says (section 5). For `STALL`, follow `RECOVERY.md` and read only that ticket's log lines. When the driver ends with anything but `LOOP DONE`, follow "The driver has stopped" there.
- When the owner asks for status, read `loop-handles.json` and the latest lines of `loop.log` once. If they cannot answer a question about a branch, ask `state.sh` about that branch. Give one update and go back to waiting.
- When the driver ends, read its last log lines for alerts you have not reported, then stop the watcher and send the digest.

## Without Monitor

Run this as a background task. Set `last_line` to the number of lines of `loop.log` you have already dealt with (0 for an empty log). When you join a run in progress, look for waiting owner decisions before you choose that number. The task ends on the first new alert and prints its line number. After handling that alert, run it again with the printed number, so an alert written while you handled the first one is not missed.

```bash
bash -s -- "${RUN_TICKETS_STATE_DIR:-$TMPDIR/ticket-loop}/loop.log" "$last_line" <<'BASH'
exec 3< <(exec tail -n +1 -F "$1")
follower=$!
trap 'kill "$follower" 2>/dev/null; wait "$follower" 2>/dev/null' EXIT
awk -v last="$2" 'NR > last && /^[0-9:]+ (OWNER MERGE|NEED HUMAN|STALL) / { print NR ":" $0; exit }' <&3
BASH
```

The exit trap stops `tail`, so the task ends, and you are told, even when the log goes quiet.

## Between batches

After `LOOP DONE`, send the digest (section 5). Start the next batch from a fresh conversation: the board, the PR comments and the driver's saved state hold everything a new session needs, and a long conversation is read again on every turn. If the owner keeps using this conversation, suggest `/compact Keep open owner decisions, ticket and PR numbers, and next actions. Drop routine status checks and raw logs.` after the digest. Finish handling an alert before a handoff.

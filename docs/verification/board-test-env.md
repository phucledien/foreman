# The board test ignores the caller's board settings

Machine: macOS 27.0.

`scripts/test-board.sh` ran `scripts/board.sh` against its fakes under whatever `BOARD_*` names the caller's shell exported. With the owner's `loop.env` exported (`BOARD_OWNER`, `BOARD_OWNER_KIND`, `BOARD_NUMBER`), the cache file names and the owner lookup no longer matched the fakes and 10 checks failed, so `pr-merge.sh` refused every code PR. The test now unsets every exported `BOARD_*` name before it sets its own.

| Check | How | Result |
|---|---|---|
| The board test passes with the caller's board settings set | `BOARD_OWNER=someone BOARD_OWNER_KIND=users BOARD_NUMBER=4 bash scripts/test-board.sh` | pass: exit 0, `failures: 0` (exit 1, `failures: 10` before the change) |
| The board test passes with no board setting set | `bash scripts/test-board.sh` | pass: exit 0, `failures: 0` |
| The whole check passes with the same settings set | `BOARD_OWNER=someone BOARD_OWNER_KIND=users BOARD_NUMBER=4 bash scripts/check.sh --all` | pass: exit 0, `check: 0 failed`, every script test ok, `scripts/test.sh` 16 passed |
| Negative control: the clearing removed | `negctl.sh`, the loop matches `NOT_BOARD_*`, same settings set | red as expected: exit 1, `failures: 10`; green again after the restore |

## Before the change

Command: BOARD_OWNER=someone BOARD_OWNER_KIND=users BOARD_NUMBER=4 bash scripts/test-board.sh
Exit: 1
Output (the FAIL lines and the last line):
```text
FAIL  set, cold cache: ids cached
FAIL  set, cold cache: item ids cached
FAIL  stale item id: says it looks again
FAIL  stale item id: rejected move, fresh read, lookup, move
FAIL  stale item id: first try used the stale id
FAIL  stale item id: cache refreshed
FAIL  stale option id: cache refreshed
FAIL  read cache: a read older than 60 s is not reused
FAIL  rate limit on the owner lookup: REST says the owner exists
FAIL  owner that does not exist: says so
failures: 10
```
Verdict: RED

## Green run

Command: BOARD_OWNER=someone BOARD_OWNER_KIND=users BOARD_NUMBER=4 bash scripts/test-board.sh
Exit: 0
Output:
```text
failures: 0
```
Verdict: GREEN

`bash scripts/test-board.sh` with no `BOARD_*` set also exits 0 with `failures: 0`.

## Negative control

Break: the clearing loop matches `NOT_BOARD_*` instead of `BOARD_*`, so nothing is cleared.

Command: BOARD_OWNER=someone BOARD_OWNER_KIND=users BOARD_NUMBER=4 bash scripts/test-board.sh
Exit: 1
Output:
```text
FAIL  rate limit on the owner lookup: REST says the owner exists
PASS  owner that does not exist: exit 3
PASS  owner that does not exist: one read, no retry
FAIL  owner that does not exist: says so
PASS  owner that does not exist: not called a rate limit
PASS  --help prints the whole header, to its last line
PASS  other failure: exit 3
PASS  other failure: one try
PASS  other failure: says why
PASS  BOARD_JSON run: no read cache
PASS  BOARD_JSON run: a cached item id is not used, exit 3
PASS  BOARD_JSON run: no gh call
PASS  promote, a draft item with no number: moved
PASS  promote, a draft item with no number: its own id
failures: 10
```
Verdict: RED, as expected

negctl restored the file with git checkout and the test went green again (exit 0).

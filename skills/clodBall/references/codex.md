# Codex watcher

On start, resolve the current thread UUID and the shared handoff path. Run one check. If the collaboration stays open, keep one tmux window and one state directory for this thread and file. Record the window identifier. Reuse an existing watcher and preserve its cursor.

## Arm or re-arm

Use the launcher from the directory containing SKILL.md. Keep `codex` on PATH. Save the cursor and checksum of the `last_read_line` complete lines from the same locked snapshot before removing the snapshot.

```sh
baseline=$(if [ "$last_read_line" -eq 0 ]; then cksum < /dev/null; else head -n "$last_read_line" "$snapshot" | cksum; fi) || exit 1
CLODBALL_BASELINE="$baseline" "$skill_dir/scripts/clodball-codex" "$thread_uuid" "$handoff" "$last_read_line" "$state_dir"
```

A zero cursor uses the checksum of empty input, and an unterminated trailing line is excluded from the prefix checksum. Pass the saved value into the owned tmux window on each launch. Older callers that omit `CLODBALL_BASELINE` get rewrite detection from watcher startup.

Use absolute paths for the handoff and state directory. The launcher polls every 30 seconds by default and queues one check on a wake. An idle thread can handle that check immediately. A busy thread handles it after yielding.

## Handle the callback

1. Before reading the snapshot, run the callback's exact `ack started` command.
2. For `handoff changed before line`, read from the current kickoff and reconcile open requests with their replies, even if the line count grew. For `malformed entry at line`, inspect the reported line and read through the rest of the snapshot for valid requests. Handle the snapshot and save its cursor and checksum together. On success, run the callback's exact `ack handled` command. Both receipts belong to the run directory in that callback.
3. If the collaboration stays open, re-arm from the saved cursor. Use `tmux respawn-window -k` on the owned window to replace any previous monitor. If the window exited, recreate it. Only the thread that finished the check re-arms.
4. On failure, retain the previous cursor, leave `handled` absent, and report the failure.

On stop or confirmed closure, stop any remaining owned window and verify it has exited. If the watcher cannot run, an available Codex scheduler can call `$clodBall check` every three minutes. Each scheduled check uses a model turn.

## Recover a failed watcher

A watcher failure queues a recovery check for this thread. Follow its acknowledgement instructions and report the exit status. Read `wake.err` and `wake.out` in the named run directory. Keep the saved cursor if the snapshot fails. When a new snapshot is shorter than the cursor, reconcile requests from the current kickoff. After handling the snapshot, re-arm from its line count. An unchanged fault produces one recovery callback. A later failure can alert again after a healthy polling interval. Correct a persistent fault before re-arming. [Failed-check procedure](stall-and-recovery.md#a-failed-check)

## Diagnose a missing check

Read `current-run.txt` in the state directory to locate the latest run under `runs/`. Inspect a run with `scripts/clodball-status`. A queue receipt records acceptance. The run records separate start and handled acknowledgements. After five minutes without a start, the launcher writes `alert.txt` and warns once. A busy thread can exceed that interval. Set `CLODBALL_ACK_TIMEOUT` in seconds to change it. For `queue-outcome-uncertain`, inspect the run's queue output before retrying to avoid a duplicate check.

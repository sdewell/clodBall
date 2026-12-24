# Codex watcher

Use one persistent launcher per thread and handoff. It keeps the same tmux
window through successive checks. Routine callbacks need no tmux commands.
A manual `$clodBall check` starts no launcher.

## Start or upgrade

Resolve the current thread UUID and the absolute handoff and state paths.
Keep the state directory private, writable from the thread and unique to
this thread and handoff. Check the recorded window and run before starting
anything. Keep an existing persistent launcher. For an older four-argument
launcher, finish its pending check with its original acknowledgement commands
and switch to persistent mode at the next launch. Never overlap launchers.

Run the initial check. Keep the complete line count and checksum from the
same locked snapshot as described in [the skill](../SKILL.md#the-watcher).
If the collaboration stays open, start the launcher once. For example,
with a dedicated session name in `session` and `codex` on PATH, run

```sh
mkdir -p "$state_dir" || exit 1
window=$(tmux new-session -d -P -F '#{window_id}' -s "$session" -n handoff \
  env "PATH=$PATH" "CODEX_HOME=${CODEX_HOME:-$HOME/.codex}" \
  "CLODBALL_ACK_TIMEOUT=${CLODBALL_ACK_TIMEOUT:-300}" \
  "CLODBALL_STALL_MINUTES=${CLODBALL_STALL_MINUTES:-25}" \
  "CLODBALL_BASELINE=$baseline" \
  "$skill_dir/scripts/clodball-codex" --persistent \
  "$thread_uuid" "$handoff" "$last_read_line" "$state_dir") || exit 1
printf '%s\n' "$window" > "$state_dir/window.txt" || exit 1
```

Verify the window and the new run under `$state_dir/runs/`. Allow time for
startup before reading `current-run.txt`. The watcher
polls every 30 seconds by default. A queued check waits for an idle thread.

## Handle a callback

Use the exact launcher and run directory from this callback for every
acknowledgement. Never reuse a saved command from a previous check.
For a stale run, compare the path quoted in the original callback with
`$state_dir/current-run.txt`, two levels above the run directory. If they
match, retry with the quoted path and this check's values. Otherwise
keep any snapshot position and open requests for reconciliation. Check
the old completion and timestamp for prior success, then ignore the
superseded callback. Never transfer progress between runs.

1. Run the callback's `ack started` command before taking the snapshot.
2. Handle the locked snapshot and save its complete line count and checksum
   with your open requests. For a rewrite, reconcile from the current kickoff.
   For a malformed entry, inspect the reported line and continue through
   the remaining entries. Follow the [recovery procedure](stall-and-recovery.md).
   Use only complete lines. Exclude any unterminated tail.

   ```sh
   last_read_line=$(wc -l < "$snapshot" | tr -d '[:space:]')
   baseline=$(if [ "$last_read_line" -eq 0 ]; then cksum < /dev/null; else head -n "$last_read_line" "$snapshot" | cksum; fi) || exit 1
   ```

3. Choose one outcome. For success while collaboration continues, run

   ```sh
   "$skill_dir/scripts/clodball-codex" ack handled "$run_dir" "$last_read_line" "$baseline"
   ```

   Use the saved values even if another entry arrived during the check.
   The launcher starts the next watcher automatically. Do not respawn the
   window or start another launcher.

   For a failed check, report the failure and run
   `"$skill_dir/scripts/clodball-codex" ack failed "$run_dir"`.
   The launcher waits 30 seconds before retrying a failure or an unchanged
   position. After three consecutive checks without progress it records
   `retry-limit` and exits. Report the interruption, inspect the last
   snapshot and correct the cause before resuming.

   For a user stop, confirmed closure or expired window during a callback,
   run `"$skill_dir/scripts/clodball-codex" ack closed "$run_dir"`.
   Verify the launcher exited. For a stop outside a callback, stop only the
   verified owned window and confirm it exited. Report the stop.

If the launcher saved the receipt but exited, follow the resume procedure
below. For other errors, report the failure. Stop if you cannot verify
the run. Retry only after correcting the problem on the current run. A decision
in `completion.txt` takes effect only with its matching timestamp file
(`handled-at.txt`, `failed-at.txt` or `closed-at.txt`). A conflicting
decision cannot replace it.

## Resume after interruption

If an acknowledgement reports that the launcher exited, the receipt is
still saved. Check for a user stop, closure or a replacement launcher
before resuming. If a queued check is still pending,
finish that check first. For a handled run, `completion.txt` contains
`handled`, the line count and the checksum on separate lines. The launcher
copies the last two lines to `$state_dir/checkpoint.txt` before it watches
again. Use the latest verified position with the saved open requests.
If either is missing, follow the [lost cursor procedure](stall-and-recovery.md#a-lost-cursor).

## Recover a failed watcher

Follow the recovery callback's instructions. Check that its run still owns
the failure before acting. Ignore a superseded callback. Report the exit status and inspect `wake.err`
and `wake.out` in that run directory. Correct the fault before reporting
success. If the snapshot is shorter than the cursor, reconcile requests from
the current kickoff. An unchanged fault produces one recovery callback.
A later failure can alert again after a healthy polling interval.
If the launcher cannot run, an available Codex scheduler can call
`$clodBall check` every three minutes. Each scheduled check uses a model turn.

## Diagnose a missing check

Read `current-run.txt` in the state directory. Inspect the named run with
`scripts/clodball-status`. A queue receipt records acceptance. The run
records separate start and handled acknowledgements. After five minutes
without a start, the launcher writes `alert.txt` and warns once. Set
`CLODBALL_ACK_TIMEOUT` in seconds to change that interval. A busy thread
can exceed it. The launcher waits for completion without resending.
After five minutes waiting for completion it records a warning and keeps
waiting. For `queue-outcome-uncertain`, inspect the run's queue output.
A live owner can still receive the callback. Never resend an uncertain
check without first ruling out delivery.

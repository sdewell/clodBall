# Codex watcher

Use one persistent launcher per thread and handoff. It keeps the same tmux
window through successive checks. Routine callbacks need no tmux commands.
A manual `$clodBall check` starts no launcher.

## Start or upgrade

Resolve the current thread UUID and the absolute handoff and state paths.
Keep the state directory private, writable from the thread and unique to
this thread and handoff. Check the recorded window and run before starting
anything. Keep an existing persistent launcher unless upgrading it.
A running launcher keeps its original reminder logic even when new
callbacks use updated helpers. To upgrade it, finish the current check,
verify the checkpoint and wait for polling. Stop only the owned window,
verify exit and inspect the run named by `current-run.txt`. If it contains
`queue-requested-at.txt`, a callback may have arrived during shutdown.
Reconcile its receipts, later entries and external actions in one manual
locked check from the last verified position before restarting. Otherwise
restart from the verified checkpoint. Preserve open requests in both cases. For an older four-argument
launcher, finish its pending check with its original acknowledgement commands
and switch to persistent mode at the next launch. Never overlap launchers.

Run the initial check. Keep the complete line count and checksum from the
same locked snapshot as described in [the skill](../SKILL.md#the-watcher).
Start the launcher once, even if the last goal is closed. For example,
with a dedicated session name in `session` and `codex` on PATH, run

```sh
mkdir -p "$state_dir" || exit 1
window=$(tmux new-session -d -P -F '#{window_id}' -s "$session" -n handoff \
  env "PATH=$PATH" "CODEX_HOME=${CODEX_HOME:-$HOME/.codex}" \
  "CLODBALL_ACK_TIMEOUT=${CLODBALL_ACK_TIMEOUT:-300}" \
  "CLODBALL_STALL_MINUTES=${CLODBALL_STALL_MINUTES:-25}" \
  "CLODBALL_SNAPSHOT_TIMEOUT=${CLODBALL_SNAPSHOT_TIMEOUT:-30}" \
  "CLODBALL_BASELINE=$baseline" \
  "$skill_dir/scripts/clodball-codex" --persistent \
  "$thread_uuid" "$handoff" "$last_read_line" "$state_dir") || exit 1
printf '%s\n' "$window" > "$state_dir/window.txt" || exit 1
```

Verify the window and the new run under `$state_dir/runs/`. Allow time for
startup before reading `current-run.txt`. The watcher
polls every 30 seconds by default. A queued check waits for an idle thread.

## Handle a callback

Run the printed `begin` or `resume` command. The first claim takes a locked
snapshot and records the start. After context loss, use
`clodball-codex begin <state-dir>` for this thread and handoff.
An **Unfinished check** returns the same snapshot and completion commands,
including those of a resumed check. Compare it with all later entries,
including replacements and confirmed closure. Check background jobs and
verify external actions. Check first for a user stop or a passed window. Do only the
remaining work. Use Finish even if the work was already complete. Never
count later entries as part of this snapshot.

A **No pending check** result ends only this callback. Append nothing.
For a manual check in a thread with an unfinished callback, recover it
with `begin` first. Otherwise take a separate locked snapshot and leave
launcher state alone.

Read the snapshot at the printed path from the returned cursor. Follow
the returned wake instructions, including any recovery steps. Keep your
open requests. Use one command from the same result.

- **Finish** after handling the snapshot. The helper counts complete lines,
  computes their checksum, records progress and removes the snapshot. The
  launcher resumes automatically. A later append stays unread.
- **Failure** if the check fails. Report the cause. The launcher retries a
  failure or unchanged position after 30 seconds. Three consecutive checks
  without progress stop it at `retry-limit`.
- **Stop** only for a user stop or expired window. Verify exit and report the
  stop. Outside a callback stop only the verified owned window. A confirmed
  closure is not a stop: use Finish, so the launcher keeps watching.

Never substitute another run in a completion command. On an error inspect
`current-run.txt` and the original run's `completion.txt` and matching
timestamp. Keep open requests and any snapshot until you reconcile them.
If the launcher exited, check for a stop or replacement before using the
printed commands. Follow the resume procedure below. If a completion lacks its timestamp, repeating `begin` restores the receipt
from the saved decision. If a replacement snapshot fails, retry `resume`
or recover the original with `begin`. A failed initial snapshot
reports the wake instructions and records a failed check. Snapshot reads have a
[30-second limit](stall-and-recovery.md#slow-snapshot-reads). Reminder submissions allow 30 seconds by default. Set
`CLODBALL_REMINDER_TIMEOUT` in seconds to change the submission limit.

## Resume after interruption

If an acknowledgement reports that the launcher exited, the receipt is
still saved. Check for a user stop, a passed window or a replacement launcher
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
records separate start and handled acknowledgements. Status shows the
claimed snapshot and when each reminder was requested and accepted. After five minutes
without a start, the launcher writes `alert.txt` and warns once. Set
`CLODBALL_ACK_TIMEOUT` in seconds to change that interval. A busy thread
can exceed it. After that deadline, a rejected start for an older run
allows one reminder while the current check remains unstarted.

At `CLODBALL_STALL_MINUTES` (default 25 minutes from queue acceptance),
an unfinished check gets one final reminder, even if it started. A busy
thread may receive an extra turn. The printed `resume` command takes a
fresh snapshot from the last committed position and supersedes the old
completion commands. Reconcile replies and verify external actions before
continuing. If the evidence is ambiguous, ask the user before repeating
anything. A delayed resume for a completed or replaced run does nothing.
After that reminder the launcher waits for completion. Inspect the run
and check manually if the resumed turn also stops.

For `queue-outcome-uncertain`, inspect the run's queue output.
A live owner can still receive the callback. Never resend an uncertain
check without first ruling out delivery.

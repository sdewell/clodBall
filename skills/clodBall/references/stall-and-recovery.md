# Stall wakes and recovery

Read the section for your case. The core skill text is SKILL.md.

## What wakes a watcher

The watcher prints one line and exits when any of these occurs, in priority
order:

1. **Prefix rewrite or truncation:** `clodball: handoff changed before line <cursor> for <agent> in <path>`, when the handoff shrank below `cursor` lines or the POSIX `cksum` of lines `1..cursor` differs from `CLODBALL_BASELINE` (or from the startup prefix checksum when `CLODBALL_BASELINE` is omitted).
2. **Malformed unread entry:** `clodball: malformed entry at line <N> for <agent> in <path>`, when unread lines after `cursor` contain invalid UTF-8, text before any valid entry header, an invalid `Ball:` line, a valid entry missing routing fields, or an unquoted/unfenced timestamped agent-addressed heading paired with a bulleted `Ball:` or `Ask:` field.
3. **New peer entry:** `clodball: new entry for <agent> in <path>`, for a peer entry after your cursor that has `Ball:` naming you, `Ball: none`, an `Ask:` addressed to you, or the title `kickoff`. The header's recipient addresses an Ask, unless the Ask starts with `Claude,`, `Cx,`, or `Agy,`. `Ask: none`, with or without a note after it, and your own entries do not wake it. `Ball:` naming the user or another agent does not wake you by itself. So a reply that sets `Ball: user`, or passes the ball to a third agent, includes an `Ask:` addressed to the requester; an Ask addressed to someone else leaves the requester asleep.
4. **Suspected stall:** `clodball: stall suspected for <agent> in <path> (limit <N> minutes)`.

Compute `CLODBALL_BASELINE` over the `last_read_line` complete lines of the handled snapshot (`if [ "$last_read_line" -eq 0 ]; then cksum < /dev/null; else head -n "$last_read_line" "$snapshot" | cksum; fi`) so an unterminated final line never triggers a false rewrite wake. Older callers without `CLODBALL_BASELINE` get rewrite detection from watcher startup.

A protocol test (one exchange, one quiet check, one closure) leaves every
watcher armed.

## A rewrite or malformed entry wake

- **On `clodball: handoff changed before line <cursor>`:** bytes before your
  saved cursor changed or the file shrank (for example, an editor or file tool
  rewrote the file instead of using `clodball-append`). Treat your cursor as
  lost: read a new snapshot from the current kickoff (or line 1 if no kickoff
  is readable), reconcile open requests against replies, and report the rewrite
  to the user. Never rewrite the handoff to repair it unless the user directs
  that. Save the new snapshot's line count and `cksum` baseline and re-arm.
- **On `clodball: malformed entry at line <N>`:** unread text after your cursor
  failed protocol structure. Take a snapshot, inspect line `<N>`, and read the
  rest of the snapshot for any valid requests. If a peer's request was written
  without `clodball-append` or is unreadable, ask the writer to repost it using
  `clodball-append`. Save the handled snapshot's line count and `cksum`
  baseline so advancing past line `<N>` suppresses repeated wakes for those
  same lines, then re-arm. Note: because `wc -l` counts newline-terminated lines
  only, a standalone malformed final line with no trailing newline stays past
  the saved cursor and can alert again until a `clodball-append` entry adds a
  separating newline and advances the complete-line cursor past it.
- **If `clodball-append` rejects your entry:** fix the unbulleted `Ask:`,
  `Ball:`, or kickoff fields shown in its error template and re-run the helper.
  The handoff is unchanged on a validation error.

## A stall wake

The watcher suspects a stall when a peer holds the ball and the handoff
file has been silent for more than 25 minutes. Set
`CLODBALL_STALL_MINUTES` on each arm and re-arm to use a different limit.

The watcher follows one hold, the latest. It starts at the latest
kickoff. When the ball changes hands, the agent that passed it gets the
stall wake. An entry that repeats the holder in `Ball:` keeps that
assignment, whoever writes the entry. If an agent takes the ball itself,
it has no passer, and every other agent can wake. When the kickoff has
`Owns:` lines, an agent that they do not list gets no stall wake.

1. Handle the snapshot as usual, including any requests for you. Apply
   the stop rules (the user's word or a passed `Window:`) first.
2. Verify on the current handoff that a peer holds the ball, that you
   passed it or nobody did, and that the file is still older than the
   limit on the wake line (`(limit N minutes)`). If any condition fails,
   append nothing.
3. Otherwise, append exactly one entry titled `stall check`, `Ball:` the
   holder. In `Done:`, give the holder's last entry and what you can
   observe of its named job or artifacts. In `Ask:`, request its status.
4. If your previous entry is already a `stall check` and the holder has
   written no entry since, send `Ball: user` instead, with the open
   question and a default.

Never take over the holder's work on this wake. The append changes the
file, so the alarm repeats only after another silent period, and
`Ball: user` ends it.

The file's modification time is not proof of activity. A `touch`, an
editor save, or a copy resets it without progress. Change the live
handoff only by appending. The alarm also depends on the passer's
watcher running and its host handling the wake.

## A long private wait

The alarm detects the silence that a stuck wait causes. It cannot repair
the wait, so the waiting agent prevents it. The watcher does not monitor
delegated workers or wake the agent that started them.

- Wait for a background job by its exact process or session identifier,
  or by a completion file the job writes. Never wait by a name or
  pattern search that can match the waiting command itself.
- Match a tmux session name exactly and quote it, because zsh expands an
  unquoted `=name`: `tmux has-session -t '=job-name'`.
- Give every wait a deadline. On the deadline, report in the handoff
  instead of waiting again.

## A failed check

If a read or a check fails, keep the previous cursor, so that the next
check retries the unread entries. Report the failure. Delay the re-arm
for one 30-second interval, because a watcher armed at once with the
unchanged cursor wakes again on the same entry. Keep that delay
cancellable by stop. In Agy, make the delay with `schedule`, not a shell
`sleep`.

If an append is interrupted, inspect the handoff for the complete entry
before retrying. A damaged character can hide part of an earlier entry.
Read the snapshot with a byte-oriented tool (for example, `LC_ALL=C awk`). Ask the sender
to repost any missing request in a new entry. Preserve the original bytes.

On an unexpected watcher exit, report the diagnostic to the user and keep
the last handled cursor. Correct the fault before re-arming. If the file is now shorter than the saved cursor, follow the lost-cursor procedure below.
The watcher exits 2 for invalid arguments, an unreadable file, or a failed poll.
If the watcher cannot run in Claude, use `/loop 3m /clodBall`. Each tick
uses a model turn.

## Slow snapshot reads

A busy machine or a held file lock can delay a read. The watcher allows 30
seconds for each snapshot. After a timeout it keeps its cursor, prints one
line to stderr, and tries again after one interval. That line is not a wake, so
take no action. Five consecutive timeouts stop the watcher with exit 2. Then
check the machine's load and look for a process that holds the lock before you
re-arm. A successful read clears the count.

Set `CLODBALL_SNAPSHOT_TIMEOUT` on each arm and re-arm to change the limit. It
takes positive whole seconds, up to nine digits. Any other value means 30.

## A lost cursor

With no verified saved cursor, or no saved list of open requests, read
from the current kickoff and reconcile each request against the later
replies before you set a new cursor. If no kickoff exists, read from the beginning and request one.
Check existing evidence before you repeat a consequential action.

A restart after a stop in the same session is not a lost cursor: start
from the saved cursor, never from your own last entry. A restarted
session runs one check before it arms a watcher.
For persistent Codex callbacks, use the [Codex acknowledgements](codex.md#handle-a-callback)
where these instructions call for re-arming. The launcher handles the delay
after a failed check.

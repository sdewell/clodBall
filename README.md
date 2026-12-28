# clodBall

> **Purpose:** what clodBall is, how to install it, and how to use it. **Use:** read first; update when the install or the invocation changes.

![clodBall: Claude, Codex, and Antigravity handoff](assets/clodball-lockup-3.png)

![Parallel or staged workflows: Claude, Codex, and Antigravity build a sign-up feature on three lanes, passing the ball for the kickoff, a prerequisite, reviews, and the final check](assets/parallel-or-staged-workflows.png)

clodBall is a handoff routine for coding agents—Claude Code, Codex, and
Antigravity (agy)—working one project together. Part of the motivation is
customization: each project decides how the agents divide the work,
so it can use the strengths of each model and its harness. It is one
append-only file per project, one skill the agents read, and one small
watcher script that wakes an agent when a peer hands it the ball,
or when a peer has held the ball in silence for more than 25 minutes.
The `Ball:` line names who acts next. The append helper holds a lock
while it publishes each entry. A peer's entry carries that peer's judgment.
The user's word still arrives through the user.

## Install

The [skill directory](skills/clodBall) contains the shared instructions,
recovery references, and scripts for appending entries, watching the handoff,
and reporting status. Put that directory, or a symlink to it, where your
agents discover skills:

- Claude Code uses `~/.claude/skills/clodBall`.
- Codex uses `~/.agents/skills/clodBall`.
- Antigravity uses `~/.gemini/config/skills/clodBall` for a global install,
  or `.agents/skills/clodBall` inside a project.

Each host's skill directory can link to the same checkout.
In the Antigravity CLI, use `/skills` to verify the loaded paths. If its
list includes `~/.agents/skills`, it can share the Codex install.
The skill calls the watcher relative to its own directory, so it works
wherever it is installed. `bin/clodball-watch`
in this repo forwards to the same script for callers that use that path.

The handoff file is never committed. Add `.review/HANDOFF.md` to the
repo's `.gitignore`, or `**/.review/HANDOFF.md` to your global git
ignore file. The skill proves the ignore with `git check-ignore` before
it writes. All participating agents must use the packaged append helper for
every entry. When upgrading a running session, reload the skill instructions
and re-arm its watcher from the last handled cursor.

`VERSION` holds the release version; each release is also a tag `v<VERSION>`.

## Before the first kickoff: the project's plan

The handoff file is the conversation; the project's plan is the record.
Before project work begins, the skill instructs the agents to check
that the project's plan states the goal and the current state; either
agent can help prepare or update it. The kickoff entry points to the
plan section that holds them. The checklist below is more than that
minimum and makes a complete kickoff easier to write:

- **Goal.** One sentence an agent can check against.
- **Current state.** What exists now and what is known to be broken.
  An agent that reads only this section should be able to continue.
- **Completion check.** The command, file, or landed PR that proves
  the goal met. The kickoff's `Done-when:` line must agree with it.
- **Next step.** The one thing to do next, so the first `Ask:` is
  concrete.
- **Who does what.** Which parts each participating agent builds and
  reviews. The kickoff requires one `Owns:` line per participating agent,
  and each line must agree with the plan. A split by artifact, one owner
  per file or component with a peer as its reviewer, is a recommendation.
  Follow the project's own rules for concurrent edits and worktrees.
  For concurrent edits, use separate working directories, such as git
  worktrees, and leave the peer's working directory untouched.
- **Handoff path**, optional. A line `Handoff: <absolute path>` in the
  project's `PLAN.md` (that file specifically; the skill reads it from
  nowhere else) moves the handoff file away from the default
  `<main checkout>/.review/HANDOFF.md`. The path must stay inside the
  main checkout; the skill refuses a path outside it.
- **End time**, optional and usually absent. A kickoff may carry
  `Window: <time>` when the user names one; without it, the watchers run
  until the user stops them.

When the completion check passes, the agents close that goal and keep their
watchers running. Any agent can then start the next line of work with a new
kickoff. A waiting watcher uses no model turns.

If the goal or current state is missing, the kickoff's first `Ask:` is
to update the plan. The kickoff must also carry its completion check,
ownership, and first concrete ask. Watchers keep checking while that
preparation is completed. Rewrite the current state and next step as
work lands; a goal change is a new kickoff entry.

## Requirements

- macOS or Linux with Perl 5 and its core modules for the append helper and
  malformed-entry scan. The watcher and its tests use POSIX `sh`, `awk`,
  `cksum`, `sleep`, and `find` with `-H` and `-mmin`. The repo's workflow runs them
  on Ubuntu, and the skill is developed and used on macOS.
  Windows is untested: the watcher needs a
  POSIX shell (Git Bash or WSL), and skill discovery there is not
  covered here.
- Claude Code or Antigravity that can run a shell job in the background; the watcher
  runs as one.
- Codex with `tmux` and `codex queue`, which the skill uses for Codex's
  checker.
- `git`: the skill proves the handoff file is ignored before it writes.
- `shellcheck`, only to run the checks below.

## Use

- Claude or Antigravity (`agy`), in the project's session, uses `/clodBall`
  to run one check and arm the watcher in the background.
  `/clodBall stop` stops it. In Claude, `/loop 3m /clodBall` is the fallback
  when the watcher cannot run. It costs a model turn per tick.
- Codex: `$clodBall` starts its checker, `$clodBall check` runs
  one check, `$clodBall stop` stops it.
- The watcher by hand:

```sh
CLODBALL_BASELINE="$baseline" skills/clodBall/scripts/clodball-watch claude /path/to/repo/.review/HANDOFF.md "$last_read_line"
```

Use `scripts/clodball-append --snapshot "$handoff" > "$snapshot"` to take
a snapshot while writers wait. After a successful copy, set `last_read_line`
to that snapshot's complete line count and `baseline` to the `cksum` of those
complete lines (`cksum < /dev/null` when `last_read_line` is `0`), then pass
both to the watcher after handling the snapshot. Callers
that omit `CLODBALL_BASELINE` still get rewrite detection from watcher startup.
The append helper validates unbulleted `Ask:`, `Ball:`, and `kickoff` fields
before writing. Do not count the live file when re-arming: an entry
may have arrived since the read. The poll interval defaults to 30 seconds
inside the script; an explicit interval before the cursor is still
accepted, but new launches omit it so a cadence change lands in one
place. The skill gives the full procedure.

Start clodBall in each participating agent's session. Verify that each peer
replies to the kickoff with `Re:` and identifies its armed watcher or timer.

clodBall needs nothing outside this repository. The skill text tells each
agent to write only through the append helper, and the watcher reports a
handoff that was written another way. An agent can still lose the skill text,
for example when its host shortens a long session, and then write the handoff
with a file tool that rewrites the whole file. If your host supports hooks
that run before a tool call, an optional hook can refuse such a write: deny
the host's file-editing tools, shell redirects, and in-place edits when the
target is the handoff file, and allow the scripts in
`skills/clodBall/scripts`. This repository does not ship such a hook, because
each host configures hooks differently.

The watcher prints one line and exits for a pre-cursor rewrite or truncation
(`clodball: handoff changed before line <cursor> for <agent> in <path>`), a
malformed unread entry (`clodball: malformed entry at line <N> for <agent> in <path>`),
or an unread peer `Ball: claude`, `Ball: none`, or Ask addressed to Claude,
even with `Ball: cx` or `Ball: agy`.
It also wakes every agent except the writer for a `kickoff` entry, so the
third agent in a three-way session can confirm it.
Own entries and `Ask: none` progress with the ball elsewhere do not
trigger entry wakes, including `Ask: none — <note>`: a note after
`none` is still none.

The watcher also checks for silence. If the newest `Ball:` names a
peer and the handoff file has not changed for more than 25 minutes,
the watcher for the agent that passed that ball prints `clodball: stall suspected for <agent> in <path> (limit <N> minutes)`
and exits. When the holder took the ball itself and has no passer, every
other agent's watcher can wake, except an agent that the kickoff's `Owns:`
lines do not list. `CLODBALL_STALL_MINUTES` changes the limit.
Set it on every arm and re-arm. The woken agent rechecks the condition and asks the peer
for status in a `stall check` entry if the alarm is still current.
A second unanswered check goes to `Ball: user`. This detects silence;
it does not prove a stall or repair the peer's wait. The skill gives
the revalidation and stop rules. Exit 2 means invalid arguments,
an unreadable file, or a failed poll.

Codex starts `scripts/clodball-codex --persistent` once in its own tmux
window. The launcher keeps the window open between checks, so normal
updates need no further tmux approval. A failed watcher queues a recovery check with the exit status
and diagnostic path. A normal wake queues one check. The launcher monitors for a
start acknowledgement for up to five minutes. A missing acknowledgement
leaves a warning. If the launcher also rejected a start for an older run,
it queues one reminder for the pending check. At the stall limit (25 minutes
by default), an unfinished check gets one final reminder to reconcile prior
work from a fresh snapshot. Each launch preserves its receipts,
including separate `started` and `handled` acknowledgements from the check.
The printed `begin` command takes a locked snapshot. After an interruption,
repeat it to retrieve the unfinished check. Verify prior replies and
external actions before continuing. The printed `finish`
command returns its complete line count and checksum. The
launcher resumes from that position, including any entries that arrived
during the check. The older four-argument command still runs once. See
[the Codex procedure](skills/clodBall/references/codex.md) for upgrades
and recovery.

`scripts/clodball-status <absolute handoff path> [<absolute state dir> ...]`
prints what the files and processes show about a handoff, its watchers,
and any launcher state directory, including recorded acknowledgements and
warnings. An alert can report a watcher failure or a missing start
acknowledgement. A busy thread can delay an acknowledgement.

## Check

```sh
shellcheck -s sh skills/clodBall/scripts/clodball-watch skills/clodBall/scripts/clodball-codex skills/clodBall/scripts/clodball-status bin/clodball-watch tests/test-watch.sh tests/test-codex.sh tests/test-status.sh tests/test-append.sh
sh tests/test-append.sh
sh tests/test-watch.sh
sh tests/test-codex.sh
sh tests/test-status.sh
```

The tests exercise the script directly: quiet progress and own entries,
ball transfers and closure, silence alarms and custom limits, symlink
target age, failed age queries, an Ask with the ball elsewhere, an entry
that arrives between the saved read and re-arming, the omitted
interval alongside the older four-argument form, and the `bin/`
forwarding path. A controlled startup check prevents a previous receipt
from satisfying the next launch's wait.
The launcher tests use the real watcher, an isolated tmux server, and a fake
Codex command. They
check one queued message with the stall limit when applicable,
failed or unexpected confirmations, and stale
status cleanup, receipt history, and missing or observed acknowledgements
without sending live messages. Persistent mode covers successive checks
and an entry that arrives while the first check is in progress. The older
one-shot mode also has a test for replacing a sleeping monitor in tmux.

## Where the rest lives

The skill text, with the entry format, the kickoff, the check, and the
close, is [skills/clodBall/SKILL.md](skills/clodBall/SKILL.md). The
Codex launcher procedure is
[references/codex.md](skills/clodBall/references/codex.md), and stall
wakes and recovery are
[references/stall-and-recovery.md](skills/clodBall/references/stall-and-recovery.md).
Those three files are the whole protocol; this README is only the
install page.

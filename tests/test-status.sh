#!/bin/sh
# Exercise clodball-status with a fake ps and fixture files; it must change nothing.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
status_script=${CLODBALL_STATUS:-"$here/../skills/clodBall/scripts/clodball-status"}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
TZ=UTC
export TZ

fail() {
  echo "FAIL: $*"
  exit 1
}

# Builds $case_dir/world (handoff, state dir, home) and a fake ps and codex on PATH.
fixture() {
  case_dir="$tmp/$1"
  mkdir -p "$case_dir/bin" "$case_dir/world/home" "$case_dir/world/state dir"
  handoff="$case_dir/world/shared handoff.md"
  other="$case_dir/world/other.md"
  state_dir="$case_dir/world/state dir"
  home="$case_dir/world/home"
  marker="$case_dir/codex-marker"
  : > "$case_dir/ps.out"
  printf '# Handoff\n' > "$handoff"
  cat > "$case_dir/bin/ps" <<'SH'
#!/bin/sh
cat "$STATUS_TEST_CASE/ps.out"
SH
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
echo called > "$STATUS_TEST_MARKER"
SH
  chmod +x "$case_dir/bin/ps" "$case_dir/bin/codex"
  STATUS_TEST_CASE=$case_dir
  STATUS_TEST_MARKER=$marker
  export STATUS_TEST_CASE STATUS_TEST_MARKER
}

run_status() {
  if PATH="$case_dir/bin:$PATH" HOME="$home" "$status_script" "$@" > "$case_dir/out" 2> "$case_dir/err"; then
    run_code=0
  else
    run_code=$?
  fi
}

has() {
  grep -Fxq -- "$1" "$case_dir/out" || fail "missing line: $1
$(cat "$case_dir/out")"
}

lacks() {
  if grep -Fq -- "$1" "$case_dir/out"; then
    fail "unexpected text: $1
$(cat "$case_dir/out")"
  fi
}

live() {
  fixture live
  {
    printf '  101 /bin/sh /x/scripts/clodball-watch claude %s 30 12\n' "$handoff"
    printf '  102 /bin/zsh -c source /x/snap.sh && eval '"'"'/x/scripts/clodball-watch claude %s 30 99'"'"'\n' "$handoff"
    printf '  103 sleep 30\n'
  } >> "$case_dir/ps.out"
  run_status "$handoff"
  [ "$run_code" -eq 0 ] || fail "live run exited $run_code"
  has 'Watcher claude: running pid 101 cursor 12'
  has 'Watcher cx: none running'
  has 'Watcher agy: none running'
  lacks 'Duplicate:'
  lacks '102'
  echo 'ok: a running watcher is reported once; a shell wrapper that merely mentions it is not a watcher'
}

duplicate() {
  fixture duplicate
  {
    printf '  201 /x/scripts/clodball-watch cx %s 5\n' "$handoff"
    printf '  202 sh /x/scripts/clodball-watch cx %s 30 7\n' "$handoff"
    printf '  203 /x/scripts/clodball-watch cx %s 30 7\n' "$other"
    printf '  204 /x/scripts/clodball-watch cx %s.bak 30 7\n' "$handoff"
  } >> "$case_dir/ps.out"
  run_status "$handoff"
  has 'Watcher cx: running pid 201 cursor 5'
  has 'Watcher cx: running pid 202 cursor 7'
  has 'Duplicate: 2 watchers for cx on this handoff (not stopped)'
  lacks 'pid 203'
  lacks 'pid 204'
  echo 'ok: duplicate watchers on this handoff are listed and counted; other paths are ignored'
}

stale() {
  fixture stale
  printf 'watching\n' > "$state_dir/phase.txt"
  run_status "$handoff" "$state_dir"
  has "Launcher state $state_dir:"
  has '  live launcher: no'
  has '  receipt: none'
  has '  note: recorded phase is stale; no launcher process is running'
  echo 'ok: a watching phase with no launcher process is marked stale'
}

ps_failed() {
  fixture ps-failed
  printf '#!/bin/sh\nexit 1\n' > "$case_dir/bin/ps"
  printf 'watching\n' > "$state_dir/phase.txt"
  run_status "$handoff" "$state_dir"
  [ "$run_code" -eq 0 ] || fail "ps-failed run exited $run_code"
  has 'Watcher claude: unknown (process list unavailable)'
  has 'Watcher cx: unknown (process list unavailable)'
  has 'Watcher agy: unknown (process list unavailable)'
  has '  live launcher: unknown (process list unavailable)'
  lacks 'none running'
  lacks 'stale'
  echo 'ok: a failed process listing reports unknown and draws no stale or exited conclusion'
}

live_launcher() {
  fixture live-launcher
  printf 'watching\n' > "$state_dir/phase.txt"
  printf '  301 /bin/sh /x/scripts/clodball-codex 01234567-89ab-cdef-0123-456789abcdef %s 4 %s\n' "$handoff" "$state_dir" >> "$case_dir/ps.out"
  run_status "$handoff" "$state_dir"
  has '  live launcher: yes pid 301'
  lacks 'note:'
  [ "$(grep -c '^Launcher state ' "$case_dir/out")" -eq 1 ] || fail 'state directory listed twice'
  sed "s|clodball-codex |clodball-codex --persistent |" "$case_dir/ps.out" > "$case_dir/persistent"
  mv "$case_dir/persistent" "$case_dir/ps.out"
  run_status "$handoff"
  has "Launcher state $state_dir:"
  has "  live launcher: yes pid 301"
  lacks "note:"
  echo "ok: status discovers both one-shot and persistent launchers"
}

persistent_owner() {
  fixture persistent-owner
  for order in child-first owner-first; do
    printf '  401 /bin/sh /x/clodball-codex t %s 4 %s\n' "$handoff" "$state_dir" > "$case_dir/child"
    printf '  402 /bin/sh /x/clodball-codex --persistent t %s 4 %s\n' "$handoff" "$state_dir" > "$case_dir/owner"
    case "$order" in
      child-first) cat "$case_dir/child" "$case_dir/owner" > "$case_dir/ps.out" ;;
      owner-first) cat "$case_dir/owner" "$case_dir/child" > "$case_dir/ps.out" ;;
    esac
    run_status "$handoff"
    has '  live launcher: yes pid 402'
    [ "$(grep -c '^Launcher state ' "$case_dir/out")" -eq 1 ] || fail 'persistent state listed twice'
  done
  echo 'ok: persistent owner is preferred to its internal launcher in either process order'
}

persistent_receipts() {
  fixture persistent-receipts
  printf '%s\n' "$state_dir" > "$state_dir/run-path.txt"
  printf '2026-03-01T12:00:00Z\n' > "$state_dir/failed-at.txt"
  printf '2026-03-01T12:10:00Z\n' > "$state_dir/closed-at.txt"
  run_status "$handoff" "$state_dir"
  has '  failed acknowledgement: 2026-03-01T12:00:00Z'
  has '  closed acknowledgement: 2026-03-01T12:10:00Z'
  echo 'ok: failed and closed acknowledgements appear in status'
}

persistent_checkpoint() {
  fixture persistent-checkpoint
  printf '42\n12345 6789\n' > "$state_dir/checkpoint.txt"
  run_status "$handoff" "$state_dir"
  has '  handled cursor: 42'
  has '  handled prefix checksum: 12345 6789'
  echo 'ok: persistent checkpoint cursor and checksum appear in status'
}

persistent_phases() {
  fixture persistent-phases
  for phase in retry-wait waiting-for-completion; do
    printf '%s\n' "$phase" > "$state_dir/phase.txt"
    run_status "$handoff" "$state_dir"
    has '  note: recorded phase is stale; no launcher process is running'
    printf '  402 /bin/sh /x/clodball-codex --persistent t %s 4 %s\n' "$handoff" "$state_dir" > "$case_dir/ps.out"
    run_status "$handoff" "$state_dir"
    lacks 'recorded phase is stale'
    : > "$case_dir/ps.out"
  done
  echo 'ok: persistent waiting phases are stale only without a live launcher'
}

queued() {
  fixture queued
  printf 'queued\n' > "$state_dir/phase.txt"
  printf 'Queued message 11111111-2222-3333-4444-555555555555 for thread t.\n' > "$state_dir/queue.out"
  touch -t 202603011200.00 "$state_dir/phase.txt"
  {
    printf '## claude → cx: first — 2026-03-01T11:00:00Z\n\nBall: cx\n\n'
    printf '## cx → claude: early — 2026-03-01T11:30:00Z\n\nBall: claude\n\n'
    printf '## cx → claude: later — 2026-03-01T12:30:00Z\n\nBall: claude\n'
  } >> "$handoff"
  run_status "$handoff" "$state_dir"
  has '  recorded phase: queued at 2026-03-01T12:00:00Z'
  has '  receipt: Queued message 11111111-2222-3333-4444-555555555555 for thread t.'
  has '  note: queued and launcher exited (normal); queued is not read'
  has '  cx entry after queue: 2026-03-01T12:30:00Z'
  lacks 'delivered'
  # Variant: no cx entry at or after the phase time.
  touch -t 202603011300.00 "$state_dir/phase.txt"
  run_status "$handoff" "$state_dir"
  has '  cx entry after queue: not found'
  echo 'ok: queued is reported as a normal exit with the first later cx entry, or not found'
}

uncertain() {
  fixture uncertain
  printf 'queue-outcome-uncertain\n' > "$state_dir/phase.txt"
  run_status "$handoff" "$state_dir"
  has '  note: queue outcome uncertain; inspect queue.out before retrying'
  echo 'ok: an uncertain queue outcome points at queue.out'
}

recovery_receipts() {
  fixture recovery-receipts
  run_dir="$state_dir/runs/run.recovery"
  mkdir -p "$run_dir"
  printf '%s\n' "$run_dir" > "$state_dir/current-run.txt"
  printf '%s\n' "$run_dir" > "$run_dir/run-path.txt"
  printf 'waiting-for-completion\n' > "$run_dir/phase.txt"
  run_status "$handoff" "$state_dir"
  has '  rejected stale start: not recorded'
  has '  stale start reminder requested: not recorded'
  has '  stale start reminder queued: not recorded'
  has '  stall reminder requested: not recorded'
  has '  stall reminder queued: not recorded'
  has '  claimed snapshot: none'
  : > "$run_dir/stale-start"
  printf '2026-03-01T12:05:00Z\n' > "$run_dir/stale-start-reminder-requested-at.txt"
  printf '2026-03-01T12:05:01Z\n' > "$run_dir/stale-start-reminder-queued-at.txt"
  printf '2026-03-01T12:25:00Z\n' > "$run_dir/stall-reminder-requested-at.txt"
  printf '2026-03-01T12:25:01Z\n' > "$run_dir/stall-reminder-queued-at.txt"
  cp "$handoff" "$run_dir/snapshot"
  run_status "$handoff" "$state_dir"
  has '  rejected stale start: recorded'
  has '  stale start reminder requested: 2026-03-01T12:05:00Z'
  has '  stale start reminder queued: 2026-03-01T12:05:01Z'
  has '  stall reminder requested: 2026-03-01T12:25:00Z'
  has '  stall reminder queued: 2026-03-01T12:25:01Z'
  has "  claimed snapshot: $run_dir/snapshot"
  cp "$handoff" "$run_dir/resumed"
  find "$case_dir/world" -type f -exec cksum {} + | sort > "$case_dir/before"
  run_status "$handoff" "$run_dir"
  has "  claimed snapshot: $run_dir/resumed"
  find "$case_dir/world" -type f -exec cksum {} + | sort > "$case_dir/after"
  cmp -s "$case_dir/before" "$case_dir/after" || fail 'recovery status changed state'
  [ ! -e "$marker" ] || fail 'recovery status called codex'
  echo 'ok: recovery reminders and the latest snapshot claim are visible without writes or queueing'
}

acknowledgements() {
  fixture acknowledgements
  run_dir="$state_dir/runs/run.first"
  mkdir -p "$run_dir"
  printf '%s\n' "$run_dir" > "$state_dir/current-run.txt"
  printf '%s\n' "$run_dir" > "$run_dir/run-path.txt"
  printf 'queued\n' > "$run_dir/phase.txt"
  printf '2026-03-01T12:00:00Z\n' > "$run_dir/queued-at.txt"
  printf '2026-03-01T12:05:00Z no started acknowledgement observed within 300 seconds; the thread may still be busy\n' > "$run_dir/alert.txt"
  run_status "$handoff" "$state_dir"
  has "  run: $run_dir"
  has '  queued at: 2026-03-01T12:00:00Z'
  has '  started acknowledgement: not recorded'
  has '  handled acknowledgement: not recorded'
  has '  alert: 2026-03-01T12:05:00Z no started acknowledgement observed within 300 seconds; the thread may still be busy'
  printf '2026-03-01T12:10:00Z\n' > "$run_dir/started-at.txt"
  printf '2026-03-01T12:11:00Z\n' > "$run_dir/handled-at.txt"
  find "$case_dir/world" -type f -exec cksum {} + | sort > "$case_dir/before"
  run_status "$handoff" "$run_dir"
  has '  started acknowledgement: 2026-03-01T12:10:00Z'
  has '  handled acknowledgement: 2026-03-01T12:11:00Z'
  has '  alert: 2026-03-01T12:05:00Z no started acknowledgement observed within 300 seconds; the thread may still be busy'
  find "$case_dir/world" -type f -exec cksum {} + | sort > "$case_dir/after"
  cmp -s "$case_dir/before" "$case_dir/after" || fail 'acknowledgement status changed state'
  [ ! -e "$marker" ] || fail 'acknowledgement status called codex'
  echo 'ok: current and archived runs show explicit acknowledgements and preserve historical alerts without writing or queueing'
}

alerts() {
  fixture alerts
  printf '%s\n' "$state_dir" > "$state_dir/run-path.txt"
  printf 'queued\n' > "$state_dir/phase.txt"
  printf 'watcher exited 2; inspect wake.err\nno started acknowledgement observed within 300 seconds' > "$state_dir/alert.txt"
  run_status "$handoff" "$state_dir"
  has '  alert: watcher exited 2; inspect wake.err'
  has '  alert: no started acknowledgement observed within 300 seconds'
  [ "$(grep -c '^  alert: ' "$case_dir/out")" -eq 2 ] || fail 'status did not print both alerts exactly once'
  echo 'ok: watcher failure and later acknowledgement timeout alerts are both reported'
}

watcher_recovery() {
  fixture watcher-recovery
  printf '%s\n' "$state_dir" > "$state_dir/run-path.txt"
  printf '2\n' > "$state_dir/watcher-status.txt"
  printf 'watcher failed with exit 2; queuing one recovery check\n' > "$state_dir/alert.txt"
  for phase in queued queue-failed queue-outcome-uncertain; do
    printf '%s\n' "$phase" > "$state_dir/phase.txt"
    run_status "$handoff" "$state_dir"
    has '  watcher exit: 2'
    has '  alert: watcher failed with exit 2; queuing one recovery check'
    case "$phase" in
      queued) has '  note: launcher exited; inspect acknowledgement receipts and alerts' ;;
      queue-failed) has '  note: queue failed; inspect queue.err before retrying' ;;
      queue-outcome-uncertain) has '  note: queue outcome uncertain; inspect queue.out before retrying' ;;
    esac
  done
  echo 'ok: recorded watcher exit survives queued, failed, and uncertain recovery notification phases'
}

missing_evidence() {
  fixture missing
  rm "$handoff"
  run_status "$handoff"
  [ "$run_code" -eq 0 ] || fail "missing handoff exited $run_code instead of 0"
  has "Handoff: $handoff"
  has '  readable: no'
  has 'Watcher claude: none running'
  has 'Watcher cx: none running'
  has 'Watcher agy: none running'
  has 'Skill files (global paths only, host discovery unknown)'
  has 'Skill file ~/.claude/skills/clodBall/SKILL.md: missing'
  has 'Skill file ~/.agents/skills/clodBall/SKILL.md: missing'
  has 'Skill file ~/.gemini/config/skills/clodBall/SKILL.md: missing'
  has 'Requests: unknown'
  has 'Kickoff: unknown'
  lacks 'Requests: none'
  mkdir -p "$home/.claude/skills/clodBall"
  : > "$home/.claude/skills/clodBall/SKILL.md"
  run_status "$handoff"
  has 'Skill file ~/.claude/skills/clodBall/SKILL.md: found'
  echo 'ok: a missing handoff and no other evidence still produce a full report with exit 0'
}

skill_installs() {
  fixture skill-installs
  mkdir -p "$home/.agents/skills/clodBall"
  : > "$home/.agents/skills/clodBall/SKILL.md"
  run_status "$handoff"
  has 'Skill file ~/.agents/skills/clodBall/SKILL.md: found'
  has 'Skill file ~/.gemini/config/skills/clodBall/SKILL.md: missing'
  lacks 'agy missing'
  mkdir -p "$home/.gemini/config/skills/clodBall"
  : > "$home/.gemini/config/skills/clodBall/SKILL.md"
  run_status "$handoff"
  has 'Skill file ~/.agents/skills/clodBall/SKILL.md: found'
  has 'Skill file ~/.gemini/config/skills/clodBall/SKILL.md: found'
  rm "$home/.agents/skills/clodBall/SKILL.md"
  run_status "$handoff"
  has 'Skill file ~/.agents/skills/clodBall/SKILL.md: missing'
  has 'Skill file ~/.gemini/config/skills/clodBall/SKILL.md: found'
  mkdir -p "$home/.gemini/antigravity-cli/skills/clodBall" "$home/.gemini/skills/clodBall"
  : > "$home/.gemini/antigravity-cli/skills/clodBall/SKILL.md"
  : > "$home/.gemini/skills/clodBall/SKILL.md"
  run_status "$handoff"
  has 'Skill file ~/.gemini/antigravity-cli/skills/clodBall/SKILL.md: found'
  has 'Skill file ~/.gemini/skills/clodBall/SKILL.md: found'
  echo 'ok: skill file reports identify each global path without inferring host discovery'
}

requests() {
  fixture requests
  {
    printf '## claude → cx: old — 2026-03-01T08:00:00Z\n\nBall: cx\nAsk: stale thing\n\n'
    printf '## claude → cx: kickoff — 2026-03-01T09:00:00Z\n\nAsk: none\nBall: none\n\n'
    printf '## cx → claude: kickoff — confirmed — 2026-03-01T09:05:00Z\n\nAsk: none\nBall: none\n\n'
    printf '## cx → claude: review one — 2026-03-01T10:00:00Z\n\nAsk: none\nBall: claude\n\n'
    printf '## claude → cx: answer one — 2026-03-01T10:10:00Z\n\nAsk: none\nBall: none\nRe: 2026-03-01T10:00:00Z\n\n'
    printf '## cx → claude: review two — 2026-03-01T11:00:00Z\n\nAsk: please look again\nBall: cx\n\n'
    printf '## claude → cx: unrelated — 2026-03-01T11:10:00Z\n\nAsk: none\nBall: none\n\n'
    printf '## cx → claude: review three — 2026-03-01T12:00:00Z\n\n## Findings\n\nAsk: Claude, inspect the findings\nBall: claude\n\n'
    printf '## cx → claude: unstamped\n\nBall: claude\n\n'
    printf '## claude → agy: agy ask — 2026-03-01T12:30:00Z\n\nAsk: Agy, check status\nBall: agy\n\n'
    printf '## agy → claude: agy done — 2026-03-01T12:40:00Z\n\nAsk: none\nBall: none\nRe: 2026-03-01T12:30:00Z\n\n'
    printf '## claude → cx: plain — 2026-03-01T13:00:00Z\n\nAsk: none\nBall: none\n'
  } >> "$handoff"
  run_status "$handoff"
  has 'Kickoff: 2026-03-01T09:00:00Z'
  has 'Request for claude: 2026-03-01T12:00:00Z review three — cited in claude'"'"'s Re: no; later claude entry: yes'
  has 'Request for claude:  unstamped — cited in claude'"'"'s Re: no; later claude entry: yes'
  has 'Request for claude: 2026-03-01T10:00:00Z review one — cited in claude'"'"'s Re: yes; later claude entry: yes'
  has 'Request for claude: 2026-03-01T11:00:00Z review two — cited in claude'"'"'s Re: no; later claude entry: yes'
  has 'Request for agy: 2026-03-01T12:30:00Z agy ask — cited in agy'"'"'s Re: yes; later agy entry: yes'
  has 'Last entry claude: plain 2026-03-01T13:00:00Z'
  has 'Last entry cx: unstamped '
  has 'Last entry agy: agy done 2026-03-01T12:40:00Z'
  lacks 'stale thing'
  lacks 'Request for cx:'
  lacks 'Requests: none'
  for word in resolved answered unread; do lacks "$word"; done
  echo 'ok: requests since the real kickoff report citation and later-entry facts; "kickoff — confirmed" is not the kickoff'
}

kickoff_owners() {
  # Every Owns: agent except the writer owes the kickoff a confirmation.
  fixture kickoff-owners
  {
    printf '## claude → cx: kickoff — 2026-03-01T09:00:00Z\n\nOwns: claude — a\nOwns: cx — b\nOwns: agy — c\nAsk: Cx, start\nBall: cx\n\n'
    printf '## cx → claude: kickoff — confirmed — 2026-03-01T09:05:00Z\n\nAsk: none\nBall: cx\nRe: 2026-03-01T09:00:00Z\n\n'
  } >> "$handoff"
  run_status "$handoff"
  has 'Request for cx: 2026-03-01T09:00:00Z kickoff — cited in cx'"'"'s Re: yes; later cx entry: yes'
  has 'Request for agy: 2026-03-01T09:00:00Z kickoff — cited in agy'"'"'s Re: no; later agy entry: no'
  lacks 'Request for claude:'
  echo 'ok: each Owns: agent other than the writer is listed as owing the kickoff a confirmation'
}

multi_ask() {
  fixture multi-ask
  {
    printf '## claude → cx: kickoff — 2026-03-01T09:00:00Z\n\nOwns: claude — a\nOwns: cx — b\nOwns: agy — c\nAsk: Cx, start\nBall: claude\n\n'
    printf '## claude → cx: dual ask — 2026-03-01T09:05:00Z\n\nAsk: Cx, review A\nAsk: Agy, review B\nBall: claude\n'
  } >> "$handoff"
  run_status "$handoff"
  has 'Request for cx: 2026-03-01T09:05:00Z dual ask — cited in cx'"'"'s Re: no; later cx entry: no'
  has 'Request for agy: 2026-03-01T09:05:00Z dual ask — cited in agy'"'"'s Re: no; later agy entry: no'
  echo 'ok: multiple Ask targets in one entry are all listed'
}

same_stamp() {
  fixture same-stamp
  {
    printf '## claude → cx: kickoff — 2026-03-01T09:00:00Z\n\nOwns: claude — a\nOwns: cx — b\nOwns: agy — c\nAsk: Cx, start\nBall: claude\n\n'
    printf '## claude → cx: first — 2026-03-01T09:10:00Z\n\nBall: cx\n\n'
    printf '## agy → cx: second — 2026-03-01T09:10:00Z\n\nBall: cx\n\n'
    printf '## cx → claude: reply — 2026-03-01T09:11:00Z\n\nAsk: none\nBall: claude\nRe: 2026-03-01T09:10:00Z\n'
  } >> "$handoff"
  run_status "$handoff"
  has 'Request for cx: 2026-03-01T09:10:00Z first — cited in cx'"'"'s Re: ambiguous; later cx entry: yes'
  has 'Request for cx: 2026-03-01T09:10:00Z second — cited in cx'"'"'s Re: ambiguous; later cx entry: yes'
  lacks '2026-03-01T09:10:00Z first — cited in cx'"'"'s Re: yes'
  lacks '2026-03-01T09:10:00Z second — cited in cx'"'"'s Re: yes'
  echo 'ok: same-stamp Re matches are reported as ambiguous'
}

malformed_bytes() {
  fixture malformed-bytes
  utf8_locale=
  locale -a > "$case_dir/locales"
  while IFS= read -r candidate; do
    if charmap=$(LC_ALL="$candidate" locale charmap 2>/dev/null); then
      case "$charmap" in UTF-8|UTF8) utf8_locale=$candidate; break ;; esac
    fi
  done < "$case_dir/locales"
  [ -n "$utf8_locale" ] || fail 'malformed-byte test requires an available UTF-8 locale'
  {
    printf '## claude → cx: kickoff — 2026-03-01T09:00:00Z\n\nAsk: Cx, start\nBall: cx\n\n'
    printf '## cx → claude: damaged progress — 2026-03-01T09:05:00Z\n\nDone: truncated character \377\nAsk: none\nBall: cx\n\n'
    printf '## claude → cx: review — 2026-03-01T09:10:00Z\n\nAsk: Cx, inspect the result\nBall: cx\n'
  } >> "$handoff"
  printf '%s\n' "$state_dir" > "$state_dir/run-path.txt"
  printf 'queued\n' > "$state_dir/phase.txt"
  printf '2\n' > "$state_dir/watcher-status.txt"
  printf 'watcher failed; inspect wake.err\n' > "$state_dir/alert.txt"
  find "$case_dir/world" -type f -exec cksum {} + | sort > "$case_dir/before"
  LC_ALL="$utf8_locale" run_status "$handoff" "$state_dir"
  [ "$run_code" -eq 0 ] || fail "malformed-byte run exited $run_code"
  has 'Kickoff: 2026-03-01T09:00:00Z'
  has 'Last entry cx: damaged progress 2026-03-01T09:05:00Z'
  has 'Last entry claude: review 2026-03-01T09:10:00Z'
  has 'Request for cx: 2026-03-01T09:10:00Z review — cited in cx'"'"'s Re: no; later cx entry: no'
  has '  alert: watcher failed; inspect wake.err'
  [ ! -s "$case_dir/err" ] || fail "malformed-byte run printed a parser error: $(cat "$case_dir/err")"
  find "$case_dir/world" -type f -exec cksum {} + | sort > "$case_dir/after"
  cmp -s "$case_dir/before" "$case_dir/after" || fail 'malformed-byte status changed evidence'
  [ ! -e "$marker" ] || fail 'malformed-byte status called codex'
  echo 'ok: malformed handoff bytes preserve requests, alerts, and exact evidence under a UTF-8 locale'
}

read_only() {
  fixture read-only
  printf 'queued\n' > "$state_dir/phase.txt"
  printf 'Queued message x.\n' > "$state_dir/queue.out"
  printf '## cx → claude: a — 2026-03-01T10:00:00Z\n\nBall: claude\n' >> "$handoff"
  printf '  101 /x/scripts/clodball-watch claude %s 30 12\n' "$handoff" >> "$case_dir/ps.out"
  snapshot() {
    ls -lR "$case_dir/world"
    find "$case_dir/world" -type f -exec cksum {} + | sort
  }
  snapshot > "$case_dir/before"
  run_status "$handoff" "$state_dir"
  snapshot > "$case_dir/after"
  [ "$run_code" -eq 0 ] || fail "read-only run exited $run_code"
  cmp -s "$case_dir/before" "$case_dir/after" || fail 'the run changed the handoff directory, the state directory, or home'
  [ ! -e "$marker" ] || fail 'the run called codex'
  echo 'ok: the run changes no file and never calls codex'
}

bad_args() {
  fixture bad-args
  run_status
  [ "$run_code" -eq 2 ] || fail "no arguments exited $run_code instead of 2"
  [ -s "$case_dir/err" ] || fail 'no arguments gave no diagnostic'
  run_status relative/handoff.md
  [ "$run_code" -eq 2 ] || fail "relative path exited $run_code instead of 2"
  [ -s "$case_dir/err" ] || fail 'relative path gave no diagnostic'
  echo 'ok: no arguments or a relative path exit 2 with a diagnostic'
}

case "${1:-all}" in
  persistent-owner) persistent_owner ;;
  persistent-receipts) persistent_receipts ;;
  persistent-checkpoint) persistent_checkpoint ;;
  persistent-phases) persistent_phases ;;
  live) live ;;
  duplicate) duplicate ;;
  stale) stale ;;
  live-launcher) live_launcher ;;
  ps-failed) ps_failed ;;
  queued) queued ;;
  uncertain) uncertain ;;
  recovery-receipts) recovery_receipts ;;
  acknowledgements) acknowledgements ;;
  alerts) alerts ;;
  watcher-recovery) watcher_recovery ;;
  missing) missing_evidence ;;
  skill-installs) skill_installs ;;
  requests) requests ;;
  kickoff-owners) kickoff_owners ;;
  multi-ask) multi_ask ;;
  same-stamp) same_stamp ;;
  malformed-bytes) malformed_bytes ;;
  read-only) read_only ;;
  bad-args) bad_args ;;
  all) persistent_phases; persistent_checkpoint; persistent_receipts; persistent_owner; live; duplicate; stale; live_launcher; ps_failed; queued; uncertain; recovery_receipts; acknowledgements; alerts; watcher_recovery; missing_evidence; skill_installs; requests; kickoff_owners; multi_ask; same_stamp; malformed_bytes; read_only; bad_args ;;
  *) fail "unknown test: $1" ;;
esac

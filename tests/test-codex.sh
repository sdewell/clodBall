#!/bin/sh
# Exercise the packaged launcher with a fake Codex CLI; never queue a live check.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
scripts="$here/../skills/clodBall/scripts"
launcher_source=${CLODBALL_CODEX:-"$scripts/clodball-codex"}
tmp=$(mktemp -d)
socket_dir=
background_pids=
cleanup() {
  for owned_pid in $background_pids; do
    kill "$owned_pid" 2>/dev/null || :
  done
  for owned_pid in $background_pids; do
    wait "$owned_pid" 2>/dev/null || :
  done
  if [ -n "$socket_dir" ]; then
    tmux -S "$socket_dir/s" kill-server 2>/dev/null || :
    rm -rf "$socket_dir"
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
message_id=11111111-2222-3333-4444-555555555555

fail() {
  echo "FAIL: $*"
  exit 1
}

fixture() {
  thread=01234567-89ab-cdef-0123-456789abcdef
  case_dir="$tmp/$1"
  mkdir -p "$case_dir/bin" "$case_dir/skill/scripts" "$case_dir/state dir"
  [ -x "$launcher_source" ] || fail 'packaged launcher is missing or not executable'
  cp "$launcher_source" "$(dirname "$launcher_source")/clodball-watch" "$(dirname "$launcher_source")/clodball-append" "$case_dir/skill/scripts/"
  launcher="$case_dir/skill/scripts/clodball-codex"
  handoff="$case_dir/shared \\backslash handoff.md"
  state_dir="$case_dir/state dir"
  printf '# Handoff\n\n## claude → cx: handled — 2000-01-01T00:00:00Z\n\nBall: cx\n' > "$handoff"
  cursor=$(wc -l < "$handoff" | tr -d '[:space:]')
  printf '%s\n' "$cursor" > "$state_dir/cursor.txt"
  export CODEX_TEST_CASE="$case_dir" CODEX_TEST_THREAD="$thread" CODEX_TEST_MESSAGE_ID="$message_id"
  export CLODBALL_ACK_TIMEOUT=0 CODEX_TEST_LAUNCHER="$launcher" CODEX_TEST_STATE="$state_dir"
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
printf '%s\n' "$@" >> "$CODEX_TEST_CASE/sleeps"
exit 2
SH
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
printf '%s\n' "$@" > "$CODEX_TEST_CASE/args"
printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
SH
  chmod +x "$case_dir/bin/sleep" "$case_dir/bin/codex"
}

run_launcher() {
  if PATH="$case_dir/bin:$PATH" "$launcher" "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr"; then
    launch_status=0
  else
    launch_status=$?
  fi
}

ready() {
  printf '\n## claude → cx: review — 2000-01-01T00:00:01Z\n\nBall: cx\n' >> "$handoff"
}

expected_args() {
  expected_run=$(cat "$state_dir/current-run.txt")
  expected_launcher=$(cd "$(dirname "$launcher")" && pwd -P)/clodball-codex
  expected_message="\$clodBall check: new entry in $handoff
Before reading the snapshot, run: '$expected_launcher' ack started '$expected_run'
After successfully handling the snapshot and saving its cursor, before re-arming, run: '$expected_launcher' ack handled '$expected_run'"
  printf '%s\n' queue --thread "$1" --message "$expected_message" > "$case_dir/expected-args"
}

success() {
  fixture success
  launcher=$launcher_source
  # The real watcher first sees only handled entries. Its first poll appends
  # a peer request through a fake sleep, so this also proves the default interval.
  export CODEX_TEST_HANDOFF="$handoff"
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
printf '%s\n' "$@" >> "$CODEX_TEST_CASE/sleeps"
[ ! -e "$CODEX_TEST_CASE/expected-handoff" ] || exit 2
printf '\n## claude → cx: review — 2000-01-01T00:00:01Z\n\nAsk: inspect the artifact\nBall: cx\n' >> "$CODEX_TEST_HANDOFF"
cp "$CODEX_TEST_HANDOFF" "$CODEX_TEST_CASE/expected-handoff"
SH
  chmod +x "$case_dir/bin/sleep"
  run_launcher
  [ "$launch_status" -eq 0 ] || fail "valid handoff exited $launch_status: $(cat "$case_dir/stderr")"
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'valid check is not marked queued'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'launcher did not queue exactly once'
  [ "$(cat "$case_dir/sleeps")" = 30 ] || fail 'watcher did not use its default interval exactly once'
  expected_args "$thread"
  cmp -s "$case_dir/expected-args" "$case_dir/args" || fail 'queued check has wrong arguments'
  cmp -s "$case_dir/expected-handoff" "$handoff" || fail 'launcher changed the handoff'
  [ "$(cat "$state_dir/cursor.txt")" = "$cursor" ] || fail 'launcher advanced the saved cursor'
  echo 'ok: real watcher uses the saved cursor and default interval, queues one exact check, and preserves handoff and cursor'
}

live_update() {
  fixture live-update
  export CODEX_TEST_HANDOFF="$handoff"
  # Shift every later byte offset while preserving a valid replacement script.
  awk 'NR == 1 {
    print
    print "if [ \"$1\" = --update-probe ]; then exit 77; fi"
    for (i = 0; i < 2000; i++) print "# installed launcher update padding"
    next
  } { print }' \
    "$launcher" > "$case_dir/updated-launcher"
  sh -n "$case_dir/updated-launcher" || fail 'replacement launcher is not valid shell'
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
set -eu
printf '%s\n' "$@" >> "$CODEX_TEST_CASE/sleeps"
[ ! -e "$CODEX_TEST_CASE/expected-handoff" ] || exit 2
# Truncate the existing file in place, as an editor can do during installation.
cat "$CODEX_TEST_CASE/updated-launcher" > "$CODEX_TEST_LAUNCHER"
printf '\n## claude → cx: review — 2000-01-01T00:00:01Z\n\nAsk: inspect the artifact\nBall: cx\n' >> "$CODEX_TEST_HANDOFF"
cp "$CODEX_TEST_HANDOFF" "$CODEX_TEST_CASE/expected-handoff"
SH
  chmod +x "$case_dir/bin/sleep"
  run_launcher
  cmp -s "$case_dir/updated-launcher" "$launcher" || fail 'live update did not reach the fixture launcher'
  [ "$launch_status" -eq 0 ] || fail "live update interrupted the launcher: $(cat "$case_dir/stderr")"
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'live update lost the queued phase'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'live update did not queue exactly once'
  [ "$(find "$state_dir/runs" -type d -name 'run.*' | wc -l | tr -d '[:space:]')" -eq 1 ] || fail 'live update restarted the launcher'
  [ "$(cat "$case_dir/sleeps")" = 30 ] || fail 'live update restarted the watcher'
  expected_args "$thread"
  cmp -s "$case_dir/expected-args" "$case_dir/args" || fail 'live update queued the wrong callback'
  cmp -s "$case_dir/expected-handoff" "$handoff" || fail 'live update changed the handoff'
  [ "$(cat "$state_dir/cursor.txt")" = "$cursor" ] || fail 'live update advanced the saved cursor'
  if "$launcher" --update-probe; then result=0; else result=$?; fi
  [ "$result" -eq 77 ] || fail 'next launcher missed the update'
  echo 'ok: an in-place launcher update during a watcher poll preserves one run and queues one exact check'
}

stall_wake() {
  fixture stall-wake
  # Only handled entries, the last one handing the ball to claude, in an old file.
  printf '\n## cx → claude: handed back — 2000-01-01T00:00:01Z\n\nBall: claude\n' >> "$handoff"
  cursor=$(wc -l < "$handoff" | tr -d '[:space:]')
  touch -t 202001010000 "$handoff"
  # A nondefault limit must reach the delayed check, which may run without it.
  export CLODBALL_STALL_MINUTES=60
  run_launcher
  unset CLODBALL_STALL_MINUTES
  [ "$launch_status" -eq 0 ] || fail "stall wake exited $launch_status: $(cat "$case_dir/stderr")"
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'stall wake is not marked queued'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'stall wake did not queue exactly once'
  # The queued message is the normal one with only its first line reworded.
  expected_args "$thread"
  sed "s/^\\\$clodBall check: new entry in /\\\$clodBall check: stall suspected (limit 60 minutes) in /" "$case_dir/expected-args" > "$case_dir/expected-stall-args"
  ! cmp -s "$case_dir/expected-args" "$case_dir/expected-stall-args" || fail 'stall expectation was not derived'
  cmp -s "$case_dir/expected-stall-args" "$case_dir/args" || fail 'stall wake queued the wrong message'
  echo 'ok: a stall wake is accepted and queues the normal check with a stall first line'
}

watcher_failure() {
  fixture watcher-failure
  rm "$handoff"
  run_launcher
  [ "$launch_status" -eq 2 ] || fail "failed watcher exited $launch_status instead of 2"
  run_dir=$(cat "$state_dir/current-run.txt")
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'watcher failure notification was not queued'
  [ "$(cat "$run_dir/watcher-status.txt")" = 2 ] || fail 'watcher failure lost its exit status'
  [ -s "$state_dir/wake.err" ] || fail 'watcher diagnostic was lost'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'watcher failure did not queue exactly one notification'
  grep -Fq "\$clodBall check: watcher failed (exit 2)" "$case_dir/args" || fail 'notification does not name the failed watcher'
  grep -Fq "$run_dir/wake.err" "$case_dir/args" || fail 'notification does not point to the diagnostic'
  grep -Fq 'If reading or handling the snapshot fails, retain the saved cursor' "$case_dir/args" || fail 'notification does not retain the cursor on failed handling'
  grep -Fq 'If the snapshot is shorter than the saved cursor, reconcile requests from the current kickoff' "$case_dir/args" || fail 'notification does not reconcile a shorter snapshot'
  grep -Fq 'save its complete line count as the cursor' "$case_dir/args" || fail 'notification does not save the successfully handled snapshot cursor'
  grep -Fq 'Re-arm only after the fault is resolved' "$case_dir/args" || fail 'notification permits re-arming a persistent fault'
  grep -Fq 'watcher failed with exit 2' "$run_dir/alert.txt" || fail 'watcher failure alert was lost'
  grep -Fq 'no started acknowledgement' "$run_dir/alert.txt" || fail 'watcher notification lost its acknowledgement watchdog'
  [ "$(cat "$state_dir/cursor.txt")" = "$cursor" ] || fail 'failed watcher advanced the saved cursor'
  echo 'ok: watcher failure queues one recovery notification, preserves diagnostics and exit status, and retains the saved cursor'
}

watcher_receipt() {
  fixture watcher-receipt
  cat > "$case_dir/skill/scripts/clodball-watch" <<'SH'
#!/bin/sh
printf 'clodball: new entry for cx in %s\nextra output\n' "$2"
SH
  run_launcher
  [ "$launch_status" -eq 2 ] || fail "malformed watcher receipt exited $launch_status instead of 2"
  run_dir=$(cat "$state_dir/current-run.txt")
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'malformed watcher receipt did not queue a recovery notification'
  [ -s "$state_dir/wake.out" ] || fail 'malformed watcher receipt was lost'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'malformed watcher receipt did not queue exactly one notification'
  [ "$(cat "$run_dir/watcher-status.txt")" = 0 ] || fail 'malformed watcher receipt lost the real child exit status'
  grep -Fq "\$clodBall check: watcher failed (invalid wake output)" "$case_dir/args" || fail 'malformed receipt queued a normal check'
  grep -Fq "$run_dir/wake.out" "$case_dir/args" || fail 'malformed receipt notification does not point to the evidence'
  grep -Fq 'invalid wake output' "$run_dir/alert.txt" || fail 'malformed receipt produced no retained alert'
  echo 'ok: extra watcher output is retained and queues one diagnostic recovery callback while refusing a normal check'
}

rewrite_wake() {
  fixture rewrite-wake
  export CLODBALL_BASELINE
  CLODBALL_BASELINE=$(cksum < "$handoff")
  sed 's/handled/changed/' "$handoff" > "$case_dir/replacement"
  mv "$case_dir/replacement" "$handoff"
  run_launcher
  [ "$launch_status" -eq 0 ] || fail "rewrite wake exited $launch_status: $(cat "$case_dir/stderr")"
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'rewrite wake is not marked queued'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'rewrite wake did not queue exactly once'
  grep -Fxq "\$clodBall check: handoff changed before line $cursor in $handoff" "$case_dir/args" || fail 'rewrite wake lost its cursor or path'
  grep -Fq 'reconcile requests from the current kickoff' "$case_dir/args" || fail 'rewrite check cannot recover requests before the cursor'
  grep -Fq 'ack started' "$case_dir/args" || fail 'rewrite check lost its start acknowledgement'
  grep -Fq 'ack handled' "$case_dir/args" || fail 'rewrite check lost its handled acknowledgement'
  unset CLODBALL_BASELINE
  echo 'ok: rewrite diagnostic queues one reconciliation check and preserves the handled snapshot baseline'
}

malformed_wake() {
  fixture malformed-wake
  bad_line=$((cursor + 1))
  printf '### 2000-01-01T00:00:01Z — claude → cx\n- Ball: cx\n' >> "$handoff"
  run_launcher
  [ "$launch_status" -eq 0 ] || fail "malformed-entry wake exited $launch_status: $(cat "$case_dir/stderr")"
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'malformed-entry wake is not marked queued'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'malformed-entry wake did not queue exactly once'
  grep -Fxq "\$clodBall check: malformed entry at line $bad_line in $handoff" "$case_dir/args" || fail 'malformed-entry wake lost its line number or path'
  grep -Fq "Inspect the malformed text at line $bad_line" "$case_dir/args" || fail 'malformed-entry check lacks inspection instructions'
  [ "$(cat "$state_dir/cursor.txt")" = "$cursor" ] || fail 'malformed-entry check advanced the saved cursor'
  echo 'ok: malformed-entry diagnostic queues one check naming the offending line and preserves the cursor'
}

diagnostic_receipts() {
  for receipt_case in rewrite-cursor rewrite-path rewrite-extra malformed-number malformed-zero malformed-agent malformed-path malformed-extra; do
    fixture "diagnostic-$receipt_case"
    case "$receipt_case" in
      rewrite-cursor) receipt="clodball: handoff changed before line 999 for cx in $handoff" ;;
      rewrite-path) receipt="clodball: handoff changed before line $cursor for cx in $handoff-other" ;;
      rewrite-extra) receipt="clodball: handoff changed before line $cursor for cx in $handoff
extra output" ;;
      malformed-number) receipt="clodball: malformed entry at line x for cx in $handoff" ;;
      malformed-zero) receipt="clodball: malformed entry at line 0 for cx in $handoff" ;;
      malformed-agent) receipt="clodball: malformed entry at line 27 for agy in $handoff" ;;
      malformed-path) receipt="clodball: malformed entry at line 27 for cx in $handoff-other" ;;
      malformed-extra) receipt="clodball: malformed entry at line 27 for cx in $handoff
extra output" ;;
    esac
    printf '%s\n' "$receipt" > "$case_dir/diagnostic-receipt"
    cat > "$case_dir/skill/scripts/clodball-watch" <<'SH'
#!/bin/sh
cat "$CODEX_TEST_CASE/diagnostic-receipt"
SH
    run_launcher
    [ "$launch_status" -eq 2 ] || fail "$receipt_case diagnostic was accepted"
    grep -Fq "\$clodBall check: watcher failed (invalid wake output)" "$case_dir/args" || fail "$receipt_case queued a normal check"
    [ "$(cat "$case_dir/calls")" = call ] || fail "$receipt_case did not queue one recovery check"
  done
  echo 'ok: diagnostic receipts reject wrong cursors, paths, agents, invalid line numbers and extra output'
}

recovery_dedup() {
  fixture recovery-dedup
  rm "$handoff"
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'initial watcher failure was not reported'
  first_run=$(cat "$state_dir/current-run.txt")
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'repeated watcher failure lost its status'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'identical unresolved watcher failure queued a duplicate notification'
  [ "$(cat "$state_dir/phase.txt")" = recovery-already-queued ] || fail 'suppressed failure lost its recorded phase'
  [ "$(cat "$state_dir/recovery-run.txt")" = "$first_run" ] || fail 'suppressed failure replaced the accepted recovery identity'
  "$launcher" ack started "$first_run"
  "$launcher" ack handled "$first_run"
  run_launcher
  [ "$(cat "$case_dir/calls")" = call ] || fail 'handling a snapshot permitted repeated alerts for a persistent fault'
  cat > "$case_dir/skill/scripts/clodball-watch" <<'SH'
#!/bin/sh
echo 'a different polling failure' >&2
exit 2
SH
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'different watcher failure lost its status'
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'a genuinely different failure was suppressed'
  echo 'ok: identical unresolved watcher failures retain one recovery callback while a different failure can notify'
}

recovery_queue() {
  fixture recovery-queue-failed
  rm "$handoff"
  cp "$case_dir/bin/codex" "$case_dir/working-codex"
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
echo 'transport failed before accepting recovery' >&2
exit 7
SH
  run_launcher
  [ "$launch_status" -eq 7 ] || fail 'failed recovery queue lost its status'
  [ "$(cat "$state_dir/phase.txt")" = queue-failed ] || fail 'failed recovery queue lost its phase'
  grep -Fq 'recovery notification queue failed' "$case_dir/stderr" || fail 'failed recovery queue was reported as an ordinary check'
  [ ! -e "$state_dir/recovery-run.txt" ] || fail 'failed queue prevented a recovery retry'
  cp "$case_dir/working-codex" "$case_dir/bin/codex"
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'retried watcher recovery lost its underlying status'
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'failed recovery queue was not retried once'
  run_launcher
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'accepted retry was queued repeatedly'

  fixture recovery-queue-uncertain
  rm "$handoff"
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
echo 'unrecognized queue confirmation'
SH
  run_launcher
  uncertain_run=$(cat "$state_dir/current-run.txt")
  [ "$(cat "$uncertain_run/phase.txt")" = queue-outcome-uncertain ] || fail 'uncertain recovery receipt was not retained'
  run_launcher
  [ "$(cat "$case_dir/calls")" = call ] || fail 'uncertain recovery queue was retried automatically'
  [ "$(cat "$state_dir/recovery-run.txt")" = "$uncertain_run" ] || fail 'uncertain recovery lost its evidence pointer'
  echo 'ok: failed recovery queues permit retry while accepted or uncertain queues bound identical notifications'
}

unexpected_kill() {
  fixture unexpected-kill
  cat > "$case_dir/skill/scripts/clodball-watch" <<'SH'
#!/bin/sh
printf '%s\n' "$$" > "$CODEX_TEST_CASE/watcher-pid"
exec /bin/sleep 30
SH
  PATH="$case_dir/bin:$PATH" "$launcher" "$thread" "$handoff" "$cursor" "$state_dir" \
    > "$case_dir/stdout" 2> "$case_dir/stderr" &
  launcher_pid=$!
  background_pids="$launcher_pid"
  attempt=0
  while [ ! -s "$case_dir/watcher-pid" ] && [ "$attempt" -lt 30 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  [ -s "$case_dir/watcher-pid" ] || fail 'watcher did not start before unexpected kill'
  killed_pid=$(cat "$case_dir/watcher-pid")
  background_pids="$background_pids $killed_pid"
  kill -KILL "$killed_pid"
  if wait "$launcher_pid"; then fail 'unexpectedly killed watcher exited successfully'; else
    [ "$?" -eq 137 ] || fail 'unexpected watcher kill lost its signal exit status'
  fi
  background_pids=
  [ "$(cat "$case_dir/calls")" = call ] || fail 'unexpected kill was suppressed as an explicit stop'
  grep -Fq 'watcher failed (exit 137)' "$case_dir/args" || fail 'unexpected kill notification lost its signal status'
  echo 'ok: an unexpected watcher kill queues recovery with its signal exit status'
}

cancellation() {
  for signal in HUP INT TERM; do
    fixture "cancellation-$signal"
    cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
printf '%s\n' "$$" > "$CODEX_TEST_CASE/poll-sleep-pid"
exec /bin/sleep 30
SH
    # Reset the signal disposition before exec, including INT for a shell background job.
    PATH="$case_dir/bin:$PATH" ruby -e 'Signal.trap("INT", "DEFAULT"); exec(*ARGV)' \
      "$launcher" "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
    launcher_pid=$!
    background_pids="$background_pids $launcher_pid"
    attempt=0
    while [ ! -s "$case_dir/poll-sleep-pid" ] && [ "$attempt" -lt 30 ]; do
      sleep 0.1
      attempt=$((attempt + 1))
    done
    [ -s "$case_dir/poll-sleep-pid" ] || fail 'watcher did not enter its poll sleep'
    sleep_pid=$(cat "$case_dir/poll-sleep-pid")
    background_pids="$background_pids $sleep_pid"
    kill -s "$signal" "$launcher_pid"
    if wait "$launcher_pid"; then launch_status=0; else launch_status=$?; fi
    case "$signal:$launch_status" in HUP:129|INT:130|TERM:143) ;; *) fail "$signal stop exited $launch_status" ;; esac
    [ "$(cat "$state_dir/phase.txt")" = stopped ] || fail "$signal stop did not record cancellation"
    [ ! -e "$case_dir/calls" ] || fail "$signal stop queued a callback that could re-arm"
    attempt=0
    while kill -0 "$sleep_pid" 2>/dev/null && [ "$attempt" -lt 30 ]; do
      sleep 0.1
      attempt=$((attempt + 1))
    done
    if kill -0 "$sleep_pid" 2>/dev/null; then fail "$signal stop left the polling sleep alive"; fi
    background_pids=
  done
  echo 'ok: explicit HUP, INT, and TERM stops cancel polling sleep and queue no recovery or re-arm callback'
}

recovery_health() {
  fixture recovery-health
  cp "$handoff" "$case_dir/handled-handoff"
  rm "$handoff"
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'initial missing handoff was not reported'
  first_run=$(cat "$state_dir/current-run.txt")
  cp "$case_dir/handled-handoff" "$handoff"
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
if [ ! -e "$CODEX_TEST_CASE/completed-interval" ]; then
  : > "$CODEX_TEST_CASE/completed-interval"
  exit 0
fi
printf '%s\n' "$$" > "$CODEX_TEST_CASE/poll-sleep-pid"
exec /bin/sleep 30
SH
  PATH="$case_dir/bin:$PATH" "$launcher" "$thread" "$handoff" "$cursor" "$state_dir" \
    > "$case_dir/stdout" 2> "$case_dir/stderr" &
  launcher_pid=$!
  background_pids="$launcher_pid"
  attempt=0
  while [ ! -s "$case_dir/poll-sleep-pid" ] && [ "$attempt" -lt 30 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  [ -s "$case_dir/poll-sleep-pid" ] || fail 'restored handoff did not complete a quiet polling interval'
  background_pids="$background_pids $(cat "$case_dir/poll-sleep-pid")"
  quiet_run=$(cat "$state_dir/current-run.txt")
  [ -s "$quiet_run/watcher-ready.txt" ] || fail 'quiet polling interval was not recorded'
  kill "$launcher_pid"
  if wait "$launcher_pid"; then fail 'stopped quiet launcher exited successfully'; else
    [ "$?" -eq 143 ] || fail 'quiet launcher did not stop on TERM'
  fi
  background_pids=
  [ ! -e "$state_dir/recovery-run.txt" ] || fail 'completed quiet polling interval retained the old failure incident'
  rm "$handoff"
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'later missing handoff was not reported'
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'healthy quiet re-arm suppressed a later identical incident'
  latest_run=$(cat "$state_dir/current-run.txt")
  cmp -s "$first_run/failure-key.txt" "$latest_run/failure-key.txt" || fail 'later missing handoff was not the same-shaped failure'
  echo 'ok: a restored quiet handoff completes recovery and permits a later identical missing-file incident'
}

watchdog_cancellation() {
  fixture watchdog-cancellation
  ready
  export CLODBALL_ACK_TIMEOUT=30
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
printf '%s\n' "$$" > "$CODEX_TEST_CASE/ack-sleep-pid"
exec /bin/sleep 30
SH
  PATH="$case_dir/bin:$PATH" "$launcher" "$thread" "$handoff" "$cursor" "$state_dir" \
    > "$case_dir/stdout" 2> "$case_dir/stderr" &
  launcher_pid=$!
  background_pids="$launcher_pid"
  attempt=0
  while [ ! -s "$case_dir/ack-sleep-pid" ] && [ "$attempt" -lt 30 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  [ -s "$case_dir/ack-sleep-pid" ] || fail 'launcher did not enter its acknowledgement wait'
  ack_sleep_pid=$(cat "$case_dir/ack-sleep-pid")
  background_pids="$background_pids $ack_sleep_pid"
  kill "$launcher_pid"
  attempt=0
  while kill -0 "$launcher_pid" 2>/dev/null && [ "$attempt" -lt 30 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  if kill -0 "$launcher_pid" 2>/dev/null; then fail 'explicit stop waited for the acknowledgement sleep interval'; fi
  if wait "$launcher_pid"; then fail 'stopped acknowledgement monitor exited successfully'; else
    [ "$?" -eq 143 ] || fail 'acknowledgement monitor did not stop on TERM'
  fi
  [ "$(cat "$case_dir/calls")" = call ] || fail 'stopping the acknowledgement monitor queued another callback'
  if kill -0 "$ack_sleep_pid" 2>/dev/null; then fail 'stopped acknowledgement monitor left its sleep alive'; fi
  background_pids=
  echo 'ok: explicit stop cancels acknowledgement sleep and queues no additional callback'
}

queue_failure() {
  fixture queue-failure
  ready
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
echo 'queue transport failed' >&2
exit 7
SH
  run_launcher
  [ "$launch_status" -eq 7 ] || fail "failed Codex queue exited $launch_status instead of 7"
  [ "$(cat "$state_dir/phase.txt")" = queue-failed ] || fail 'Codex queue failure did not update its phase'
  [ "$(cat "$state_dir/queue.err")" = 'queue transport failed' ] || fail 'queue diagnostic was lost'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'launcher retried the failed queue'
  echo 'ok: queue failure retains its diagnostic and exit status, reports failure, and does not retry'
}

queue_receipt() {
  for receipt_case in wrong-thread extra-output malformed-id empty missing-newline; do
    fixture "queue-receipt-$receipt_case"
    ready
    export CODEX_TEST_RECEIPT="$receipt_case"
    cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
case "$CODEX_TEST_RECEIPT" in
  wrong-thread) printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_MESSAGE_ID" ;;
  extra-output) printf 'Queued message %s for thread %s.\nextra output' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD" ;;
  malformed-id) printf 'Queued message not-an-id for thread %s.\n' "$CODEX_TEST_THREAD" ;;
  empty) ;;
  missing-newline) printf 'Queued message %s for thread %s.' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD" ;;
esac
SH
    run_launcher
    [ "$launch_status" -eq 2 ] || fail "$receipt_case queue receipt exited $launch_status instead of 2"
    [ "$(cat "$state_dir/phase.txt")" = queue-outcome-uncertain ] || fail "$receipt_case queue receipt is not marked uncertain"
    [ -f "$state_dir/queue.out" ] || fail "$receipt_case queue receipt was lost"
    [ "$(cat "$case_dir/calls")" = call ] || fail "$receipt_case queue receipt caused a retry"
  done
  echo 'ok: unexpected queue confirmations remain uncertain and are retained without retries'
}

state_reuse() {
  fixture state-reuse
  ready
  run_launcher
  [ "$launch_status" -eq 0 ] || fail 'initial launch did not queue a check'
  [ -s "$state_dir/queue.out" ] || fail 'initial launch left no queue receipt'
  [ -s "$state_dir/current-run.txt" ] || fail 'initial launch left no archive identity'
  first_run=$(cat "$state_dir/current-run.txt")
  cp "$first_run/queue.out" "$case_dir/first-receipt"
  [ -s "$first_run/created-at.txt" ] || fail 'archive has no creation timestamp'
  rm "$handoff"
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'second launch did not report watcher failure'
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'second launch did not queue its watcher failure notification'
  [ ! -s "$state_dir/queue.err" ] || fail 'new launch retained an old queue diagnostic'
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'second launch did not queue one failure notification'
  grep -Fq "\$clodBall check: watcher failed (exit 2)" "$case_dir/args" || fail 'new launch retained an old queued message'
  [ "$(cat "$state_dir/current-run.txt")" != "$first_run" ] || fail 'second launch reused an archive'
  cmp -s "$first_run/queue.out" "$case_dir/first-receipt" || fail 'rearm destroyed the archived queue receipt'
  echo 'ok: a reused state directory clears the latest view and preserves timestamped launch archives'
}

acknowledgements() {
  fixture acknowledgements
  ready
  run_launcher
  [ "$launch_status" -eq 0 ] || fail 'initial launch failed'
  first_run=$(cat "$state_dir/current-run.txt")
  if "$launcher" ack handled "$first_run" > "$case_dir/ack.out" 2> "$case_dir/ack.err"; then
    fail 'handled without started was accepted'
  fi
  [ ! -e "$first_run/handled-at.txt" ] || fail 'refused handled acknowledgement wrote a receipt'
  "$launcher" ack started "$first_run" || fail 'started acknowledgement was refused'
  [ -s "$first_run/started-at.txt" ] || fail 'started acknowledgement has no timestamp'
  printf '2000-01-01T00:00:00Z\n' > "$first_run/started-at.txt"
  "$launcher" ack started "$first_run" || fail 'repeated started acknowledgement was refused'
  [ "$(cat "$first_run/started-at.txt")" = '2000-01-01T00:00:00Z' ] || fail 'repeated acknowledgement replaced the first timestamp'
  "$launcher" ack handled "$first_run" || fail 'handled after started was refused'
  [ -s "$first_run/handled-at.txt" ] || fail 'handled acknowledgement has no timestamp'
  run_launcher
  second_run=$(cat "$state_dir/current-run.txt")
  "$launcher" ack started "$first_run" || fail 'late acknowledgement was refused'
  [ ! -e "$second_run/started-at.txt" ] || fail 'old acknowledgement marked the newer launch started'
  [ -s "$second_run/alert.txt" ] || fail 'old acknowledgement silenced the newer launch watchdog'
  if "$launcher" ack started "$case_dir/unknown" > "$case_dir/ack.out" 2> "$case_dir/ack.err"; then
    fail 'unknown run was accepted'
  fi
  [ ! -e "$case_dir/unknown" ] || fail 'unknown acknowledgement created state'
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'acknowledgements queued another check'
  echo 'ok: acknowledgements preserve first timestamps, require started before handled, and target only their own launch'
}

uncertain_acknowledgements() {
  fixture uncertain-acknowledgements
  ready
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
printf 'unexpected queue confirmation\n'
SH
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'unexpected receipt was not marked uncertain'
  run_dir=$(cat "$state_dir/current-run.txt")
  "$launcher" ack started "$run_dir" || fail 'uncertain receipt prevented a later started acknowledgement'
  "$launcher" ack handled "$run_dir" || fail 'uncertain receipt prevented a later handled acknowledgement'
  [ -s "$run_dir/started-at.txt" ] && [ -s "$run_dir/handled-at.txt" ] || fail 'late acknowledgement receipts were lost'
  [ "$(cat "$run_dir/phase.txt")" = queue-outcome-uncertain ] || fail 'acknowledgement replaced the uncertain queue phase'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'uncertain acknowledgement caused a queue retry'
  echo 'ok: late acknowledgements survive an uncertain queue receipt without changing its phase or retrying'
}

watchdog() {
  fixture watchdog-missing
  ready
  CLODBALL_ACK_TIMEOUT=30
  export CLODBALL_ACK_TIMEOUT
  printf '100\n' > "$case_dir/clock"
  cat > "$case_dir/bin/date" <<'SH'
#!/bin/sh
if [ "$1" = +%s ]; then cat "$CODEX_TEST_CASE/clock"; else /bin/date "$@"; fi
SH
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
printf '%s\n' "$@" >> "$CODEX_TEST_CASE/sleeps"
printf '130\n' > "$CODEX_TEST_CASE/clock"
SH
  chmod +x "$case_dir/bin/date" "$case_dir/bin/sleep"
  run_launcher
  [ "$launch_status" -eq 0 ] || fail 'watchdog changed the successful queue exit status'
  run_dir=$(cat "$state_dir/current-run.txt")
  [ -s "$run_dir/alert.txt" ] || fail 'missing acknowledgement was not flagged'
  [ -s "$run_dir/queued-at.txt" ] || fail 'queue has no timestamp'
  grep -Fq 'no started acknowledgement' "$case_dir/stderr" || fail 'missing acknowledgement produced no warning'
  [ "$(cat "$case_dir/sleeps")" = 30 ] || fail 'watchdog did not use a bounded poll'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'watchdog resent the check'

  fixture watchdog-poll-started
  ready
  export CLODBALL_ACK_TIMEOUT=30
  printf '100\n' > "$case_dir/clock"
  cp "$tmp/watchdog-missing/bin/date" "$case_dir/bin/date"
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
printf '%s\n' "$@" >> "$CODEX_TEST_CASE/sleeps"
run_dir=$(cat "$CODEX_TEST_STATE/current-run.txt")
"$CODEX_TEST_LAUNCHER" ack started "$run_dir"
printf '130\n' > "$CODEX_TEST_CASE/clock"
SH
  run_launcher
  [ "$launch_status" -eq 0 ] || fail 'start during polling failed'
  run_dir=$(cat "$state_dir/current-run.txt")
  [ -s "$run_dir/started-at.txt" ] || fail 'start during polling was lost'
  [ ! -e "$run_dir/alert.txt" ] || fail 'start during polling produced a deadline alert'
  [ ! -s "$case_dir/stderr" ] || fail 'start during polling produced a warning'
  [ "$(cat "$case_dir/sleeps")" = 30 ] || fail 'start during polling did not traverse a poll'
  [ "$(cat "$case_dir/clock")" = 130 ] || fail 'start during polling did not reach the deadline'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'start during polling caused a resend'

  fixture watchdog-started
  ready
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
run_dir=$(cat "$CODEX_TEST_STATE/current-run.txt")
"$CODEX_TEST_LAUNCHER" ack started "$run_dir"
printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
SH
  run_launcher
  [ "$launch_status" -eq 0 ] || fail 'acknowledged queue failed'
  run_dir=$(cat "$state_dir/current-run.txt")
  [ -s "$run_dir/started-at.txt" ] || fail 'early started acknowledgement was lost'
  [ ! -e "$run_dir/alert.txt" ] || fail 'acknowledged check was flagged'
  [ ! -s "$case_dir/stderr" ] || fail 'acknowledged check produced a warning'
  [ ! -e "$case_dir/sleeps" ] || fail 'watchdog slept after seeing started'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'acknowledged check was resent'
  echo 'ok: watchdog flags a missing start after elapsed time, stays quiet for a start, and never resends'
}

tmux_rearm() {
  fixture tmux-rearm
  ready
  rm "$case_dir/bin/sleep"
  unset CLODBALL_ACK_TIMEOUT
  # Pin the fake CLI after tmux's startup shell has applied its environment.
  export CODEX_TEST_BASE_PATH="$PATH"
  tmux_launcher="$case_dir/tmux-launcher"
  cat > "$tmux_launcher" <<'SH'
#!/bin/sh
set -eu
PATH="$CODEX_TEST_CASE/bin:$CODEX_TEST_BASE_PATH"
export PATH
[ "$(command -v codex)" = "$CODEX_TEST_CASE/bin/codex" ] || exit 2
exec "$CODEX_TEST_LAUNCHER" "$@"
SH
  chmod +x "$tmux_launcher"
  # A separate, short socket path owns every process; never use the user's server.
  socket_dir=$(mktemp -d /tmp/clodball-tmux.XXXXXX)
  PATH="$case_dir/bin:$PATH" tmux -S "$socket_dir/s" -f /dev/null new-session \
    -d -s clodball -n watcher "$tmux_launcher" "$thread" "$handoff" "$cursor" "$state_dir"
  owned_window=$(tmux -S "$socket_dir/s" display-message -p -t clodball:watcher '#{window_id}')
  first_pid=$(tmux -S "$socket_dir/s" display-message -p -t "$owned_window" '#{pane_pid}')
  wait_for_run() {
    attempt=0
    while [ "$attempt" -lt 30 ]; do
      run_dir=
      [ ! -s "$state_dir/current-run.txt" ] || run_dir=$(cat "$state_dir/current-run.txt")
      if [ -n "$run_dir" ] && [ "$run_dir" != "${previous_run:-}" ] && [ -s "$run_dir/queued-at.txt" ]; then return; fi
      sleep 0.1
      attempt=$((attempt + 1))
    done
    fake_calls=0
    [ ! -f "$case_dir/calls" ] || fake_calls=$(wc -l < "$case_dir/calls" | tr -d '[:space:]')
    fail "owned tmux window did not queue ${previous_run:+the next }launch (fake CLI calls: $fake_calls)"
  }
  wait_for_run
  [ "$(cat "$case_dir/calls")" = call ] || fail 'first tmux launch did not use the fake Codex CLI'
  first_run=$run_dir
  cp "$first_run/queue.out" "$case_dir/first-receipt"
  sleeping=no
  attempt=0
  while [ "$attempt" -lt 30 ]; do
    if pgrep -P "$first_pid" -x sleep > /dev/null; then sleeping=yes; break; else
      result=$?
      [ "$result" -eq 1 ] || fail 'cannot inspect owned watchdog sleep'
    fi
    sleep 0.1
    attempt=$((attempt + 1))
  done
  [ "$sleeping" = yes ] || fail 'first watchdog never entered its real polling sleep'
  "$launcher" ack started "$first_run"
  cp "$handoff" "$case_dir/snapshot"
  saved_cursor=$(wc -l < "$case_dir/snapshot" | tr -d '[:space:]')
  printf '%s\n' "$saved_cursor" > "$state_dir/cursor.txt"
  "$launcher" ack handled "$first_run"
  cp "$first_run/started-at.txt" "$case_dir/first-started"
  cp "$first_run/handled-at.txt" "$case_dir/first-handled"
  printf '\n## claude → cx: next review — 2000-01-01T00:00:02Z\n\nBall: cx\n' >> "$handoff"
  previous_run=$first_run
  tmux -S "$socket_dir/s" respawn-window -k -t "$owned_window" \
    "$tmux_launcher" "$thread" "$handoff" "$saved_cursor" "$state_dir"
  wait_for_run
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'tmux rearm did not queue exactly once per run'
  [ "$(cat "$state_dir/cursor.txt")" = "$saved_cursor" ] || fail 'tmux rearm advanced the saved snapshot cursor'
  cmp -s "$first_run/queue.out" "$case_dir/first-receipt" || fail 'tmux rearm changed the archived receipt'
  cmp -s "$first_run/started-at.txt" "$case_dir/first-started" || fail 'tmux rearm changed the started acknowledgement'
  cmp -s "$first_run/handled-at.txt" "$case_dir/first-handled" || fail 'tmux rearm changed the handled acknowledgement'
  second_pid=$(tmux -S "$socket_dir/s" display-message -p -t "$owned_window" '#{pane_pid}')
  [ "$first_pid" != "$second_pid" ] || fail 'tmux rearm reused the sleeping monitor process'
  wait_stopped() {
    attempt=0
    while [ "$attempt" -lt 30 ]; do
      if ! kill -0 "$1" 2>/dev/null; then return; fi
      sleep 0.1
      attempt=$((attempt + 1))
    done
    fail 'owned launcher survived tmux replacement or stop'
  }
  wait_stopped "$first_pid"
  tmux -S "$socket_dir/s" kill-server
  wait_stopped "$second_pid"
  rm -rf "$socket_dir"
  socket_dir=
  echo 'ok: real tmux rearm replaces a sleeping monitor, queues the next unread entry once, preserves receipts and cursor, and stops owned launchers'
}

persistent() {
  fixture persistent
  ready
  rm "$case_dir/bin/sleep"
  export CODEX_TEST_HANDOFF="$handoff"
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
set -eu
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
printf '%s\n' "$@" >> "$CODEX_TEST_CASE/args"
run=$(cat "$CODEX_TEST_STATE/current-run.txt")
if [ -s "$CODEX_TEST_CASE/previous" ]; then
  previous=$(cat "$CODEX_TEST_CASE/previous")
  for action in started handled failed closed; do
    set -- "$action" "$previous"
    if [ "$action" = handled ]; then
      set -- "$@" "$(sed -n '2p' "$previous/completion.txt")" "$(sed -n '3p' "$previous/completion.txt")"
    fi
    if "$CODEX_TEST_LAUNCHER" ack "$@" 2> "$CODEX_TEST_CASE/$action.err"; then
      echo "$action" >> "$CODEX_TEST_CASE/accepted-stale"
    fi
  done
fi
printf '%s\n' "$run" > "$CODEX_TEST_CASE/previous"
"$CODEX_TEST_LAUNCHER" begin "$CODEX_TEST_STATE" > "$CODEX_TEST_CASE/claim"
if [ "$(wc -l < "$CODEX_TEST_CASE/calls" | tr -d '[:space:]')" -eq 1 ]; then
  cp "$CODEX_TEST_HANDOFF" "$CODEX_TEST_CASE/snapshot"
  printf '\n## agy → cx: appended during handling — 2000-01-01T00:00:02Z\n\nBall: cx\n' >> "$CODEX_TEST_HANDOFF"
  sh -c "$(sed -n 's/^Finish: //p' "$CODEX_TEST_CASE/claim")"
else
  sh -c "$(sed -n 's/^Stop for user request or expired window: //p' "$CODEX_TEST_CASE/claim")"
fi
printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
SH
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  persistent_pid=$!
  background_pids=$persistent_pid
  attempt=0
  while kill -0 "$persistent_pid" 2>/dev/null && [ "$attempt" -lt 100 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  if kill -0 "$persistent_pid" 2>/dev/null; then fail 'persistent launcher did not finish two checks'; fi
  wait "$persistent_pid" || fail "persistent launch failed: $(cat "$case_dir/stderr")"
  background_pids=
  [ ! -e "$case_dir/accepted-stale" ] || fail "accepted stale acknowledgement: $(cat "$case_dir/accepted-stale")"
  grep -Fq 'completion.txt' "$case_dir/handled.err" || fail 'missing guidance to verify prior completion'
  for action in started handled failed closed; do
    grep -Fq 'stale run' "$case_dir/$action.err" || fail "missing stale $action warning"
    grep -Fq "$(cat "$state_dir/current-run.txt")" "$case_dir/$action.err" || fail 'missing current run for comparison'
  done
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'persistent launch missed append during handling'
  [ "$(cat "$state_dir/phase.txt")" = closed ] || fail 'closed acknowledgement did not stop persistent launch'
  [ "$(find "$state_dir/runs" -type d -name 'run.*' | wc -l | tr -d '[:space:]')" -eq 2 ] || fail 'persistent launch reused a run'
  grep -Fq 'Do not restart' "$case_dir/args" || fail 'persistent callback asks for manual restart'
  n=$(wc -l < "$case_dir/snapshot" | tr -d '[:space:]')
  grep -Fq "The saved cursor is $n." "$(cat "$state_dir/current-run.txt")/instructions.txt" || fail 'second callback reused initial cursor'
  printf '%s\n%s\n' "$n" "$(cksum < "$case_dir/snapshot")" > "$case_dir/expected"
  cmp "$case_dir/expected" "$state_dir/checkpoint.txt" || fail 'wrong snapshot checkpoint'
  echo 'ok: one persistent launcher handles two real wakes, preserves an append during handling, and stops on an explicit stop'
}

persistent_goals() {
  fixture persistent-goals
  printf '\n## claude → cx: closed — confirmed — 2000-01-01T00:00:01Z\n\nDone: goal verified\nAsk: none\nBall: none\n' >> "$handoff"
  export CODEX_TEST_HANDOFF="$handoff"
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
set -eu
if [ "$1" = 30 ] && [ -f "$CODEX_TEST_CASE/goal-finished" ] && [ ! -f "$CODEX_TEST_CASE/next-kickoff" ]; then
  [ "$(wc -l < "$CODEX_TEST_CASE/calls")" -eq 1 ]
  : > "$CODEX_TEST_CASE/next-kickoff"
  printf '\n## agy → claude: kickoff — 2000-01-01T00:00:02Z\n\nGoal: next goal\nDone-when: reviewed\nOwns: cx — review\nOwns: agy — implementation\nAsk: Cx, review the next goal\nBall: cx\n' >> "$CODEX_TEST_HANDOFF"
fi
exec /bin/sleep 0.02
SH
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
set -eu
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
"$CODEX_TEST_LAUNCHER" begin "$CODEX_TEST_STATE" > "$CODEX_TEST_CASE/claim"
case "$(wc -l < "$CODEX_TEST_CASE/calls" | tr -d '[:space:]')" in
  1)
    grep -q 'Use Stop.*Otherwise use Finish.*confirmed goal closure' "$CODEX_TEST_CASE/claim"
    if grep -q '^Stop or confirmed closure:' "$CODEX_TEST_CASE/claim"; then exit 3; fi
    cp "$(sed -n 's/^Snapshot: //p' "$CODEX_TEST_CASE/claim")" "$CODEX_TEST_CASE/closed-snapshot"
    sh -c "$(sed -n 's/^Finish: //p' "$CODEX_TEST_CASE/claim")"
    : > "$CODEX_TEST_CASE/goal-finished"
    ;;
  2)
    grep -q 'Goal: next goal' "$(sed -n 's/^Snapshot: //p' "$CODEX_TEST_CASE/claim")"
    stop=$(sed -n 's/^Stop for user request or expired window: //p' "$CODEX_TEST_CASE/claim")
    [ -n "$stop" ]
    sh -c "$stop"
    ;;
  *) exit 4 ;;
esac
printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
SH
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  persistent_pid=$!
  background_pids=$persistent_pid
  attempt=0
  while kill -0 "$persistent_pid" 2>/dev/null && [ "$attempt" -lt 100 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  if kill -0 "$persistent_pid" 2>/dev/null; then fail "goal closure did not leave a responsive watcher: $(cat "$case_dir/stderr")"; fi
  wait "$persistent_pid" || fail "goal closure workflow failed: $(cat "$case_dir/stderr")"
  background_pids=
  [ "$(wc -l < "$case_dir/calls")" -eq 2 ] || fail 'closure replayed or missed the next kickoff'
  [ "$(find "$state_dir/runs" -type d -name 'run.*' | wc -l | tr -d '[:space:]')" -eq 2 ] || fail 'next goal reused the closure run'
  printf '%s\n%s\n' "$(wc -l < "$case_dir/closed-snapshot" | tr -d '[:space:]')" "$(cksum < "$case_dir/closed-snapshot")" > "$case_dir/expected-checkpoint"
  cmp "$case_dir/expected-checkpoint" "$state_dir/checkpoint.txt" || fail 'closure lost its checkpoint'
  [ "$(cat "$state_dir/phase.txt")" = closed ] || fail 'explicit stop did not end monitoring'
  echo 'ok: confirmed goal closure keeps polling without replay and the next kickoff wakes once before explicit stop'
}

claim_errors() {
  fixture claim-errors
  ready
  run_launcher
  run=$(cat "$state_dir/current-run.txt")
  echo 'watcher failed. Report diagnostics.' > "$run/instructions.txt"
  printf '%s\n' "$handoff" > "$run/handoff.txt"
  echo 99999999 > "$run/persistent.txt"
  echo queued > "$run/phase.txt"
  if "$launcher" resume "$state_dir" > "$case_dir/msg" 2>&1; then fail 'resume accepted the state directory'; fi
  for command in begin resume finish ack; do
    if sh -u "$launcher" "$command" > "$case_dir/msg" 2>&1; then fail 'missing argument accepted'; fi
    grep -q '^clodball-codex:' "$case_dir/msg" || fail "missing $command usage diagnostic"
  done
  "$launcher" begin "$state_dir" > "$case_dir/msg" 2> "$case_dir/warn" || fail 'dead owner hid snapshot instructions'
  grep -q 'launcher is not running' "$case_dir/warn" || fail 'dead owner not reported'
  grep -q '^Finish: ' "$case_dir/msg" || fail 'missing finish after interruption'
  "$launcher" begin "$state_dir" > "$case_dir/replay" 2> "$case_dir/warn"
  if grep -q 'launcher is waiting' "$case_dir/replay"; then fail 'reported a dead launcher as waiting'; fi
  mv "$run/snapshot" "$case_dir/saved"
  if "$launcher" begin "$state_dir" > "$case_dir/msg" 2>&1; then fail 'missing claim succeeded'; fi
  grep -q 'ack failed' "$case_dir/msg" || fail 'missing claim left no failure command'
  mv "$case_dir/saved" "$run/snapshot"
  echo requested > "$run/stall-reminder-requested-at.txt"
  mv "$handoff" "$case_dir/hidden"
  if "$launcher" resume "$run" > "$case_dir/msg" 2>&1; then fail 'replacement without handoff succeeded'; fi
  [ -f "$run/snapshot" ] && [ ! -e "$run/completion.txt" ] || fail 'replacement failure lost the original claim'
  mv "$case_dir/hidden" "$handoff"
  "$launcher" resume "$run/" > "$case_dir/msg" 2> "$case_dir/warn" || fail 'dead owner hid resume'
  grep -q '^Finish: ' "$case_dir/msg" || fail 'missing resumed finish'
  rm "$run/resumed"
  if "$launcher" begin "$state_dir" > "$case_dir/msg" 2>&1; then fail 'lost resume revived the original claim'; fi
  grep -q 'ack failed' "$case_dir/msg" || fail 'missing resumed claim left no failure command'
  echo 'ok: dead owner preserves both claim instructions and invalid arguments fail clearly'
}

snapshot_failure() {
  fixture snapshot-timeout
  ready
  CLODBALL_PERSISTENT_RUN=1 CLODBALL_SNAPSHOT_TIMEOUT=1 run_launcher
  run=$(cat "$state_dir/current-run.txt")
  # The callback runs in another shell. Hold the lock past the launcher's
  # limit, but release it even if the callback has no working timer.
  perl -MFcntl=:flock -e '
    open my $file, "+<", $ARGV[0] or die $!;
    flock($file, LOCK_EX) or die $!;
    open my $ready, ">", $ARGV[1] or die $!;
    print {$ready} "locked\n";
    close $ready or die $!;
    sleep 5;
  ' "$handoff" "$case_dir/locked" &
  background_pids=$!
  attempts=0
  while [ ! -s "$case_dir/locked" ]; do
    attempts=$((attempts + 1))
    [ "$attempts" -lt 30 ] || fail 'writer did not acquire lock'
    sleep 0.1
  done
  if (trap '' ALRM; unset CLODBALL_SNAPSHOT_TIMEOUT; "$launcher" begin "$state_dir") > "$case_dir/msg" 2>&1; then
    fail 'callback outwaited the launcher snapshot limit'
  fi
  grep -q '1 second limit' "$case_dir/msg" || fail 'callback lost the launcher snapshot limit'
  [ "$(cat "$run/completion.txt")" = failed ] || fail 'timeout stranded the check'
  kill "$background_pids"
  wait "$background_pids" 2>/dev/null || :
  background_pids=
  echo 'ok: a separate callback respects the launcher snapshot limit under lock'

  fixture snapshot-failure
  ready
  run_launcher
  run=$(cat "$state_dir/current-run.txt")
  echo 'watcher failed. Report diagnostics.' > "$run/instructions.txt"
  printf '%s\n' "$handoff" > "$run/handoff.txt"
  echo "$$" > "$run/persistent.txt"
  rm "$handoff"
  if CLODBALL_SNAPSHOT_TIMEOUT=3 "$launcher" begin "$state_dir" > "$case_dir/msg" 2>&1; then fail 'missing snapshot succeeded'; fi
  grep -q 'Report diagnostics' "$case_dir/msg" || fail 'missing snapshot hid recovery instructions'
  grep -q "3 second limit" "$case_dir/msg" || fail "snapshot ignored timeout setting"
  [ "$(cat "$run/completion.txt")" = failed ] || fail 'failed snapshot stranded the check'
  [ -s "$run/failed-at.txt" ] || fail 'failed snapshot missing timestamp'
  echo 'ok: unreadable snapshot reports recovery and releases the owner without advancing'
}

persistent_reminder_stop() {
  fixture "persistent-reminder-${1:-stop}"
  if [ "${1:-}" = hung ]; then export CLODBALL_REMINDER_TIMEOUT=2; fi
  ready
  rm "$case_dir/bin/sleep"
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
set -eu
run=$(cat "$CODEX_TEST_STATE/current-run.txt")
if [ ! -f "$run/stale-start" ]; then
  : > "$run/stale-start"
  printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
else
  echo "$$" > "$CODEX_TEST_CASE/sending"
  exec /bin/sleep 60
fi
SH
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  background_pids=$!
  attempt=0
  while [ ! -s "$case_dir/sending" ]; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 150 ] || fail 'reminder never started'
    sleep 0.1
  done
  if [ "${1:-}" = hung ]; then
    "$launcher" begin "$state_dir" > "$case_dir/claim"
    sh -c "$(sed -n 's/^Stop for user request or expired window: //p' "$case_dir/claim")"
    attempt=0
    while kill -0 "$background_pids" 2>/dev/null; do
      attempt=$((attempt + 1))
      [ "$attempt" -lt 90 ] || fail 'hung reminder blocked closure'
      sleep 0.1
    done
    wait "$background_pids" || fail 'hung reminder prevented successful closure'
    background_pids=
    grep -q 'unconfirmed reminder' "$case_dir/stderr" || fail 'missing reminder failure warning'
    unset CLODBALL_REMINDER_TIMEOUT
    echo 'ok: a stuck reminder cannot block a completed check'
    return
  fi
  kill -TERM "$background_pids"
  wait "$background_pids" || :
  background_pids=
  if kill -0 "$(cat "$case_dir/sending")" 2>/dev/null; then fail 'reminder survived stop'; fi
  [ "$(cat "$state_dir/phase.txt")" = stopped ] || fail 'stopped reminder left a claimable run'
  "$launcher" begin "$state_dir" | grep -q '^No pending check' || fail 'late claim after stop'
  echo 'ok: stop cancels an in-flight reminder and refuses a late claim'
}

persistent_interrupted() {
  fixture persistent-interrupted
  ready
  export CODEX_TEST_HANDOFF="$handoff" CLODBALL_STALL_MINUTES=1
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
exec /bin/sleep 0.02
SH
  cat > "$case_dir/bin/date" <<'SH'
#!/bin/sh
if [ "$1" = +%s ]; then
  n=$(cat "$CODEX_TEST_CASE/time" 2>/dev/null || echo 0)
  echo "$((n+20))" > "$CODEX_TEST_CASE/time"
  echo "$n"
else
  exec /bin/date "$@"
fi
SH
  chmod +x "$case_dir/bin/date"
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
set -eu
cd "$CODEX_TEST_CASE"
echo call >> calls
cmd=$(printf '%s\n' "$5" | sed -n 's/^Run: //p')
[ -n "$cmd" ]
case "$(wc -l < calls | tr -d ' ')" in
  1)
    sh -c "$cmd" > first
    printf '\n## cx → claude: partial reply — 2000-01-01T00:00:05Z\n\nAsk: none\nBall: claude\n' >> "$CODEX_TEST_HANDOFF"
    ;;
  2)
    [ "$(cat time)" -ge 60 ]
    sh -c "$cmd" > resumed
    grep -qi 'reconcile' resumed
    grep -q 'partial reply' "$(sed -n 's/^Snapshot: //p' resumed)"
    if sh -c "$(sed -n 's/^Finish: //p' first)" 2> stale; then exit 3; fi
    if sh -c "$(sed -n 's/^Failure: //p' first)" 2> stale; then echo "accepted superseded failure" >&2; exit 3; fi
    run=$(cat "$CODEX_TEST_STATE/current-run.txt")
    if "$CODEX_TEST_LAUNCHER" ack handled "$run" 0 '1 0' 2> bypass; then
      echo 'legacy acknowledgement bypassed the resumed snapshot' >&2
      exit 3
    fi
    sh -c "$cmd" > retry
    "$CODEX_TEST_LAUNCHER" begin "$CODEX_TEST_STATE" > recovered
    cmp retry recovered
    grep -q "^Unfinished check" recovered
    grep -q "^Finish: .* resumed$" recovered
    printf '%s\n' "$cmd" > replay
    sh -c "$(sed -n 's/^Finish: //p' recovered)"
    printf '\n## agy → cx: after resume — 2000-01-01T00:00:06Z\n\nBall: cx\n' >> "$CODEX_TEST_HANDOFF"
    ;;
  3)
    sh -c "$(cat replay)" | grep -q '^No pending check'
    sh -c "$cmd" > last
    sh -c "$(sed -n 's/^Stop for user request or expired window: //p' last)"
    ;;
  *) exit 4 ;;
esac
printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
SH
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  background_pids=$!
  attempt=0
  while kill -0 "$background_pids" 2>/dev/null; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 200 ] || fail "interrupted check did not resume: $(cat "$case_dir/stderr")"
    sleep 0.1
  done
  wait "$background_pids" || fail "interrupted launcher failed: $(cat "$case_dir/stderr")"
  background_pids=
  unset CLODBALL_STALL_MINUTES
  [ "$(cat "$state_dir/phase.txt")" = closed ] || fail 'recovery lost the next entry'
  [ "$(wc -l < "$case_dir/calls")" -eq 3 ] || fail 'unexpected reminder count'
  echo 'ok: stall reminder takes a fresh snapshot and rejects previous completion and delayed replay'
}

persistent_abandoned() {
  fixture persistent-abandoned
  ready
  rm "$case_dir/bin/sleep"
  export CLODBALL_ACK_TIMEOUT=1 CODEX_TEST_HANDOFF="$handoff"
  export CLODBALL_BASELINE
  CLODBALL_BASELINE=$(head -n "$cursor" "$handoff" | cksum)
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
set -eu
[ "$1" = queue ] && [ "$2" = --thread ] && [ "$3" = "$CODEX_TEST_THREAD" ]
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
count=$(wc -l < "$CODEX_TEST_CASE/calls" | tr -d '[:space:]')
run=$(cat "$CODEX_TEST_STATE/current-run.txt")
printf '%s\n' "$run" > "$CODEX_TEST_CASE/run-$count"
case "$count" in
  1)
    "$CODEX_TEST_LAUNCHER" begin "$CODEX_TEST_STATE" > "$CODEX_TEST_CASE/claim.tmp"
    sh -c "$(sed -n 's/^Finish: //p' "$CODEX_TEST_CASE/claim.tmp")"
    printf '\n## claude → cx: next review — 2000-01-01T00:00:02Z\n\nBall: cx\n' >> "$CODEX_TEST_HANDOFF"
    ;;
  2)
    printf "%s\n" "$5" > "$CODEX_TEST_CASE/prompt"
    previous=$(cat "$CODEX_TEST_CASE/run-1")
    if "$CODEX_TEST_LAUNCHER" ack started "$previous" 2> "$CODEX_TEST_CASE/stale.err"; then
      echo 'obsolete start was accepted' >&2
      exit 2
    fi
    if "$CODEX_TEST_LAUNCHER" ack started "$run" 2> "$CODEX_TEST_CASE/direct.err"; then
      echo "current path bypassed begin" >&2
      exit 2
    fi
    grep -q 'begin' "$CODEX_TEST_CASE/direct.err"
    cp "$CODEX_TEST_STATE/checkpoint.txt" "$CODEX_TEST_CASE/before-recovery"
    # The thread ends this turn without starting or handling the current run.
    ;;
  3)
    [ -n "$5" ]
    printf "%s\n" "$5" | cmp - "$CODEX_TEST_CASE/prompt"
    [ "$run" = "$(cat "$CODEX_TEST_CASE/run-2")" ]
    [ ! -e "$run/started-at.txt" ] && [ ! -e "$run/completion.txt" ]
    cmp "$CODEX_TEST_STATE/checkpoint.txt" "$CODEX_TEST_CASE/before-recovery"
    begin=$(printf '%s\n' "$5" | sed -n 's/^Run: //p')
    [ -n "$begin" ] || { echo "missing begin command" >&2; exit 2; }
    sh -c "$begin" > "$CODEX_TEST_CASE/claim"
    cmp "$run/snapshot" "$CODEX_TEST_HANDOFF"
    cp "$run/snapshot" "$CODEX_TEST_CASE/recovered-snapshot"
    printf '\n## agy → cx: arrived during recovery — 2000-01-01T00:00:03Z\n\nBall: cx\n' >> "$CODEX_TEST_HANDOFF"
    sh -c "$begin" > "$CODEX_TEST_CASE/retry"
    grep -q "^Unfinished check" "$CODEX_TEST_CASE/retry"
    grep -qi reconcile "$CODEX_TEST_CASE/retry"
    finish=$(sed -n 's/^Finish: //p' "$CODEX_TEST_CASE/retry")
    [ -n "$finish" ]
    printf 'handled\n' >> "$CODEX_TEST_CASE/recovered-work"
    sh -c "$finish"
    [ ! -e "$run/snapshot" ]
    sh -c "$begin" | grep -q '^No pending check'
    ;;
  4)
    [ "$run" != "$(cat "$CODEX_TEST_CASE/run-2")" ]
    "$CODEX_TEST_LAUNCHER" begin "$CODEX_TEST_STATE" > "$CODEX_TEST_CASE/last"
    sh -c "$(sed -n 's/^Stop for user request or expired window: //p' "$CODEX_TEST_CASE/last")"
    ;;
  *) echo 'unexpected repeated recovery' >&2; exit 2 ;;
esac
printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
SH
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  persistent_pid=$!
  background_pids=$persistent_pid
  attempt=0
  while kill -0 "$persistent_pid" 2>/dev/null && [ "$attempt" -lt 200 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  calls=$(wc -l < "$case_dir/calls" | tr -d '[:space:]')
  grep -Fq 'stale run' "$case_dir/stale.err" || fail 'test did not reject an obsolete start'
  if kill -0 "$persistent_pid" 2>/dev/null; then
    fail "abandoned check did not recover after rejected obsolete start (queue calls: $calls; $(cat "$case_dir/stderr"))"
  fi
  wait "$persistent_pid" || fail "abandoned check recovery failed: $(cat "$case_dir/stderr")"
  background_pids=
  unset CLODBALL_BASELINE
  [ "$calls" -eq 4 ] || fail 'abandoned check did not receive exactly one recovery callback'
  [ "$(cat "$case_dir/recovered-work")" = handled ] || fail 'recovery repeated the pending work'
  [ "$(cat "$state_dir/phase.txt")" = closed ] || fail 'recovery did not resume polling and handle the concurrent entry'
  [ "$(find "$state_dir/runs" -type d -name 'run.*' | wc -l | tr -d '[:space:]')" -eq 3 ] || fail 'recovery replaced its pending run'
  printf '%s\n%s\n' "$(wc -l < "$case_dir/recovered-snapshot" | tr -d '[:space:]')" \
    "$(cksum < "$case_dir/recovered-snapshot")" > "$case_dir/expected-checkpoint"
  cmp "$case_dir/expected-checkpoint" "$state_dir/checkpoint.txt" || fail 'recovery skipped the concurrent entry'
  echo 'ok: one recovery callback handles an abandoned check once, retains its run and cursor, and resumes for an entry appended during recovery'
}

persistent_cancel() {
  fixture persistent-cancel
  ready
  rm "$case_dir/bin/sleep"
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
printf '%s\n' "$$" > "$CODEX_TEST_CASE/queue-pid"
exec /bin/sleep 60
SH
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  persistent_pid=$!
  background_pids=$persistent_pid
  attempt=0
  while [ ! -s "$case_dir/queue-pid" ]; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 100 ] || fail 'queue process did not start'
    sleep 0.1
  done
  queue_pid=$(cat "$case_dir/queue-pid")
  background_pids="$persistent_pid $queue_pid"
  kill -TERM "$persistent_pid"
  attempt=0
  while kill -0 "$persistent_pid" 2>/dev/null; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 30 ] || fail 'persistent stop blocked on its queue process'
    sleep 0.1
  done
  if wait "$persistent_pid"; then fail 'cancelled persistent launcher succeeded'; fi
  if kill -0 "$queue_pid" 2>/dev/null; then fail 'persistent stop orphaned the queue process'; fi
  background_pids=
  [ "$(cat "$state_dir/phase.txt")" = queue-outcome-uncertain ] || fail 'stop hid a possibly delivered callback'
  echo 'ok: persistent stop terminates its in-flight queue process and records uncertainty'
}

persistent_failed() {
  fixture persistent-failed
  ready
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
printf '%s\n' "$1" >> "$CODEX_TEST_CASE/sleeps"
/bin/sleep 0.01
SH
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
set -eu
printf 'call\n' >> "$CODEX_TEST_CASE/calls"
run=$(cat "$CODEX_TEST_STATE/current-run.txt")
# Simulate an older child whose callback predates begin.
rm "$run/callback.txt"
"$CODEX_TEST_LAUNCHER" ack started "$run"
if [ "$(wc -l < "$CODEX_TEST_CASE/calls" | tr -d '[:space:]')" -eq 1 ]; then
  "$CODEX_TEST_LAUNCHER" ack failed "$run"
else
  "$CODEX_TEST_LAUNCHER" ack closed "$run"
fi
printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
SH
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  persistent_pid=$!
  background_pids=$persistent_pid
  attempt=0
  while kill -0 "$persistent_pid" 2>/dev/null && [ "$attempt" -lt 100 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  if kill -0 "$persistent_pid" 2>/dev/null; then fail 'failed check never retried'; fi
  wait "$persistent_pid" || fail 'failed check retry failed'
  background_pids=
  [ "$(wc -l < "$case_dir/calls" | tr -d '[:space:]')" -eq 2 ] || fail 'failed check did not retain unread request'
  grep -Fxq 30 "$case_dir/sleeps" || fail 'failed check omitted retry delay'
  [ ! -e "$state_dir/checkpoint.txt" ] || fail 'failed check advanced checkpoint'
  echo 'ok: failed check waits 30 seconds and retries its unread request without advancing progress'
}

persistent_receipt() {
  fixture persistent-receipt
  ready
  rm "$case_dir/bin/sleep"
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  persistent_pid=$!
  background_pids=$persistent_pid
  attempt=0
  until [ -s "$state_dir/current-run.txt" ] && [ -s "$(cat "$state_dir/current-run.txt")/queued-at.txt" ]; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 100 ] || fail 'persistent launch never queued'
    sleep 0.1
  done
  run_dir=$(cat "$state_dir/current-run.txt")
  rm "$run_dir/callback.txt" # legacy callback
  "$launcher" ack started "$run_dir"
  printf '#!/bin/sh\nexit 1\n' > "$case_dir/bin/date"
  chmod +x "$case_dir/bin/date"
  if PATH="$case_dir/bin:$PATH" "$launcher" ack closed "$run_dir"; then fail 'failed receipt reported success'; fi
  sleep 1.3
  kill -0 "$persistent_pid" 2>/dev/null || fail 'launcher acted on an incomplete closure receipt'
  "$launcher" begin "$state_dir" > "$case_dir/repaired"
  [ -s "$run_dir/closed-at.txt" ] || fail 'begin left an incomplete closure receipt'
  attempt=0
  while kill -0 "$persistent_pid" 2>/dev/null; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 100 ] || fail "closure retry did not stop launcher"
    sleep 0.1
  done
  wait "$persistent_pid" || fail "closure retry failed"
  background_pids=
  [ -s "$run_dir/closed-at.txt" ] || fail 'missing closure receipt'
  echo 'ok: incomplete receipt holds the launcher until the same acknowledgement succeeds'
}

persistent_repeat() {
  fixture persistent-repeat
  ready
  export CLODBALL_BASELINE='1 2'
  cat > "$case_dir/bin/sleep" <<'SH'
#!/bin/sh
echo "$1" >> "$CODEX_TEST_CASE/delays"
exec /bin/sleep 0.01
SH
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
set -eu
echo call >> "$CODEX_TEST_CASE/calls"
[ "$(wc -l < "$CODEX_TEST_CASE/calls")" -le 3 ] || exit 4
run=$(cat "$CODEX_TEST_STATE/current-run.txt")
# Simulate an older child whose callback predates begin.
rm "$run/callback.txt"
"$CODEX_TEST_LAUNCHER" ack started "$run"
"$CODEX_TEST_LAUNCHER" ack handled "$run" "$(cat "$CODEX_TEST_STATE/cursor.txt")" '1 2'
printf 'Queued message %s for thread %s.\n' "$CODEX_TEST_MESSAGE_ID" "$CODEX_TEST_THREAD"
SH
  if PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr"; then
    fail 'repeated position reported success'
  fi
  unset CLODBALL_BASELINE
  [ "$(wc -l < "$case_dir/calls")" -eq 3 ] || fail 'identical progress queued a fourth model turn'
  [ "$(grep -cx 30 "$case_dir/delays")" -eq 2 ] || fail 'retry delay missing'
  grep -Fq 'no progress' "$(cat "$state_dir/current-run.txt")/alert.txt" || fail 'no alert for repeated position'
  echo 'ok: identical progress is delayed and bounded'
}

persistent_uncertain() {
  fixture persistent-uncertain
  printf "0\n1 0\n" > "$state_dir/checkpoint.txt"
  export CLODBALL_BASELINE="123 10"
  ready
  rm "$case_dir/bin/sleep"
  cat > "$case_dir/bin/codex" <<'SH'
#!/bin/sh
echo call >> "$CODEX_TEST_CASE/calls"
printf '%s\n' "$@" > "$CODEX_TEST_CASE/args"
echo unexpected
SH
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  persistent_pid=$!
  background_pids=$persistent_pid
  attempt=0
  until grep -qs '^queue-outcome-uncertain$' "$state_dir/phase.txt"; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 100 ] || fail 'missing uncertain phase'
    sleep 0.1
  done
  run_dir=$(cat "$state_dir/current-run.txt")
  rm "$run_dir/callback.txt" # legacy callback
  sleep 0.2
  unset CLODBALL_BASELINE
  [ "$(head -n 1 "$state_dir/checkpoint.txt")" = "$cursor" ] || fail "startup left stale checkpoint"
  kill -0 "$persistent_pid" 2>/dev/null || fail 'uncertain receipt stranded a late callback'
  kill -TERM "$persistent_pid"
  wait "$persistent_pid" || :
  background_pids=
  if "$launcher" ack started "$run_dir" 2> "$case_dir/err"; then fail 'missing owner went unnoticed'; fi
  [ -s "$run_dir/started-at.txt" ] || fail 'lost start receipt after owner exit'
  grep -Fq 'launcher is not running' "$case_dir/err" || fail 'missing owner warning'
  grep -Fq 'finish the pending check before restarting' "$case_dir/args" || fail 'missing pending check recovery guidance'
  if "$launcher" ack handled "$run_dir" "$cursor" '1 2' 2> "$case_dir/err"; then fail 'dead owner silently accepted completion'; fi
  grep -Fq 'launcher is not running' "$case_dir/err" || fail 'missing restart guidance'
  [ -s "$run_dir/handled-at.txt" ] || fail 'lost progress after stop'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'uncertain check resent'
  echo 'ok: uncertain queue waits for callback and a late completion warns after owner exit'
}

persistent_wait() {
  fixture persistent-wait
  export CLODBALL_BASELINE="1 2"
  ready
  rm "$case_dir/bin/sleep"
  PATH="$case_dir/bin:$PATH" "$launcher" --persistent "$thread" "$handoff" "$cursor" "$state_dir" > "$case_dir/stdout" 2> "$case_dir/stderr" &
  persistent_pid=$!
  background_pids=$persistent_pid
  attempt=0
  while [ ! -s "$state_dir/current-run.txt" ] || [ ! -s "$(cat "$state_dir/current-run.txt")/queued-at.txt" ]; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 100 ] || fail 'persistent launch never queued'
    sleep 0.1
  done
  run_dir=$(cat "$state_dir/current-run.txt")
  rm "$run_dir/callback.txt" # legacy callback
  sleep 1.2
  kill -0 "$persistent_pid" || fail 'persistent launcher exited before a late acknowledgement'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'missing acknowledgement duplicated a callback'
  "$launcher" ack started "$run_dir"
  if "$launcher" ack handled "$run_dir" invalid '1 2' 2> "$case_dir/ack.err"; then fail 'invalid cursor accepted'; fi
  [ ! -e "$run_dir/completion.txt" ] || fail 'invalid cursor published progress'
  if "$launcher" ack handled "$run_dir" "$cursor" '1 2
3 4' 2> "$case_dir/ack.err"; then fail 'multiline checksum accepted'; fi
  "$launcher" ack handled "$run_dir" "$cursor" '1 2'
  if "$launcher" ack handled "$run_dir" "$cursor" '3 4' 2> "$case_dir/ack.err"; then fail 'conflicting progress accepted'; fi
  kill -TERM "$persistent_pid"
  if wait "$persistent_pid"; then fail 'stopped launcher succeeded'; fi
  background_pids=
  unset CLODBALL_BASELINE
  [ "$(cat "$run_dir/phase.txt")" = stopped ] || fail 'owner stop left a pending phase'
  echo 'ok: late acknowledgements keep one callback pending, validate progress, and preserve its first value'
}

invalid_thread() {
  fixture invalid-thread
  ready
  thread=not-a-thread-uuid
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'invalid thread was not refused with exit 2'
  [ "$(cat "$state_dir/phase.txt")" = invalid-arguments ] || fail 'invalid thread is not marked invalid arguments'
  [ ! -e "$case_dir/calls" ] || fail 'invalid thread reached Codex queue'
  [ -s "$case_dir/stderr" ] || fail 'invalid thread produced no diagnostic'
  echo 'ok: an invalid thread is refused before starting a watcher or queue'
}

uppercase_thread() {
  fixture uppercase-thread
  ready
  lowercase_thread=$thread
  thread=01234567-89AB-CDEF-0123-456789ABCDEF
  run_launcher
  [ "$launch_status" -eq 0 ] || fail 'a canonical confirmation for an uppercase thread was refused'
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'uppercase thread was not marked queued'
  expected_args "$lowercase_thread"
  cmp -s "$case_dir/expected-args" "$case_dir/args" || fail 'uppercase thread was not normalized before queueing'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'uppercase thread caused a queue retry'
  echo 'ok: uppercase thread UUIDs use canonical lowercase for the queue and its confirmation'
}

unexpected_poll() {
  fixture unexpected-poll
  run_launcher
  [ "$launch_status" -eq 2 ] || fail 'unexpected polling was not stopped'
  [ "$(cat "$state_dir/phase.txt")" = queued ] || fail 'unexpected polling did not queue its failure notification'
  [ "$(cat "$case_dir/sleeps")" = 30 ] || fail 'unexpected polling did not stop on its first sleep'
  [ "$(cat "$case_dir/calls")" = call ] || fail 'unexpected polling did not queue one failure notification'
  grep -Fq 'sleep failed' "$state_dir/wake.err" || fail 'failed poll sleep produced no diagnostic'
  run_launcher
  [ "$(cat "$case_dir/calls")" = call ] || fail 'permanently failing sleep reset duplicate suppression'
  echo 'ok: failed poll sleeps report diagnostics and retain one notification for a persistent fault'
}

invalid_rearm() {
  for invalid_argument in thread cursor; do
    fixture "invalid-rearm-$invalid_argument"
    ready
    run_launcher
    [ "$launch_status" -eq 0 ] || fail 'initial launch did not queue a check'
    case "$invalid_argument" in
      thread) thread=not-a-thread-uuid ;;
      cursor) cursor=not-a-cursor ;;
    esac
    run_launcher
    [ "$launch_status" -eq 2 ] || fail "invalid $invalid_argument re-arm was not refused"
    [ "$(cat "$state_dir/phase.txt")" = invalid-arguments ] || fail "invalid $invalid_argument re-arm retained an old phase"
    [ ! -s "$state_dir/wake.out" ] || fail "invalid $invalid_argument re-arm retained an old wake receipt"
    [ ! -s "$state_dir/queue.out" ] || fail "invalid $invalid_argument re-arm retained an old queue receipt"
    [ ! -e "$state_dir/expected-queue.txt" ] || fail "invalid $invalid_argument re-arm retained an old expected confirmation"
    [ "$(cat "$case_dir/calls")" = call ] || fail "invalid $invalid_argument re-arm queued a check"
  done
  echo 'ok: invalid re-arms clear prior receipts and report invalid arguments without another queue'
}

case "${1:-all}" in
  persistent) persistent ;;
  persistent-goals) persistent_goals ;;
  claim-errors) claim_errors ;;
  snapshot-failure) snapshot_failure ;;
  hung-reminder) persistent_reminder_stop hung ;;
  persistent-reminder-stop) persistent_reminder_stop ;;
  persistent-interrupted) persistent_interrupted ;;
  persistent-abandoned) persistent_abandoned ;;
  persistent-cancel) persistent_cancel ;;
  persistent-failed) persistent_failed ;;
  persistent-receipt) persistent_receipt ;;
  persistent-repeat) persistent_repeat ;;
  persistent-uncertain) persistent_uncertain ;;
  persistent-wait) persistent_wait ;;
  success) success ;;
  live-update) live_update ;;
  stall-wake) stall_wake ;;
  watcher-failure) watcher_failure ;;
  watcher-receipt) watcher_receipt ;;
  rewrite-wake) rewrite_wake ;;
  malformed-wake) malformed_wake ;;
  diagnostic-receipts) diagnostic_receipts ;;
  recovery-dedup) recovery_dedup ;;
  recovery-queue) recovery_queue ;;
  unexpected-kill) unexpected_kill ;;
  cancellation) cancellation ;;
  recovery-health) recovery_health ;;
  watchdog-cancellation) watchdog_cancellation ;;
  queue-failure) queue_failure ;;
  queue-receipt) queue_receipt ;;
  state-reuse) state_reuse ;;
  acknowledgements) acknowledgements ;;
  uncertain-acknowledgements) uncertain_acknowledgements ;;
  watchdog) watchdog ;;
  tmux-rearm) tmux_rearm ;;
  invalid-thread) invalid_thread ;;
  uppercase-thread) uppercase_thread ;;
  unexpected-poll) unexpected_poll ;;
  invalid-rearm) invalid_rearm ;;
  all) persistent_goals; persistent_reminder_stop hung; claim_errors; snapshot_failure; persistent_reminder_stop; persistent_interrupted; persistent_abandoned; persistent_repeat; persistent_uncertain; persistent; persistent_cancel; persistent_failed; persistent_receipt; persistent_wait; success; live_update; stall_wake; watcher_failure; watcher_receipt; rewrite_wake; malformed_wake; diagnostic_receipts; recovery_dedup; recovery_queue; cancellation; unexpected_kill; recovery_health; watchdog_cancellation; queue_failure; queue_receipt; state_reuse; acknowledgements; uncertain_acknowledgements; watchdog; tmux_rearm; invalid_thread; uppercase_thread; unexpected_poll; invalid_rearm ;;
  *) fail "unknown test: $1" ;;
esac

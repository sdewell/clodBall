#!/bin/sh
# Exercise the watcher through its CLI, with bounded waits and owned cleanup.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
watch=${CLODBALL_WATCH:-"$here/../skills/clodBall/scripts/clodball-watch"}
tmp=$(mktemp -d)
pid=
cleanup() {
  if [ -n "$pid" ]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  for child in ${children:-}; do
    kill "$child" 2>/dev/null || true
    wait "$child" 2>/dev/null || true
  done
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
f="$tmp/HANDOFF.md"

fixture() {
  printf '# Handoff — test\n\n## cx → claude: kickoff — 2026-01-01T00:00Z\n\nBall: claude\n' > "$f"
  cursor=$(wc -l < "$f" | tr -d ' ')
}

launch() {
  # Clear the previous receipt before the child can race with wake().
  : > "$tmp/out"
  (
    # The output regression holds the child before it opens the receipt file.
    if [ -n "${launch_gate:-}" ]; then
      read -r _release < "$launch_gate"
    fi
    exec "$watch" "$@" > "$tmp/out"
  ) &
  pid=$!
}

start() {
  launch "$1" "$f" 1 "$cursor"
}

quiet() {
  sleep 2
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "FAIL: watcher fired on $1"
    exit 1
  fi
}

wake() {
  tries=0
  while [ ! -s "$tmp/out" ] && [ "$tries" -lt 5 ]; do
    sleep 1
    tries=$((tries + 1))
  done
  if [ ! -s "$tmp/out" ]; then
    echo "FAIL: $1"
    exit 1
  fi
  wait "$pid"
  pid=
  expected=${3:-"clodball: new entry for $2 in $f"}
  if [ "$(cat "$tmp/out")" != "$expected" ] || [ "$(wc -l < "$tmp/out" | tr -d ' ')" != 1 ]; then
    echo "FAIL: unexpected watcher output"
    cat "$tmp/out"
    exit 1
  fi
}

refused() {
  if "$watch" "$@" 2>/dev/null; then
    echo 'FAIL: invalid arguments accepted'
    exit 1
  else
    result=$?
  fi
  if [ "$result" -ne 2 ]; then
    echo "FAIL: invalid arguments exited $result instead of 2"
    exit 1
  fi
}

baseline() {
  fixture
  refused nobody "$f" 1 "$cursor"
  refused claude "$tmp/missing" 1 "$cursor"
  refused claude "$f"
  refused claude "$f" 1 "$cursor" extra
  refused claude "$f" 1 -1
  refused claude "$f" 1 invalid
  refused claude "$f" 0 "$cursor"
  refused claude "$f" invalid "$cursor"
  start claude
  sleep 1
  printf '\n## cx → claude: progress — 2026-01-01T00:05Z\n\nAsk: none\nBall: cx\n' >> "$f"
  quiet 'peer progress with Ball: cx'
  printf '\n## cx → claude: review — 2026-01-01T00:10Z\n\nBall: claude\n' >> "$f"
  wake 'Ball: claude did not wake claude' claude
  cursor=$(wc -l < "$f" | tr -d ' ')
  start cx
  sleep 1
  printf '\n## claude → cx: closed — confirmed — 2026-01-01T00:15Z\n\nBall: none\n' >> "$f"
  wake 'Ball: none did not wake cx' cx
  cursor=$(wc -l < "$f" | tr -d ' ')
  start agy
  sleep 1
  printf '\n## cx → agy: handoff — 2026-01-01T00:20Z\n\nBall: agy\n' >> "$f"
  wake 'Ball: agy did not wake agy' agy
  cursor=$(wc -l < "$f" | tr -d ' ')
  start agy
  sleep 1
  printf '\n## cx → agy: trailing space — 2026-01-01T00:25Z\n\nAsk: none\nBall: agy \n' >> "$f"
  wake 'trailing space on Ball: agy hid the entry wake' agy
  echo 'ok: Ball handoffs and closure wake once; irrelevant progress stays quiet; bad agent/file refused'
}

asks() {
  fixture
  start claude
  sleep 1
  printf '\n## claude → cx: own progress — 2026-01-01T00:05Z\n\nAsk: Claude, this is my own entry\nBall: cx\n' >> "$f"
  printf '\n## cx → claude: peer progress — 2026-01-01T00:10Z\n\nAsk: none\nBall: cx\n' >> "$f"
  quiet 'own entry or peer Ask: none'
  printf '\n## cx → claude: progress note — 2026-01-01T00:12Z\n\nAsk: none — Cx will return the PR and packet summary for review\nBall: cx\n' >> "$f"
  quiet 'peer Ask: none followed by a note'
  printf '\n## cx → claude: inspect — 2026-01-01T00:15Z\n\nAsk: Claude, inspect the contract\nBall: cx\n' >> "$f"
  wake 'Ask addressed to Claude with Ball: cx was missed' claude
  cursor=$(wc -l < "$f" | tr -d ' ')
  start claude
  printf '\n## claude → cx: own acknowledgement — 2026-01-01T00:20Z\n\nAsk: none\nBall: claude\n' >> "$f"
  printf '\n## claude → cx: own close — 2026-01-01T00:25Z\n\nAsk: none\nBall: none\n' >> "$f"
  quiet 'own Ball: claude or Ball: none'
  printf '\n## cx → claude: inspect again — 2026-01-01T00:30Z\n\nAsk: Inspect the next contract\nBall: cx\n' >> "$f"
  wake 'Ask addressed by entry header was missed' claude
  cursor=$(wc -l < "$f" | tr -d ' ')
  start agy
  printf '\n## claude → cx: cross ask — 2026-01-01T00:35Z\n\nAsk: Agy, verify the third lane\nBall: claude\n' >> "$f"
  wake 'Ask addressed to Agy with Ball: claude was missed' agy
  start cx
  quiet 'header recipient when an explicit prefix addresses Agy'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  echo 'ok: addressed peer Asks wake once; explicit prefixes override headers; own entries and Ask: none stay quiet'
}

kickoff() {
  # A kickoff addressed to one peer must still reach the third, which has to confirm it.
  fixture
  start agy
  sleep 1
  printf '\n## claude → cx: kickoff — confirmed — 2026-01-01T00:05Z\n\nAsk: Cx, start\nBall: cx\n' >> "$f"
  quiet 'a kickoff — confirmed entry for another peer'
  printf '\n## claude → cx: kickoff — 2026-01-01T00:10Z\n\nAsk: Cx, start\nBall: cx\n' >> "$f"
  wake 'a kickoff addressed to cx did not wake agy' agy
  # clodball-status counts an unstamped or trailing-space kickoff; so must the watcher.
  for header in '## claude → cx: kickoff' '## claude → cx: kickoff — 2026-01-01T00:12Z '; do
    cursor=$(wc -l < "$f" | tr -d ' ')
    start agy
    printf '\n%s\n\nAsk: Cx, start\nBall: cx\n' "$header" >> "$f"
    wake "kickoff header [$header] did not wake agy" agy
  done
  cursor=$(wc -l < "$f" | tr -d ' ')
  start claude
  printf '\n## claude → cx: kickoff — 2026-01-01T00:15Z\n\nAsk: Cx, start\nBall: cx\n' >> "$f"
  quiet 'own kickoff'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  echo 'ok: a kickoff wakes every other agent once; its writer and kickoff — confirmed stay quiet'
}

rearm() {
  fixture
  cp "$f" "$tmp/read-snapshot"
  cursor=$(wc -l < "$tmp/read-snapshot" | tr -d ' ')
  printf '\n## cx → claude: between read and rearm — 2026-01-01T00:05Z\n\nAsk: none\nBall: claude\n' >> "$f"
  start claude
  wake 'peer entry between last read and rearm was missed' claude
  fixture
  printf '\n## cx → claude: partially read entry — 2026-01-01T00:10Z\n\n' >> "$f"
  cp "$f" "$tmp/read-snapshot"
  cursor=$(wc -l < "$tmp/read-snapshot" | tr -d ' ')
  printf 'Ask: Claude, inspect after the header\nBall: cx\n' >> "$f"
  start claude
  wake 'Ask appended after a previously read entry header was missed' claude
  echo 'ok: peer entry appended after the handled snapshot wakes on rearm'
}

headings() {
  fixture
  start claude
  printf '\n## claude → cx: own review — 2026-01-01T00:05Z\n\n## Findings\n\nAsk: Claude, inspect my own note\nBall: none\n' >> "$f"
  quiet 'own entry with a body heading'
  printf '\n## cx → claude: peer review — 2026-01-01T00:10Z\n\n## Findings\n\nAsk: Claude, inspect the findings\nBall: cx\n' >> "$f"
  wake 'peer Ask after a body heading was missed' claude
  echo 'ok: body headings preserve peer Ask detection and own-entry suppression'
}

defaults() {
  # Three arguments: the interval is omitted and defaults inside the script,
  # so a cadence change needs no caller edit and survives a compacted session.
  fixture
  printf '\n## cx → claude: review — 2026-01-01T00:05Z\n\nBall: claude\n' >> "$f"
  launch claude "$f" "$cursor"
  wake 'three-argument form did not wake claude on its first scan' claude
  fixture
  refused claude "$f" -1
  refused claude "$f" invalid
  # Four arguments stay valid: a running caller that passes an interval is unchanged.
  printf '\n## cx → claude: review — 2026-01-01T00:10Z\n\nBall: claude\n' >> "$f"
  start claude
  wake 'four-argument form stopped waking claude' claude
  echo 'ok: omitted interval defaults; explicit interval still accepted; bad cursor refused'
}

live_update() {
  fixture
  # The compatibility wrapper forwards to the packaged implementation.
  source_watch=$watch
  if cmp -s "$watch" "$here/../bin/clodball-watch"; then
    source_watch="$here/../skills/clodBall/scripts/clodball-watch"
  fi
  cp "$source_watch" "$tmp/clodball-watch"
  cp "$here/../skills/clodBall/scripts/clodball-append" "$tmp/"
  # Shift the running script's offsets. A fresh invocation must see exit 77.
  cat > "$tmp/sleep" <<'SH'
#!/bin/sh
set -eu
dir=$(dirname "$0")
[ ! -e "$dir/updated" ] || exit 1
touch "$dir/updated"
awk 'BEGIN { print "#!/bin/sh"; for (i=0; i<4096; i++) print "exit 77" }' > "$dir/clodball-watch"
printf '\n## cx → claude: review — 2026-01-01T00:05Z\n\nBall: claude\n' >> "$dir/HANDOFF.md"
SH
  chmod +x "$tmp/sleep"
  if PATH="$tmp:$PATH" "$tmp/clodball-watch" claude "$f" "$cursor" > "$tmp/out"; then
    result=0
  else
    result=$?
  fi
  [ -e "$tmp/updated" ] && [ "$result" -eq 0 ] &&
    [ "$(cat "$tmp/out")" = "clodball: new entry for claude in $f" ] ||
    { echo "FAIL: watcher changed during polling (exit $result)"; exit 1; }
  if "$tmp/clodball-watch" claude "$f" "$cursor"; then result=0; else result=$?; fi
  [ "$result" -eq 77 ] || { echo 'FAIL: next watcher missed the update'; exit 1; }
  echo 'ok: a running watcher finishes its wake and the next launch reads the update'
}

output() {
  fixture
  printf '\n## cx → claude: review — 2026-01-01T00:05Z\n\nBall: claude\n' >> "$f"
  start claude
  wake 'initial watcher did not produce its receipt' claude

  # Keep the next child from truncating out until we inspect the launch result.
  # Without parent-side preparation, wake could mistake the old receipt for
  # this child, then fail when the child truncates it between the two checks.
  launch_gate="$tmp/launch-gate"
  mkfifo "$launch_gate"
  launch claude "$f" "$cursor"
  stale=0
  if [ -s "$tmp/out" ]; then
    stale=1
  fi
  printf 'go\n' > "$launch_gate"
  unset launch_gate
  if [ "$stale" -ne 0 ]; then
    echo 'FAIL: previous watcher output remained visible during the next launch'
    exit 1
  fi
  wake 'next watcher did not replace the previous receipt' claude
  echo 'ok: consecutive launches clear old output before the next child starts'
}

wrapper() {
  # bin/clodball-watch is the compatibility path saved project wrappers call;
  # it forwards every argument and the exit status to the packaged script.
  fixture
  bin="$here/../bin/clodball-watch"
  if "$bin" nobody "$f" "$cursor" 2>/dev/null; then
    echo 'FAIL: wrapper accepted invalid arguments'
    exit 1
  else
    result=$?
  fi
  if [ "$result" -ne 2 ]; then
    echo "FAIL: wrapper exited $result instead of forwarding 2"
    exit 1
  fi
  printf '\n## cx → claude: review — 2026-01-01T00:05Z\n\nBall: claude\n' >> "$f"
  : > "$tmp/out"
  "$bin" claude "$f" "$cursor" > "$tmp/out" &
  pid=$!
  wake 'bin/clodball-watch did not forward to the packaged watcher' claude
  echo 'ok: bin/clodball-watch forwards arguments and exit status to skills/clodBall/scripts/clodball-watch'
}

stall_file() {
  # Handled history only: the cursor sits after the appended entries, and the
  # file is old, so only the stall path can fire.
  fixture
  printf '%b' "$1" >> "$f"
  cursor=$(wc -l < "$f" | tr -d ' ')
  touch -t 202001010000 "$f"
}

stall_routing() {
  # A self-take starts a new hold after the ball was elsewhere. The passer
  # from an earlier hold cannot suppress the other peer's fallback alarm.
  stall_file '\n## claude → cx: handed off — 2026-01-01T00:02Z\n\nBall: cx\n\n## cx → agy: needs a decision — 2026-01-01T00:05Z\n\nBall: user\n\n## cx → agy: resumed — 2026-01-01T00:10Z\n\nAsk: none\nBall: cx\n'
  start agy
  wake 'a passer from an earlier hold suppressed the no-passer fallback' agy "clodball: stall suspected for agy in $f (limit 25 minutes)"
  echo 'ok: taking the ball after an interlude clears the passer for an earlier hold'

  # A new collaboration can keep the same holder while changing its peers.
  # Its kickoff must discard the earlier collaboration's passer.
  stall_file '\n## agy → cx: old collaboration — 2026-01-01T00:02Z\n\nBall: cx\n\n## cx → claude: kickoff — 2026-01-01T00:05Z\n\nAsk: none\nBall: cx\n'
  start claude
  wake 'a new kickoff inherited a passer from the earlier collaboration' claude "clodball: stall suspected for claude in $f (limit 25 minutes)"
  echo 'ok: a kickoff clears the previous passer even with the same holder'

  # Without a passer, both non-holders remain eligible for the documented
  # fallback. This includes a kickoff whose writer takes its own ball.
  stall_file '\n## claude → cx: kickoff — 2026-01-01T00:02Z\n\nBall: claude\n'
  for agent in cx agy; do
    start "$agent"
    wake 'a self-taken ball suppressed the fallback alarm for a peer' "$agent" "clodball: stall suspected for $agent in $f (limit 25 minutes)"
  done
  echo 'ok: with no passer, each non-holder can raise the stall alarm'
}

stall_bystander() {
  stall_file '\n## claude → cx: handed off — 2026-01-01T00:02Z\n\nBall: cx\n\n## agy → claude: kickoff — confirmed — 2026-01-01T00:05Z\n\nAsk: none\nBall: cx\n'
  start claude
  wake 'a bystander repeating the holder took over the alarm for the passer' claude "clodball: stall suspected for claude in $f (limit 25 minutes)"
  start agy
  quiet 'bystander repeating the current holder'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  echo 'ok: a bystander repeating the holder preserves the alarm for the passer'

  # A bystander writing Ball: none on an ordinary entry keeps the active hold;
  # closed — confirmed clears the hold whoever writes it.
  stall_file '\n## claude → cx: kickoff — 2026-01-01T00:02Z\n\nOwns: claude — a\nOwns: cx — b\nOwns: agy — c\nBall: cx\n\n## agy → claude: kickoff — confirmed — 2026-01-01T00:05Z\n\nAsk: none\nBall: none\n'
  start claude
  wake 'a bystander Ball: none dropped the stall watch on the holder' claude "clodball: stall suspected for claude in $f (limit 25 minutes)"
  stall_file '\n## claude → cx: kickoff — 2026-01-01T00:02Z\n\nOwns: claude — a\nOwns: cx — b\nOwns: agy — c\nBall: cx\n\n## agy → claude: closed — confirmed — 2026-01-01T00:05Z\n\nAsk: none\nBall: none\n'
  start claude
  quiet 'closed — confirmed written by a third agent'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  echo 'ok: bystander Ball: none preserves the hold; closed — confirmed clears it whoever writes'
}

stall_excluded() {
  # An agent omitted from the current kickoff's Owns: lines gets no stall wake,
  # even when the holder took its own ball (no passer).
  stall_file '\n## claude → cx: kickoff — 2026-01-01T00:02Z\n\nOwns: claude — a\nOwns: cx — b\nBall: claude\n'
  start agy
  quiet 'excluded agent not listed in current kickoff Owns'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  start cx
  wake 'listed peer did not receive no-passer stall wake' cx "clodball: stall suspected for cx in $f (limit 25 minutes)"
  stall_file '\n## claude → cx: kickoff — 2026-01-01T00:02Z\nOwns: claude — a\nOwns: cx — b\nBall: claude\n\n## cx → claude: closed — confirmed — 2026-01-01T00:03Z\nBall: none\n\n## agy → cx: request — 2026-01-01T00:04Z\nBall: cx\n'
  start agy
  wake 'closed owners hid a later stall from the passer' agy "clodball: stall suspected for agy in $f (limit 25 minutes)"
  echo 'ok: kickoff exclusions apply only until confirmed closure'
}

stall() {
  stall_file '\n## claude → cx: handed off — 2026-01-01T00:05Z\n\nBall: cx\n'
  start claude
  wake 'old file held by cx did not raise a stall for claude' claude "clodball: stall suspected for claude in $f (limit 25 minutes)"
  echo 'ok: a silent peer holding the ball past the limit wakes once with the stall line'

  stall_file '\n## claude → cx: handed off — 2026-01-01T00:05Z\n\nBall: cx \n'
  start claude
  wake 'a trailing space after Ball: cx hid the stall' claude "clodball: stall suspected for claude in $f (limit 25 minutes)"
  echo 'ok: trailing space after the holder does not hide a stall'

  # A symlinked handoff is aged by its target, the file the scan reads.
  stall_file '\n## claude → cx: handed off — 2026-01-01T00:05Z\n\nBall: cx\n'
  touch "$f"
  ln -s "$f" "$tmp/link.md"
  touch -h -t 202001010000 "$tmp/link.md"
  launch claude "$tmp/link.md" 1 "$cursor"
  quiet 'old symlink to a fresh handoff'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  rm -f "$tmp/link.md"
  echo 'ok: a symlinked handoff is aged by its target'

  stall_file '\n## claude → cx: handed off — 2026-01-01T00:05Z\n\nBall: cx\n'
  touch "$f"
  start claude
  quiet 'fresh file held by cx'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  echo 'ok: a fresh file stays quiet'

  # A limit longer than the fixture's age (2020) proves the override is used.
  stall_file '\n## claude → cx: handed off — 2026-01-01T00:05Z\n\nBall: cx\n'
  export CLODBALL_STALL_MINUTES=99999999
  start claude
  quiet 'old file under a longer configured limit'
  unset CLODBALL_STALL_MINUTES
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  echo 'ok: a configured stall limit replaces the default'

  # A failed age query is a failed poll, not "no stall".
  stall_file '\n## claude → cx: handed off — 2026-01-01T00:05Z\n\nBall: cx\n'
  touch "$f"
  mkdir -p "$tmp/badfind"
  printf '#!/bin/sh\nexit 13\n' > "$tmp/badfind/find"
  chmod +x "$tmp/badfind/find"
  saved_path=$PATH
  PATH="$tmp/badfind:$PATH"
  launch claude "$f" 1 "$cursor"
  PATH=$saved_path
  tries=0
  while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 5 ]; do
    sleep 1
    tries=$((tries + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    echo 'FAIL: a failed age query kept polling'
    exit 1
  fi
  if wait "$pid"; then result=0; else result=$?; fi
  pid=
  [ "$result" -eq 2 ] || { echo "FAIL: a failed age query exited $result instead of 2"; exit 1; }
  echo 'ok: a failed age query exits 2'

  stall_file '\n## cx → claude: handed back — 2026-01-01T00:05Z\n\nBall: claude\n'
  start cx
  wake 'old file held by claude did not raise a stall for cx' cx "clodball: stall suspected for cx in $f (limit 25 minutes)"
  echo 'ok: the stall wake works for cx as well'

  # Three-way stall: only the agent that passed the ball to the silent holder wakes.
  stall_file '\n## claude → cx: first — 2026-01-01T00:02Z\n\nBall: agy\n\n## agy → cx: handed to cx — 2026-01-01T00:05Z\n\nBall: cx\n'
  start claude
  quiet 'third agent who did not pass the last Ball to cx'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  start agy
  wake 'the passer (agy) did not get a stall wake for cx' agy "clodball: stall suspected for agy in $f (limit 25 minutes)"
  echo 'ok: in three-way handoffs only the agent that passed the ball wakes on a stall'

  # A holder that keeps the ball in its own entry, then goes silent, still alarms its passer.
  stall_file '\n## claude → cx: kickoff — 2026-01-01T00:02Z\n\nBall: cx\n\n## cx → claude: working on it — 2026-01-01T00:05Z\n\nAsk: none\nBall: cx\n'
  start claude
  wake 'holder that kept its own ball did not raise a stall for its passer' claude "clodball: stall suspected for claude in $f (limit 25 minutes)"
  echo 'ok: a silent holder that kept the ball still wakes the agent that passed it'

  for holder in claude user none; do
    stall_file "\\n## cx → claude: handed over — 2026-01-01T00:05Z\\n\\nBall: $holder\\n"
    start claude
    quiet "old file with Ball: $holder"
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    pid=
  done
  echo 'ok: an old file whose last Ball is not the peer stays quiet'

  stall_file '\n## claude → cx: first — 2026-01-01T00:05Z\n\nBall: cx\n\n## claude → cx: later — 2026-01-01T00:10Z\n\nBall: user\n'
  start claude
  quiet 'old file whose later entry moved the ball to the user'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
  echo 'ok: only the last Ball counts'

  fixture
  printf '\n## cx → claude: ask — 2026-01-01T00:05Z\n\nAsk: Claude, inspect this\nBall: cx\n' >> "$f"
  touch -t 202001010000 "$f"
  start claude
  wake 'a pending entry lost priority to the stall alarm' claude
  echo 'ok: a pending entry still wakes with the normal line when the file is old'

  fixture
  printf '\n## cx → claude: review — 2026-01-01T00:05Z\n\nBall: claude\n' >> "$f"
  touch -t 202001010000 "$f"
  start claude
  wake 'a pending Ball: claude entry lost priority in an old file' claude
  echo 'ok: a pending Ball: claude entry wakes normally in an old file'

  stall_file '\n## claude → cx: handed off — 2026-01-01T00:05Z\n\nBall: cx\n'
  for bad in abc 0 -1 1.5; do
    if CLODBALL_STALL_MINUTES=$bad "$watch" claude "$f" 1 "$cursor" 2>/dev/null; then
      echo "FAIL: CLODBALL_STALL_MINUTES=$bad accepted"
      exit 1
    else
      result=$?
    fi
    if [ "$result" -ne 2 ]; then
      echo "FAIL: CLODBALL_STALL_MINUTES=$bad exited $result instead of 2"
      exit 1
    fi
  done
  echo 'ok: a stall limit that is not a positive integer is refused with exit 2'
}

malformed_bytes() {
  fixture
  printf '\n## cx → claude: damaged progress — 2026-01-01T00:05Z\n\nDone: truncated character \377\nAsk: none\nBall: cx\n' >> "$f"
  cursor=$(wc -l < "$f" | tr -d ' ')
  cp "$f" "$tmp/before"
  locale -a > "$tmp/locales"
  utf8_locale=
  while IFS= read -r candidate; do
    charmap=$(LC_ALL="$candidate" locale charmap 2>/dev/null) || continue
    case "$charmap" in UTF-8|UTF8) utf8_locale=$candidate; break ;; esac
  done < "$tmp/locales"
  [ -n "$utf8_locale" ] || { echo 'FAIL: no installed UTF-8 locale is available'; exit 1; }
  LC_ALL=$utf8_locale
  export LC_ALL
  start claude
  quiet 'malformed bytes in an already handled entry'
  printf '\n## cx → claude: review — 2026-01-01T00:10Z\n\nAsk: Claude, inspect the result\nBall: cx\n' >> "$f"
  cp "$f" "$tmp/expected"
  wake 'malformed body bytes hid the next peer request' claude
  cmp -s "$f" "$tmp/expected" || { echo 'FAIL: watcher changed malformed handoff bytes'; exit 1; }

  # The stall scan reads the same damaged history after the pending scan.
  cp "$tmp/before" "$f"
  touch -t 202001010000 "$f"
  start claude
  wake 'malformed body bytes hid the stall alarm' claude "clodball: stall suspected for claude in $f (limit 25 minutes)"
  cmp -s "$f" "$tmp/before" || { echo 'FAIL: stall scan changed malformed handoff bytes'; exit 1; }
  echo 'ok: malformed body bytes preserve quiet polling, new-entry wakes, stall wakes, and exact file contents'
}

rewrite() {
  fixture
  CLODBALL_BASELINE=$(cksum < "$f")
  export CLODBALL_BASELINE
  sed 's/kickoff/changed/' "$f" > "$tmp/replacement"
  mv "$tmp/replacement" "$f"
  start claude
  wake 'rewrite between snapshot and arm was missed' claude "clodball: handoff changed before line $cursor for claude in $f"
  unset CLODBALL_BASELINE
  echo 'ok: handled snapshot baseline detects a rewrite before launch'

  for method in inplace rename shorter double-encoded; do
    fixture
    start claude
    quiet 'baseline startup before rewrite'
    case "$method" in
      inplace) perl -e 'open my $f, "+<:raw", $ARGV[0] or die $!; local $/; my $text = <$f>; $text =~ s/kickoff/changed/; seek $f, 0, 0 or die $!; print {$f} $text or die $!; close $f or die $!' "$f" ;;
      rename) sed 's/kickoff/changed/' "$f" > "$tmp/replacement"; mv "$tmp/replacement" "$f" ;;
      shorter) printf '# Handoff\n' > "$f" ;;
      double-encoded) perl -e 'open my $f, "+<:raw", $ARGV[0] or die $!; local $/; my $text = <$f>; $text =~ s/\xe2\x86\x92/\xc3\xa2\xe2\x80\xa0\xe2\x80\x99/g; seek $f, 0, 0 or die $!; print {$f} $text or die $!; close $f or die $!' "$f" ;;
    esac
    wake "$method rewrite was missed" claude "clodball: handoff changed before line $cursor for claude in $f"
  done
  echo 'ok: fallback detects in-place, renamed, shortened, and double-encoded history'

  fixture
  cursor=0
  CLODBALL_BASELINE=$(printf '' | cksum)
  export CLODBALL_BASELINE
  start claude
  wake 'empty handled prefix failed' claude
  unset CLODBALL_BASELINE
  echo 'ok: zero cursor accepts an empty baseline'
}

parser_review() {
  fixture
  line=$(($(wc -l < "$f") + 2))
  printf '\n### 2026-01-01T00:02Z — agy → claude\n- Ball: claude' >> "$f"
  start claude
  wake 'unterminated malformed routing was missed' claude "clodball: malformed entry at line $line for claude in $f"
  echo 'ok: unterminated malformed entry wakes at its header'

  fixture
  line=$(($(wc -l < "$f") + 2))
  printf '\n## agy → cx: third peer Ask — 2026-01-01T00:02Z\nAsk: Cx, inspect this\n- Ball: claude\n' >> "$f"
  start claude
  wake 'third-peer Ask hid a bulleted Ball' claude "clodball: malformed entry at line $line for claude in $f"
  echo 'ok: third-peer Ask cannot hide bulleted routing'

  printf '# Handoff\n\n## agy \303\242\342\200\240\342\200\231 claude: kickoff — 2026-01-01T00:00Z\nAsk: confirm\nBall: claude\n' > "$f"
  cursor=0
  start claude
  wake 're-encoded first header was missed' claude "clodball: malformed entry at line 3 for claude in $f"
  echo 'ok: a re-encoded first header wakes without a baseline'

  fixture
  printf '\n## cx → agy: fenced body — 2026-01-01T00:01Z\nAsk: none\nBall: cx\n\140\140\140text\nunclosed\n' >> "$f"
  line=$(($(wc -l < "$f") + 2))
  printf '\n## agy → cx: broken routing — 2026-01-01T00:02Z\nBall: @claude\n' >> "$f"
  start claude
  wake 'unread unclosed fence hid the next entry' claude "clodball: malformed entry at line $((line + 1)) for claude in $f"
  echo 'ok: an unread unclosed fence ends at the next protocol header'

  fixture
  line=$(($(wc -l < "$f") + 4))
  printf '\n## cx → agy: non-ASCII routing whitespace — 2026-01-01T00:02Z\nAsk: none\nBall: claude\302\240\n' >> "$f"
  start claude
  wake 'non-ASCII routing whitespace was accepted' claude "clodball: malformed entry at line $line for claude in $f"
  echo 'ok: Ball whitespace matches the append helper'
}

malformed_entries() {
  fixture
  printf '\n## cx → agy: ordinary progress — 2026-01-01T00:01Z\n\nAsk: none\nBall: cx\n\n---\n' >> "$f"
  line=$(($(wc -l < "$f") + 1))
  printf '### 2026-01-01T00:02Z — agy → claude (Cc: cx)\n- Ball: claude\n- Re: previous\n' >> "$f"
  printf '\n## cx → agy: next progress — 2026-01-01T00:03Z\n\nAsk: none\nBall: cx\n' >> "$f"
  start claude
  wake 'malformed entry after a valid entry was missed' claude "clodball: malformed entry at line $line for claude in $f"
  cursor=$(wc -l < "$f" | tr -d ' ')
  start claude
  quiet 'handled malformed entry'
  kill "$pid"; wait "$pid" || :; pid=
  echo 'ok: malformed boundary wakes through valid surrounding entries and stays quiet after handling'

  fixture
  start claude
  printf '\n## cx → agy: ordinary body — 2026-01-01T00:01Z\n\nAsk: none\nBall: cx\nOrdinary prose after Ball.\n---\n## cx → claude discussion\n- Ball: example value\n> ### 2026-01-01T00:02Z — agy → claude\n> - Ball: claude\n\140\140\140markdown\n### 2026-01-01T00:02Z — agy → claude\n- Ball: claude\n\140\140\140\n' >> "$f"
  quiet 'ordinary post-Ball prose, separators, bullets and quoted/fenced examples'
  kill "$pid"; wait "$pid" || :; pid=
  echo 'ok: ordinary Markdown and examples stay quiet'

  fixture
  line=$(($(wc -l < "$f") + 2))
  printf '\n### 2026-01-01T00:02Z — agy → claude\n- Ball: agy\n### 2026-01-01T00:03Z — agy → claude\n- Ball: agy\n### 2026-01-01T00:04Z — agy → claude\n- Ball: claude\n### 2026-01-01T00:05Z — agy → claude\n- Ball: claude\n### 2026-01-01T00:06Z — agy → claude\n- Ball: claude\n' >> "$f"
  start claude
  wake 'five malformed entries failed to wake' claude "clodball: malformed entry at line $line for claude in $f"
  echo 'ok: five malformed entries report the first heading'

  fixture
  printf '\n\140\140\140markdown\n' >> "$f"
  cursor=$(wc -l < "$f" | tr -d ' ')
  start claude
  printf '### 2026-01-01T00:02Z — agy → claude\n- Ball: claude\n\140\140\140\n' >> "$f"
  quiet 'a fenced example spanning the cursor'
  kill "$pid"; wait "$pid" || :; pid=
  echo 'ok: fenced examples may span the handled cursor'

  fixture
  printf '\n\140\140\140markdown\n' >> "$f"
  cursor=$(wc -l < "$f" | tr -d ' ')
  printf '\n## cx → agy: new protocol entry — 2026-01-01T00:03Z\nAsk: none\nBall: cx\n' >> "$f"
  line=$(($(wc -l < "$f") + 1))
  printf '### 2026-01-01T00:04Z — agy → claude\n- Ball: claude\n' >> "$f"
  start claude
  wake 'old unclosed fence hid a later malformed entry' claude "clodball: malformed entry at line $line for claude in $f"
  echo 'ok: a reserved protocol header ends a historical unclosed fence'
}

unread_bytes() {
  fixture
  line=$(($(wc -l < "$f") + 3))
  printf '\n## cx → agy: progress — 2026-01-01T00:01Z\nDone: bad byte \377\nAsk: none\nBall: cx\n' >> "$f"
  start claude
  wake 'new invalid UTF-8 was missed' claude "clodball: malformed entry at line $line for claude in $f"
  echo 'ok: unread invalid UTF-8 wakes with its line number'
}

missing_ball() {
  fixture
  line=$(($(wc -l < "$f") + 2))
  printf '\n## agy → claude: malformed fields — 2026-01-01T00:01Z\nAsk: none\n- Ball: claude\n' >> "$f"
  printf '\n## cx → agy: next progress — 2026-01-01T00:03Z\nAsk: none\nBall: cx\n' >> "$f"
  start claude
  wake 'missing Ball before next valid header was missed' claude "clodball: malformed entry at line $line for claude in $f"
  echo 'ok: canonical entry with bulleted routing wakes at its header'
}

lock_wait() {
  fixture
  perl -MFcntl=:flock -e '
    open my $file, "+<", $ARGV[0] or die $!;
    flock($file, LOCK_EX) or die $!;
    open my $ready, ">", $ARGV[1] or die $!;
    print {$ready} "locked\n";
    close $ready or die $!;
    sleep 35;
  ' "$f" "$tmp/locked" &
  locker=$!
  children=$locker
  attempts=0
  while [ ! -s "$tmp/locked" ] && [ "$attempts" -lt 10 ]; do
    sleep 1
    attempts=$((attempts + 1))
  done
  [ -s "$tmp/locked" ] || { echo 'FAIL: writer did not acquire the test lock'; exit 1; }
  mkdir "$tmp/snapshots"
  TMPDIR="$tmp/snapshots" start claude
  sleep 1
  kill -TERM "$pid"
  sleep 1
  if kill -0 "$pid" 2>/dev/null; then
    kill "$locker"; wait "$locker" || :; children=
    wait "$pid" || :; pid=
    echo 'FAIL: watcher ignored TERM while waiting on the snapshot lock'
    exit 1
  fi
  if wait "$pid"; then result=0; else result=$?; fi
  pid=
  [ "$result" -eq 143 ] || { echo "FAIL: blocked watcher cancellation exited $result"; exit 1; }
  [ -z "$(find "$tmp/snapshots" -type f -print)" ] || { echo 'FAIL: cancelled snapshot left temporary files'; exit 1; }

  trap "" ALRM
  CLODBALL_SNAPSHOT_TIMEOUT=1 TMPDIR="$tmp/snapshots" start claude 2> "$tmp/lock-error"
  trap - ALRM
  attempts=0
  while kill -0 "$pid" 2>/dev/null && [ "$attempts" -lt 15 ]; do
    sleep 1
    attempts=$((attempts + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -TERM "$pid" 2>/dev/null || :
    kill "$locker"; wait "$locker" || :; children=
    wait "$pid" || :; pid=
    echo 'FAIL: snapshot lock wait was unbounded'
    exit 1
  fi
  if wait "$pid"; then result=0; else result=$?; fi
  pid=
  [ "$result" -eq 2 ] || { echo "FAIL: snapshot lock timeout exited $result"; exit 1; }
  [ "$(wc -l < "$tmp/lock-error")" -eq 5 ] || { cat "$tmp/lock-error"; echo 'FAIL: expected one diagnostic per timeout'; exit 1; }
  grep -q '5 consecutive timeouts.*1 second.*stopping watcher' "$tmp/lock-error" || { echo 'FAIL: snapshot timeout omitted its limit'; exit 1; }
  [ -z "$(find "$tmp/snapshots" -type f -print)" ] || { echo 'FAIL: timed-out snapshot left temporary files'; exit 1; }
  CLODBALL_SNAPSHOT_TIMEOUT=1 start claude 2> "$tmp/retry"
  attempts=0
  while [ ! -s "$tmp/retry" ] && [ "$attempts" -lt 7 ]; do
    sleep 1
    attempts=$((attempts + 1))
  done
  grep -q 'retrying' "$tmp/retry" || { echo 'FAIL: watcher did not retry'; exit 1; }
  printf '\n## cx → claude: review — 2026-01-01T00:10Z\nAsk: inspect\nBall: claude\n' >> "$f"
  kill "$locker"; wait "$locker" || :; children=
  wake 'a released snapshot lock did not permit a normal wake' claude
  echo 'ok: blocked snapshots cancel promptly, time out with the limit, clean up, and permit later checks'
}

baseline_input() {
  fixture
  for bad in "$(printf '1 2\nextra')" ' 1 2' '1  2' '1 2 '; do
    CLODBALL_BASELINE=$bad
    export CLODBALL_BASELINE
    refused claude "$f" 1 "$cursor"
  done
  unset CLODBALL_BASELINE
  echo 'ok: baseline input requires exactly one canonical checksum line'
}

case "${1:-all}" in
  live-update) live_update ;;
  lock-wait) lock_wait ;;
  parser-review) parser_review ;;
  rewrite) rewrite ;;
  malformed-entries) malformed_entries ;;
  unread-bytes) unread_bytes ;;
  missing-ball) missing_ball ;;
  baseline-input) baseline_input ;;
  malformed-bytes) malformed_bytes ;;
  stall-routing) stall_routing ;;
  stall-bystander) stall_bystander ;;
  stall-excluded) stall_excluded ;;
  stall) stall ;;
  baseline) baseline ;;
  asks) asks ;;
  kickoff) kickoff ;;
  rearm) rearm ;;
  headings) headings ;;
  defaults) defaults ;;
  output) output ;;
  wrapper) wrapper ;;
  all)
    groups='baseline asks kickoff rearm headings defaults output live-update wrapper stall stall-routing stall-bystander stall-excluded malformed-bytes rewrite malformed-entries unread-bytes missing-ball baseline-input parser-review lock-wait'
    children=
    for group in $groups; do
      sh "$here/$(basename "$0")" "$group" > "$tmp/$group.log" 2>&1 &
      children="$children $!"
    done
    result=0
    for child in $children; do
      if wait "$child"; then :; else result=1; fi
    done
    children=
    for group in $groups; do cat "$tmp/$group.log"; done
    exit "$result"
    ;;
  *) echo "FAIL: unknown test: $1"; exit 1 ;;
esac

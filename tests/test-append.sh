#!/bin/sh
# Exercise complete handoff writes through the packaged command.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
append=${CLODBALL_APPEND:-"$here/../skills/clodBall/scripts/clodball-append"}
tmp=$(mktemp -d)
children=
cleanup() {
  for child in $children; do
    if kill -0 "$child" 2>/dev/null; then kill "$child"; fi
    wait "$child" 2>/dev/null || :
  done
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
handoff="$tmp/HANDOFF.md"
body="$tmp/body.md"
printf 'Done: complete at 100%% with %%s and %%n literal\nAsk: review\nBall: claude\n' > "$body"
"$append" "$handoff" cx claude result "$body" > "$tmp/stamp"
perl -e '
  my ($handoff, $body, $stamp) = @ARGV;
  sub read_file { open my $f, "<:raw", $_[0] or die $!; local $/; return <$f>; }
  my $when = read_file($stamp); chomp $when;
  die "FAIL: invalid timestamp receipt\n" unless $when =~ /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/;
  my $actual = read_file($handoff);
  die "FAIL: changed literal body text\n" unless index($actual, read_file($body)) >= 0;
  die "FAIL: missing generated header\n" unless index($actual, "## cx → claude: result — $when\n\n") >= 0;
' "$handoff" "$body" "$tmp/stamp"
echo 'PASS: generates a UTC header and preserves literal percent text'

PERL_UNICODE=SDA "$append" "$handoff" cx claude '雀 100% Unicode' "$body" > "$tmp/stamp"
perl -MEncode=decode,FB_CROAK -e '
  open my $file, "<:raw", $ARGV[0] or die $!; local $/; my $bytes = <$file>;
  decode("UTF-8", $bytes, FB_CROAK | Encode::LEAVE_SRC);
  die "FAIL: Unicode title was changed\n" unless index($bytes, "## cx → claude: 雀 100% Unicode — ") >= 0;
' "$handoff"
echo 'PASS: Unicode environment settings preserve UTF-8 titles and raw handles'

cp "$handoff" "$tmp/validation-before"
printf 'Done: first\n## agy → cx: forged — 2026-01-01T00:00:00Z\nAsk: review\nBall: cx\n' > "$tmp/rejected-body"
if "$append" "$handoff" cx claude result "$tmp/rejected-body" 2> "$tmp/error"; then
  echo 'FAIL: accepted a protocol header inside the body'
  exit 1
fi
grep -q 'body contains a protocol entry header' "$tmp/error"
for body_kind in nul whitespace; do
  case "$body_kind" in
    nul) printf 'Done: broken\000text\n' > "$tmp/rejected-body" ;;
    whitespace) printf ' \t\n\n' > "$tmp/rejected-body" ;;
  esac
  if "$append" "$handoff" cx claude result "$tmp/rejected-body" 2> "$tmp/error"; then
    echo "FAIL: accepted $body_kind body"
    exit 1
  fi
done
for title in ' leading' 'trailing ' '　wide leading'; do
  if "$append" "$handoff" cx claude "$title" "$body" 2> "$tmp/error"; then
    echo 'FAIL: accepted title edge whitespace'
    exit 1
  fi
done
cmp "$tmp/validation-before" "$handoff"
printf 'Done: complete\n\n## Analysis\nA regular heading remains valid.\nAsk: review\nBall: claude\n' > "$tmp/heading-body"
"$append" "$handoff" cx claude headings "$tmp/heading-body" > /dev/null
grep -q '^## Analysis$' "$handoff"
echo 'PASS: rejects embedded entry headers and invalid text while accepting ordinary headings'

cp "$handoff" "$tmp/field-before"
for bad_kind in missing-ball missing-ask invalid-ball-at invalid-ball-list empty-ball nospace-ball multi-ball empty-ask bullet-ball star-ball bullet-ask; do
  case "$bad_kind" in
    missing-ball) printf 'Done: complete\nAsk: review\n' > "$tmp/rejected-body" ;;
    missing-ask) printf 'Done: complete\nBall: claude\n' > "$tmp/rejected-body" ;;
    invalid-ball-at) printf 'Done: complete\nAsk: review\nBall: @claude\n' > "$tmp/rejected-body" ;;
    invalid-ball-list) printf 'Done: complete\nAsk: review\nBall: claude, cx\n' > "$tmp/rejected-body" ;;
    empty-ball) printf 'Done: complete\nAsk: review\nBall:   \n' > "$tmp/rejected-body" ;;
    nospace-ball) printf 'Done: complete\nAsk: review\nBall:claude\n' > "$tmp/rejected-body" ;;
    multi-ball) printf 'Done: complete\nAsk: review\nBall: claude\nBall: cx\n' > "$tmp/rejected-body" ;;
    empty-ask) printf 'Done: complete\nAsk:   \nBall: claude\n' > "$tmp/rejected-body" ;;
    bullet-ball) printf -- '- Ball: claude\n- Re: 2026-01-01T00:00:00Z\nAsk: review\n' > "$tmp/rejected-body" ;;
    star-ball) printf '* Ball: claude\nAsk: review\n' > "$tmp/rejected-body" ;;
    bullet-ask) printf -- 'Done: complete\n- Ask: review\nBall: claude\n' > "$tmp/rejected-body" ;;
  esac
  if "$append" "$handoff" cx claude result "$tmp/rejected-body" 2> "$tmp/error"; then
    echo "FAIL: accepted $bad_kind body"
    exit 1
  fi
  grep -q 'Expected unbulleted fields at column 0:' "$tmp/error" || { echo "FAIL: missing template for $bad_kind"; exit 1; }
  case "$bad_kind" in
    bullet-ball|star-ball|bullet-ask)
      grep -q 'leading bullet' "$tmp/error" || { echo "FAIL: missing bullet hint for $bad_kind"; exit 1; }
      ;;
  esac
done
for bad_kickoff in no-goal no-done-when no-owns bad-owns ball-user ball-none; do
  case "$bad_kickoff" in
    no-goal) printf 'Done-when: tests pass\nOwns: cx — code\nAsk: confirm\nBall: claude\n' > "$tmp/rejected-body" ;;
    no-done-when) printf 'Goal: test\nOwns: cx — code\nAsk: confirm\nBall: claude\n' > "$tmp/rejected-body" ;;
    no-owns) printf 'Goal: test\nDone-when: tests pass\nAsk: confirm\nBall: claude\n' > "$tmp/rejected-body" ;;
    bad-owns) printf 'Goal: test\nDone-when: tests pass\nOwns: nobody — code\nAsk: confirm\nBall: claude\n' > "$tmp/rejected-body" ;;
    ball-user) printf 'Goal: test\nDone-when: tests pass\nOwns: cx — code\nAsk: confirm\nBall: user\n' > "$tmp/rejected-body" ;;
    ball-none) printf 'Goal: test\nDone-when: tests pass\nOwns: cx — code\nAsk: confirm\nBall: none\n' > "$tmp/rejected-body" ;;
  esac
  if "$append" "$handoff" cx claude kickoff "$tmp/rejected-body" 2> "$tmp/error"; then
    echo "FAIL: accepted incomplete kickoff ($bad_kickoff)"
    exit 1
  fi
  grep -q 'Expected unbulleted kickoff fields at column 0:' "$tmp/error" || { echo "FAIL: missing kickoff template for $bad_kickoff"; exit 1; }
done
cmp "$tmp/field-before" "$handoff"
printf 'Done: check:\n\140\140\140sh\necho ok\nAsk: none\nBall: cx\n' > "$tmp/unclosed-inside"
printf 'Done: check:\nAsk: none\nBall: cx\n\140\140\140sh\necho unclosed\n' > "$tmp/unclosed-after"
for bad_fence in unclosed-inside unclosed-after; do
  if "$append" "$handoff" cx claude result "$tmp/$bad_fence" 2> "$tmp/error"; then
    echo "FAIL: accepted $bad_fence body"
    exit 1
  fi
  grep -q 'unclosed code fence' "$tmp/error" || { echo "FAIL: missing unclosed fence diagnostic for $bad_fence"; exit 1; }
done
cmp "$tmp/field-before" "$handoff"
printf 'Done: fenced example:\n\140\140\140text\nBall: cx\nAsk: none\n\140\140\140\nAsk: review\nBall: claude\n' > "$tmp/fenced-example-body"
"$append" "$handoff" cx claude fenced-example "$tmp/fenced-example-body" > /dev/null
printf 'Done: reproduced quoted examples:\n- Ball: claude\n- Ask: review\nAsk: Claude, check this.\nAsk: Agy, verify that.\nBall: claude \n' > "$tmp/multi-ask-body"
"$append" "$handoff" cx claude multi-ask "$tmp/multi-ask-body" > /dev/null
printf 'Goal: align checks\nDone-when: tests pass\nOwns: cx — scripts\nOwns: claude — review\nAsk: Claude, confirm.\nAsk: Agy, confirm.\nBall: claude\n' > "$tmp/kickoff-body"
"$append" "$handoff" cx claude kickoff "$tmp/kickoff-body" > /dev/null
echo 'PASS: validates unbulleted Ask/Ball and kickoff fields while accepting multiple Asks, fenced examples, and quoted examples'

printf 'legacy entry without newline' > "$handoff"
chmod 640 "$handoff"
"$append" "$handoff" cx claude result < "$body" > "$tmp/stamp"
perl -e '
  open my $f, "<:raw", $ARGV[0] or die $!; local $/; my $text = <$f>;
  die "FAIL: changed legacy bytes or joined headers\n" unless $text =~ /^legacy entry without newline\n\n## cx → claude:/;
  die "FAIL: changed handoff permissions\n" unless ((stat $f)[2] & 0777) == 0640;
' "$handoff"
echo 'PASS: keeps existing bytes and permissions and separates an unfinished final line'

cp "$handoff" "$tmp/before"
printf '\377broken\n' > "$tmp/invalid"
if "$append" "$handoff" cx claude result "$tmp/invalid" 2> "$tmp/error"; then
  echo 'FAIL: accepted invalid UTF-8'
  exit 1
fi
grep -q 'invalid UTF-8' "$tmp/error"
cmp "$tmp/before" "$handoff"
if "$append" "$handoff" cx claude result "$tmp" 2> "$tmp/error"; then
  echo 'FAIL: accepted a directory as body input'
  exit 1
fi
grep -q 'cannot read body' "$tmp/error"
cmp "$tmp/before" "$handoff"
if [ "$(id -u)" -ne 0 ]; then
  chmod 440 "$handoff"
  if "$append" "$handoff" cx claude result "$body" 2> "$tmp/error"; then
    echo 'FAIL: appended to a read-only handoff'
    exit 1
  fi
  cmp "$tmp/before" "$handoff"
  chmod 640 "$handoff"
fi
echo 'PASS: input and permission failures leave the handoff intact'

printf '## cx → claude: legacy — 2026-01-01T00:00:00Z\n\nDone: damaged \342\200\nAsk: none\nBall: claude\n' > "$tmp/damaged-handoff"
cp "$tmp/damaged-handoff" "$tmp/damaged-before"
"$append" "$tmp/damaged-handoff" agy claude recovery "$body" > "$tmp/stamp"
perl -e '
  my ($before_path, $after_path) = @ARGV;
  sub read_file { open my $f, "<:raw", $_[0] or die $!; local $/; return <$f>; }
  my $before = read_file($before_path);
  my $after = read_file($after_path);
  die "FAIL: altered legacy damaged bytes during append\n" unless substr($after, 0, length $before) eq $before;
  die "FAIL: missing appended recovery entry\n" unless index($after, "## agy → claude: recovery — ") > 0;
' "$tmp/damaged-before" "$tmp/damaged-handoff"
echo 'PASS: appending a valid entry preserves legacy invalid UTF-8 bytes without rewriting history'

ln -s "$handoff" "$tmp/symlink"
"$append" "$tmp/symlink" cx claude symlink "$body" > /dev/null
test -L "$tmp/symlink"
echo 'PASS: follows a configured symlink without replacing it'

perl -e '
  my ($directory) = @ARGV;
  for my $number (1 .. 16) {
    open my $body, ">:raw", "$directory/body-$number" or die $!;
    print {$body} "Done: record $number\n", ("Unicode → — 雀 100% %s %n $number\n" x 8192),
      "Ask: review record $number\nBall: claude\n";
    close $body or die $!;
  }
' "$tmp"
rm "$handoff"
number=1
while [ "$number" -le 16 ]; do
  "$append" "$handoff" cx claude "concurrent-$number" "$tmp/body-$number" > "$tmp/stamp-$number" &
  children="$children $!"
  number=$((number + 1))
done
for child in $children; do wait "$child"; done
children=
perl -e '
  my ($directory, $handoff) = @ARGV;
  sub read_file { open my $f, "<:raw", $_[0] or die $!; local $/; return <$f>; }
  my $actual = read_file($handoff);
  for my $number (1 .. 16) {
    my $stamp = read_file("$directory/stamp-$number"); chomp $stamp;
    my $entry = "## cx → claude: concurrent-$number — $stamp\n\n" . read_file("$directory/body-$number");
    my $position = index($actual, $entry);
    die "FAIL: missing, truncated, or colliding entry $number\n" if $position < 0;
    substr($actual, $position, length $entry, "");
  }
  my ($name) = $directory =~ m{([^/]+)$};
  $actual =~ s/\n+\z/\n\n/;
  die "FAIL: duplicate initialization or unexpected bytes\n" unless $actual eq "# Handoff — $name\n\n";
' "$tmp" "$handoff"
echo 'PASS: 16 simultaneous large Unicode entries survive byte for byte with one initialization'

perl -MFcntl=O_WRONLY,O_APPEND -e '
  my ($append, $handoff, $body) = @ARGV;
  sysopen my $legacy, $handoff, O_WRONLY | O_APPEND or die $!;
  my @before = stat $legacy;
  my @concurrent = map {
    "\n## agy → claude: legacy-$_ — 2026-01-01T00:00:00Z\n\nDone: concurrent legacy $_\nAsk: review\nBall: claude\n"
  } 1 .. 32;
  my $pid = fork;
  defined $pid or die $!;
  if ($pid == 0) {
    for my $entry (@concurrent) {
      my $written = syswrite($legacy, $entry);
      die "concurrent legacy append failed" unless defined $written && $written == length $entry;
      select undef, undef, undef, 0.001;
    }
    exit 0;
  }
  system($append, $handoff, "cx", "claude", "mixed", $body) == 0 or die "helper failed";
  waitpid($pid, 0) == $pid && $? == 0 or die "concurrent legacy writer failed";
  my @after = stat $handoff;
  die "FAIL: helper replaced the inode\n" unless $before[0] == $after[0] && $before[1] == $after[1];
  my $entry = "\n## agy → claude: legacy — 2026-01-01T00:00:00Z\n\nDone: legacy pre-opened append\nAsk: review\nBall: claude\n";
  my $written = syswrite($legacy, $entry);
  die "legacy append failed" unless defined $written && $written == length $entry;
  close $legacy or die $!;
  open my $file, "<:raw", $handoff or die $!;
  local $/; my $actual = <$file>;
  die "FAIL: lost legacy append\n" unless index($actual, $entry) >= 0;
  for my $entry (@concurrent) {
    die "FAIL: lost concurrent legacy append\n" unless index($actual, $entry) >= 0;
  }
' "$append" "$handoff" "$body" > /dev/null
echo 'PASS: preserves simultaneous legacy writes through a pre-opened append descriptor'

cat > "$tmp/ShortWrite.pm" <<'PERL'
package ShortWrite;
use strict;
use warnings;
BEGIN {
  *CORE::GLOBAL::syswrite = sub {
    return CORE::syswrite($_[0], $_[1], 17);
  };
}
1;
PERL
cp "$handoff" "$tmp/short-handoff"
before_bytes=$(wc -c < "$tmp/short-handoff" | tr -d ' ')
if PERL5LIB="$tmp" PERL5OPT=-MShortWrite "$append" "$tmp/short-handoff" cx claude short "$body" > "$tmp/stamp" 2> "$tmp/error"; then
  echo 'FAIL: short append reported success'
  exit 1
fi
grep -q 'short write (17 of .* bytes); inspect .* before retrying' "$tmp/error"
test ! -s "$tmp/stamp"
after_bytes=$(wc -c < "$tmp/short-handoff" | tr -d ' ')
test "$after_bytes" -eq "$((before_bytes + 17))"
echo 'PASS: a short write reports its byte count and performs no automatic retry'

cp "$handoff" "$tmp/before"
mkfifo "$tmp/input"
"$append" "$handoff" cx claude unfinished "$tmp/input" > /dev/null &
reader=$!
children="$reader"
perl -e '
  open my $fifo, ">:raw", $ARGV[0] or die $!;
  $fifo->autoflush(1);
  print {$fifo} "Done: unfinished";
  open my $ready, ">", $ARGV[1] or die $!;
  close $ready or die $!;
  sleep 30;
' "$tmp/input" "$tmp/ready" &
writer=$!
children="$children $writer"
tries=0
while [ ! -f "$tmp/ready" ] && [ "$tries" -lt 5 ]; do
  sleep 1
  tries=$((tries + 1))
done
test -f "$tmp/ready"
kill "$reader"
if wait "$reader" 2>/dev/null; then
  echo 'FAIL: interrupted writer reported success'
  exit 1
fi
kill "$writer"
wait "$writer" 2>/dev/null || :
children=
cmp "$tmp/before" "$handoff"
"$append" "$handoff" cx claude recovered "$body" > /dev/null
echo 'PASS: interruption before publication leaves history intact and the next writer can append'

PERL_UNICODE=SDA "$append" --snapshot "$handoff" > "$tmp/snapshot"
cmp "$handoff" "$tmp/snapshot"
echo 'PASS: snapshot streams exact handoff bytes under Unicode environment settings'

perl -MFcntl=:flock,O_RDWR,O_APPEND -e '
  my ($handoff, $ready, $release) = @ARGV;
  sysopen my $file, $handoff, O_RDWR | O_APPEND or die $!;
  flock($file, LOCK_EX) or die $!;
  my $partial = "\n## cx → claude: locked — 2026-01-01T00:00:00Z\n\nDone:";
  syswrite($file, $partial) == length $partial or die "partial write failed";
  open my $marker, ">", $ready or die $!; close $marker or die $!;
  for (1 .. 500) {
    last if -f $release;
    select undef, undef, undef, 0.01;
  }
  -f $release or die "FAIL: timed out waiting to complete held entry\n";
  my $rest = " complete\nAsk: review\nBall: claude\n";
  syswrite($file, $rest) == length $rest or die "completion write failed";
  close $file or die $!;
' "$handoff" "$tmp/locked-ready" "$tmp/release" &
locked_writer=$!
children="$locked_writer"
tries=0
while [ ! -f "$tmp/locked-ready" ] && [ "$tries" -lt 5 ]; do
  sleep 1
  tries=$((tries + 1))
done
test -f "$tmp/locked-ready"
perl -e 'alarm 5; exec @ARGV or die $!' "$append" --snapshot "$handoff" > "$tmp/locked-snapshot" &
snapshot_reader=$!
children="$children $snapshot_reader"
sleep 1
kill -0 "$snapshot_reader"
test ! -s "$tmp/locked-snapshot"
: > "$tmp/release"
wait "$locked_writer"
wait "$snapshot_reader"
children=
cmp "$handoff" "$tmp/locked-snapshot"
echo 'PASS: snapshot waits for a locked writer to finish its partial record'

if "$append" --snapshot "$tmp/missing" > "$tmp/snapshot" 2> "$tmp/error"; then
  echo 'FAIL: missing snapshot input reported success'
  exit 1
fi
grep -q 'cannot open handoff .* for snapshot' "$tmp/error"
if "$append" --snapshot "$handoff" >&- 2> "$tmp/error"; then
  echo 'FAIL: closed snapshot output reported success'
  exit 1
fi
grep -q 'cannot write snapshot output' "$tmp/error"
echo 'PASS: snapshot producer input and output failures exit nonzero with diagnostics'
echo 'ok: append suite complete'

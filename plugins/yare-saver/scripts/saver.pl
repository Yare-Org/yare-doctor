#!/usr/bin/env perl
# Yare Saver: the hook behind the plugin. It reads what Claude Code sends on stdin and answers with JSON.
#
#   saver.pl start         SessionStart: two lines that tell Claude how to run builds and tests; warns you before you resume a big session
#   saver.pl before        PreToolUse for Bash and Read: skips a repeated test run, shares one that is running, guards big files
#   saver.pl after         PostToolUse for Bash: shortens the output of a build, test or install that passed, tidies the rest
#   saver.pl failed        PostToolUseFailure for Bash: remembers that the tests failed on this code
#   saver.pl report DAYS   what it saved, as text
#   saver.pl usage DAYS    where the tokens went, from Claude Code's own logs, as text
#
# It never approves a command, never changes one, and makes no network calls. If anything goes wrong it stays silent and
# Claude Code carries on as if the plugin were not there. It writes only to its own data folder.
# Needs only perl, which macOS, Git for Windows and nearly every Linux already have.
use strict;
use warnings;

my $FRESH   = 30 * 60;         # a pass counts for this long
my $FAILED  = 10 * 60;         # a failure for this long: a machine recovers sooner than code does
my $WAIT    = $ENV{YARE_SAVER_WAIT} // 60;   # the longest to wait for the same tests in another session, in seconds
my $KEEP    = 7 * 86400;       # full logs are deleted after this long
my $MIN     = 3000;            # shorter output than this is left alone
my $mode    = shift // '';
my $hint    = '';
my $home    = $ENV{HOME} // $ENV{USERPROFILE} // '.';
my $data    = $ENV{CLAUDE_PLUGIN_DATA} || "$home/.claude/plugins/data/yare-saver";

# ---- what a command is ----

# tests, linters and type checks: they look at the code and leave nothing behind, so a pass can be reused
my $RUN   = qr/(?:npm|pnpm|yarn|bun)(?: run)?/;
my $CHECK = qr/^(?:
    $RUN\ (?:test|lint|typecheck|type-check|check-types|types|check)(?::[\w:-]+)?
  | (?:(?:npx|bunx|pnpm\ exec|yarn|uv\ run|poetry\ run)\ )?(?:jest|vitest\ run|eslint|tsc\ [^;]*--noEmit|pytest|mypy|pyright|ruff\ check|biome\ check|prettier\ --check)
  | (?:python3?|uv\ run\ python)\ -m\ (?:pytest|unittest|mypy)
  | cargo\ (?:test|check|clippy|nextest\ run) | go\ (?:test|vet) | swift\ test | deno\ (?:test|check|lint) | dotnet\ test
  | (?:bundle\ exec\ )?rspec | (?:mvn|\.\/mvnw|gradle|\.\/gradlew)\ (?:test|check) | make\ (?:test|tests|check|lint) | shellcheck
)(?=\s|$)/x;
# builds and installs: long and dull when they pass, but they do leave something behind, so they always run
my $BUILD = qr/^(?:
    $RUN\ build(?::[\w:-]+)? | (?:npm|pnpm|yarn|bun)\ (?:ci|install|i|add) | yarn(?=\ -|$)
  | (?:npx\ )?(?:(?:next|vite|webpack|turbo|rollup|nx)\ (?:run\ )?build | (?:webpack|tsc|rollup)(?=\ -|$))
  | (?:python3?\ -m\ )?pip3?\ install | uv\ (?:sync|pip\ install) | poetry\ install | bundle\ install | composer\ install | brew\ (?:install|upgrade) | (?:sudo\ )?apt(?:-get)?\ (?:install|update)
  | cargo\ build | go\ (?:build|mod\ download) | swift\ build | xcodebuild | docker\ (?:build|compose\ build|buildx\ build) | dotnet\ (?:build|restore)
  | (?:mvn|\.\/mvnw|gradle|\.\/gradlew)\ (?:build|package|install|assemble) | make(?:\ (?:all|build|install)|(?=\ -|$)) | cmake\ --build | pod\ install
)(?=\s|$)/x;
# somebody who asks for detail gets detail
my $DETAIL  = qr/(?:^|\s)(?:-v{1,3}|--verbose|--list\S*|--json|--help|-h|--version|--dry-run|--print\S*|--showConfig|--reporters?\S*|-showBuildSettings|-list)(?=\s|=|$)/;
# writes files, never ends, or talks to something outside the repository
my $NOREUSE = qr/--watch|(?:^|\s)-w\b|--fix|--write|(?:^|\s)-u\b|--update|--snapshot-update|--coverage|--cov\b|--ui\b|e2e|integration|smoke|live|staging|prod/i;

# The parts of "cd app && CI=1 npm test 2>&1", or nothing when the shell does more than run things in a row:
# with a pipe, ";" or "||" the exit code no longer says that the command passed.
sub parts {
  my ($c) = @_;
  $c =~ s/^\s+|\s+$//g;
  $c =~ s/\s+2>&1$//;
  return () if $c =~ /[|;<>`\n\r\\]|\$\(|(?<!&)&(?!&)/;
  my @p;
  for my $s (split /\s*&&\s*/, $c) {
    $s =~ s/^(?:[A-Za-z_]\w*=(?:"[^"]*"|'[^']*'|\S*)\s+)+//;
    $s =~ s/\s+/ /g;
    push @p, $s unless $s =~ /^cd(?: |$)/;
  }
  return @p;
}
sub is_check { my @p = parts($_[0]); return @p && !grep { $_ !~ $CHECK || $_ =~ $NOREUSE } @p }
sub is_dull  { my @p = parts($_[0]); return @p && !grep { ($_ !~ $CHECK && $_ !~ $BUILD) || $_ =~ $DETAIL } @p }

# ---- small helpers ----

sub on { my $v = $ENV{ 'CLAUDE_PLUGIN_OPTION_' . uc $_[0] }; return !(defined $v && $v =~ /^(?:false|0|no|off)$/i) }

sub folder {
  my ($d) = @_;
  require File::Path;
  File::Path::make_path($d, { mode => 0700 }) unless -d $d;
  return $d;
}
sub save { # all or nothing, so another session never reads half a file
  my ($file, $text) = @_;
  my $tmp = "$file.$$";
  open my $h, '>:raw', $tmp or return 0;
  chmod 0600, $tmp;
  print {$h} $text;
  close $h or return 0;
  return rename $tmp, $file;
}
sub load { open my $h, '<:raw', $_[0] or return; local $/; return scalar <$h> }
sub note { # time, what, characters, seconds
  folder($data);
  open my $h, '>>', "$data/saved.tsv" or return;
  syswrite $h, join("\t", time, @_) . "\n";
}
sub answer {
  my ($event, %f) = @_;
  print JSON::PP->new->ascii->canonical->encode({ hookSpecificOutput => { hookEventName => $event, %f } });
}
sub ago { my $m = int($_[0] / 60 + 0.5); return $m < 1 ? 'less than a minute ago' : $m == 1 ? '1 minute ago' : "$m minutes ago" }

sub git { # git, asked quietly: no locks, no hooks, no file watcher
  my ($dir, @a) = @_;
  local $ENV{GIT_OPTIONAL_LOCKS} = 0;
  open my $null, '>', ($^O eq 'MSWin32' ? 'NUL' : '/dev/null') or return;
  open my $err, '>&', \*STDERR or return;
  open STDERR, '>&', $null;
  my $pid = open my $h, '-|', 'git', '-c', 'core.fsmonitor=false', '-C', $dir, @a;
  open STDERR, '>&', $err;
  return unless $pid;
  binmode $h;
  local $/;
  my $out = <$h>;
  close $h or return;
  return $out // '';
}
# One word for the state of the code: the commit, and every changed or new file with its size and time.
sub state_of {
  my ($cwd, $c) = @_;
  my $top = git($cwd, 'rev-parse', '--show-toplevel') // return;
  chomp $top;
  my $head = git($cwd, 'rev-parse', '-q', '--verify', 'HEAD') // return;
  my $st   = git($top, 'status', '--porcelain=v1', '-z', '--untracked-files=all', '--no-renames') // return;
  my @f    = map { substr $_, 3 } grep { length > 3 } split /\0/, $st;
  return if @f > 2000;
  require Digest::MD5; require Time::HiRes;
  my $s = $head . $st;
  # files git ignores but a test can depend on
  for my $f (map({ "$top/$_" } @f), map { my $d = $_; map { "$d/$_" } '.env', '.env.local', '.env.test', 'node_modules/.package-lock.json', 'node_modules/.modules.yaml', 'node_modules/.yarn-integrity', '.venv/pyvenv.cfg' } $top, $cwd, map { m{^/} ? $_ : "$cwd/$_" } $c =~ /(?:^|&&)\s*cd\s+([\w.\/-]+)/g) {
    my @t = Time::HiRes::stat($f);
    $s .= "\0$f:" . (@t ? "$t[7]:$t[9]" : '-');
  }
  return Digest::MD5::md5_hex($s);
}
# small differences in how the same thing is written
sub same { my ($c) = @_; $c =~ s/^\s+|\s+$//g; $c =~ s/\s+2>&1$//; $c =~ s/\b(npm|pnpm|yarn) run test(?=\s|$)/$1 test/g; return $c }
sub key { require Digest::MD5; return Digest::MD5::md5_hex(join "\0", map { my $x = $_; utf8::encode($x) if utf8::is_utf8($x); $x } @_) }

# ---- shorten ----

sub shorten { # the warnings and errors, then the ending
  my ($text, $passed) = @_;
  $text =~ s/\e\[[0-9;?]*[A-Za-z]//g;
  $text =~ s/\r\n/\n/g;
  $text =~ s/[^\n]*\r(?!\n)//g;                 # progress bars redraw one line
  my @l = split /\n/, $text;
  my $n = @l;
  for (@l) { $_ = substr($_, 0, 300) . ' ...' if length > 300 }
  my $from = $n > 20 ? $n - 20 : 0;
  my (@keep, %seen, $more);
  for my $i (0 .. $from - 1) {
    # in tests that passed, "error" and "fail" are only names of tests, such as "should handle errors"
    next unless $l[$i] =~ ($passed ? qr/\b(?:warn(?:ing)?s?|deprecated|deprecation|vulnerab\w+|skipped)\b/i : qr/\b(?:warn(?:ing)?s?|errors?|fail\w*|deprecated|vulnerab\w+|skipped|panic|exception)\b/i);
    next if $l[$i] =~ /^\s*(?:[\x{2713}\x{2714}\x{221a}]|ok\b|PASS\b|--- PASS)/;
    (my $k = $l[$i]) =~ s/\d+/0/g;
    next if $seen{$k}++;
    if (@keep < 25) { push @keep, $l[$i] } else { $more++ }
  }
  push @keep, "... and $more more lines like these" if $more;
  return ($n, join "\n", (@keep ? (@keep, '...') : ()), @l[$from .. $n - 1]);
}

# For any other command: the same content in fewer characters. Returns the text, and whether something was left out.
sub tidy {
  my ($text, $c) = @_;
  $text =~ s/\e\[[0-9;?]*[A-Za-z]//g;
  $text =~ s/\r\n/\n/g;
  $text =~ s/[^\n]*\r(?!\n)//g;
  # JSON without its indentation. Not when a file is shown: Claude may need its exact text to edit it.
  if ($text =~ /^\s*[\[{]/ && length $text < 400_000 && $c !~ /(?:^|[;&|(]\s*)(?:cat|head|tail|sed|awk|less|more|bat|git\s+(?:show|diff))\b/ && eval { JSON::PP->new->decode($text); 1 }) {
    $text =~ s/("(?:[^"\\]++|\\.)*+")|\s+/defined $1 ? $1 : ''/ge;
    return ($text, 0);
  }
  my ($cut, $same, @o) = (0, 0);
  my $flush = sub { push @o, $same > 1 ? "[the line above, $same more times]" : $o[-1] if $same; $same = 0 };
  for my $l (split /\n/, $text, -1) {
    if (@o && $l eq $o[-1] && length $l) { $same++; next }
    $flush->();
    if (length $l > 2000) { $l = substr($l, 0, 1000) . ' [... ' . (length($l) - 1000) . ' more characters on this line]'; $cut = 1 }
    push @o, $l;
  }
  $flush->();
  return (join("\n", @o), $cut);
}

# ---- the hooks ----

# files nobody reads from top to bottom: written by a tool, or data
sub guard {
  my ($in, $f, $size) = @_;
  return 0 if !on('guard') || $size < 20_000;
  my $made = $f =~ m{(?:^|[/\\])(?:package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lock|Cargo\.lock|poetry\.lock|uv\.lock|Pipfile\.lock|composer\.lock|Gemfile\.lock|go\.sum|Podfile\.lock|Package\.resolved)$|\.min\.(?:js|css)$|\.(?:js|css)\.map$};
  return 0 unless $made || ($size > 100_000 && $f =~ /\.(?:log|csv|tsv|jsonl|ndjson|sql|svg|snap|har)$/i);
  return 0 if asked($in, $f);
  note('guard', 0, 0);
  answer('PreToolUse', permissionDecision => 'deny', permissionDecisionReason =>
    sprintf('This is a %s file of %d KB, so reading all of it costs a lot of tokens. Search it with Grep, or read a part with offset and limit. If you do need all of it, make the same call again and it will go through.', $made ? 'generated' : 'data', $size / 1024));
  return 1;
}

sub before {
  my ($in) = @_;
  my $t = $in->{tool_input} || {};
  if (($in->{tool_name} // '') eq 'Read') {
    my $f = $t->{file_path} // return;
    my $size = -s $f || 0;
    if (index($f, "$data/logs/") == 0) { note('reread', $size, 0); return }     # Claude wanted the full log after all: not a saving
    return if defined $t->{limit} || defined $t->{offset};
    return guard($in, $f, $size);
  }
  my $c = $t->{command} // return;
  if (index($c, "$data/logs/") >= 0) { my ($f) = $c =~ /(\Q$data\E\/logs\/[\w.-]+)/; note('reread', ($f && -s $f) || 0, 0); return }
  my $cwd = $in->{cwd} // return;
  if ($c =~ /^\s*(?:cat|less|more|bat)\s+(["']?)([^\s"'|;&<>\$`*?]+)\1\s*$/) {   # the same file, by way of the shell
    my $f = $2 =~ m{^(?:/|[A-Za-z]:)} ? $2 : "$cwd/$2";
    return if guard($in, $f, -s $f || 0);
  }
  return if !on('skip_repeats') || $t->{run_in_background} || !is_check($c);
  my $now = state_of($cwd, $c) // return;
  my $k   = key($cwd, same($c));
  return if known($in, $k, $now);
  # The same tests, on the same code, are running in another session right now: wait for that result, not for a second run
  my $fly = folder("$data/inflight") . "/$k";
  if (my $f = load($fly)) {
    my ($state, $start, $who) = split /\n/, $f;
    if ($state eq $now && $who ne who($in) && time - $start < 600) {
      my $end = time + $WAIT;
      select undef, undef, undef, 0.3 while time < $end && (load($fly) // '') eq $f;
      $now = state_of($cwd, $c) // return;
      return if known($in, $k, $now);
    }
  }
  # the state before the run: the result only counts if nothing changes while it runs
  if ($in->{tool_use_id}) {
    save(folder("$data/running") . '/' . key($in->{tool_use_id}), join "\n", $now, time);
    save($fly, join "\n", $now, time, who($in), $in->{tool_use_id});
  }
  return;
}
sub who { return ($_[0]{session_id} // '') . '/' . ($_[0]{agent_id} // '') }   # subagents share the session's id
# Answers for Claude when these tests already passed or failed on exactly this code
sub known {
  my ($in, $k, $now) = @_;
  for my $how (qw(passed failed)) {
    my $old = load("$data/$how/$k") // next;
    my ($state, $when, $secs, $chars, $who, $end) = split /\n/, $old, 6;
    next if $state ne $now || time - $when >= ($how eq 'passed' ? $FRESH : $FAILED) || asked($in, $k);
    note($how eq 'passed' ? 'skip' : 'again', $chars, $secs);
    my $by = ($who eq ($in->{session_id} // '') ? 'you ran' : 'another Claude session ran') . ' this exact command here ' . ago(time - $when);
    answer('PreToolUse', permissionDecision => 'deny', permissionDecisionReason => $how eq 'passed'
      ? "Not run again, because it already passed: $by, and no file has changed since. Treat it as passed. It ended with:\n\n$end\n\nIf the user asked for a fresh run, or you have another reason, make the same call again and it will go through."
      : "Not run again, because it already failed: $by, and no file has changed since, so it would fail the same way. It ended with:\n\n$end\n\nChange the code first. If the failure comes and goes, or you fixed something outside the code (a service, a setting), make the same call again and it will go through.");
    return 1;
  }
  return 0;
}
# The run is over: take it off the list, and hand back the state of the code if nothing changed meanwhile
sub finished {
  my ($in, $c) = @_;
  my $id  = $in->{tool_use_id} // return;
  my $run = "$data/running/" . key($id);
  my $was = load($run) // return;
  my $cwd = $in->{cwd} // return;
  my ($state, $start) = split /\n/, $was;
  my $k = key($cwd, same($c));
  my $ok = is_check($c) && $state eq (state_of($cwd, $c) // '');
  return ($k, $ok ? $state : undef, defined $in->{duration_ms} ? $in->{duration_ms} / 1000 : time - $start, $run);
}
sub landed { # after the result is saved, so a session that waits for it finds it
  my ($in, $k, $run) = @_;
  unlink $run;
  my $fly = "$data/inflight/$k";
  my (undef, undef, undef, $id) = split /\n/, load($fly) // '';
  unlink $fly if ($id // '') eq $in->{tool_use_id};
  return;
}
sub ending { # the last lines that say something, as bytes
  my ($n, $text) = @_;
  my @e = grep { /\S/ } split /\n/, $text;
  splice @e, 0, @e - $n if @e > $n;
  my $e = join "\n", map { length > 300 ? substr($_, 0, 300) . ' ...' : $_ } @e;
  utf8::encode($e);
  return $e;
}

# true when this session was already told about it in the last 10 minutes: the second try goes through
sub asked {
  my ($in, $what) = @_;
  my $f = folder("$data/told") . '/' . key($in->{session_id} // '', $what);
  if (-e $f && time - (stat _)[9] < 600) { unlink $f; return 1 }
  save($f, '');
  return 0;
}

sub after {
  my ($in) = @_;
  my $c = $in->{tool_input}{command} // return;
  my $r = $in->{tool_response};
  return if ref $r ne 'HASH' || $r->{interrupted} || $r->{isImage} || $in->{tool_input}{run_in_background} || $r->{backgroundTaskId};
  my ($out, $err) = map { defined && !ref ? $_ : '' } @$r{qw(stdout stderr)};
  my $all = $out . ($out ne '' && $err ne '' ? "\n" : '') . $err;
  my ($seen, $lines, $short) = (length $all);
  # Over 30,000 characters Claude Code cuts the output to its beginning and saves the rest in a file. The ending is
  # what matters, so read that file. Claude would have seen only a 2,000 character preview: that is all there is to save.
  my $file = $r->{persistedOutputPath};
  if ($file) {
    return if ref $file || (-s $file || 0) > 50_000_000;
    $all = load($file) // return;
    utf8::decode($all);
    $seen = 2000;
  }

  my $dull = is_dull($c);
  ($lines, $short) = shorten($all, is_check($c)) if $dull || is_check($c);
  if ($dull && on('shorten') && length $all > $MIN && length($all) - length($short) > $MIN / 2) {
    my $log = folder("$data/logs") . '/' . time . "-$$.log";
    my $raw = $all;
    utf8::encode($raw);
    if (save($log, $raw)) {
      my $text = "$short\n\n[It passed. Shortened by the yare-saver plugin from $lines lines to the warnings and the ending. All of it: $log]";
      if (length $text < length $all) {
        note('short', $seen > length $text ? $seen - length $text : 0, 0);
        $seen = length $text;
        my %new = (%$r, stdout => $text, stderr => '');
        delete @new{qw(persistedOutputPath persistedOutputSize)};
        answer('PostToolUse', updatedToolOutput => \%new);
      }
    }
    sweep();
  }
  elsif (!$dull && !$file && on('tidy') && length $out > $MIN) {
    my ($text, $cut) = tidy($out, $c);
    if ($cut) {
      my $log = folder("$data/logs") . '/' . time . "-$$.log";
      my $raw = $out;
      utf8::encode($raw);
      $text .= "\n[Long lines cut by the yare-saver plugin. All of it: $log]" if $cut = save($log, $raw);
      $text = $out unless $cut;
    }
    if (length($out) - length($text) >= 800 && length $text < 0.9 * length $out) {
      note('tidy', length($out) - length($text), 0);
      answer('PostToolUse', updatedToolOutput => { %$r, stdout => $text });
    }
    sweep();
  }
  # remember the pass, unless a file changed while it ran
  my ($k, $state, $secs, $run) = finished($in, $c) or return;
  if ($state) {
    save(folder("$data/passed") . "/$k", join "\n", $state, time, sprintf('%.0f', $secs), $seen, $in->{session_id} // '', ending(6, $short));
    unlink "$data/failed/$k";
  }
  landed($in, $k, $run);
  return;
}
sub failed {
  my ($in) = @_;
  my $c = $in->{tool_input}{command} // return;
  my $e = $in->{error} // '';
  my ($k, $state, $secs, $run) = finished($in, $c) or return;
  # only an ordinary "tests failed": not a crash, a missing program, a signal or a time limit
  if ($state && !ref $e && !$in->{is_interrupt} && $e =~ /^Exit code (\d+)/ && $1 < 126 && $e !~ /timed? ?out|ECONN|EADDRINUSE|ENOTFOUND|connection refused|No space left/i) {
    save(folder("$data/failed") . "/$k", join "\n", $state, time, sprintf('%.0f', $secs), length $e, $in->{session_id} // '', ending(30, (shorten($e))[1]));
    unlink "$data/passed/$k";
  }
  landed($in, $k, $run);
  return;
}
sub sweep { # old files go, at most once an hour
  my $mark = "$data/swept";
  return if -e $mark && time - (stat _)[9] < 3600;
  save($mark, '');
  for my $d (qw(logs passed failed running inflight told)) {
    opendir my $h, "$data/$d" or next;
    for (readdir $h) { my $f = "$data/$d/$_"; unlink $f if -f $f && time - (stat _)[9] > ($d eq 'logs' ? $KEEP : 86400) }
  }
  return;
}

# ---- report ----

sub commas { my $n = reverse sprintf '%d', $_[0]; $n =~ s/(\d{3})(?=\d)/$1,/g; return scalar reverse $n }
sub plural { my ($n, $one, $many) = @_; return $n == 1 ? "1 $one" : commas($n) . " $many" }
sub report {
  my $days = ($_[0] // '') =~ /^(\d{1,3})$/ && $1 > 0 ? $1 : 7;
  my (%n, %ch, $secs);
  $secs = 0;
  if (open my $h, '<', "$data/saved.tsv") {
    while (<$h>) {
      chomp;
      my ($t, $what, $c, $s) = split /\t/;
      next unless defined $s && $t =~ /^\d+$/ && $t > time - $days * 86400;
      $n{$what}++; $ch{$what} += $c; $secs += $s if $what eq 'skip' || $what eq 'again';
    }
  }
  $_ //= 0 for @n{qw(short skip again tidy guard reread)}, @ch{qw(short skip again tidy reread)};
  my $span = $days == 1 ? 'Last 24 hours' : "Last $days days";
  if (!grep { $_ } @n{qw(short skip again tidy guard)}) { print "$span: nothing saved yet. It works when a command prints a lot, or when the same tests run twice on the same code.\n"; return }
  my $chars = $ch{short} + $ch{skip} + $ch{again} + $ch{tidy} - $ch{reread};
  $chars = 0 if $chars < 0;
  printf "%s: about %s tokens that Claude did not have to read.\n\n", $span, commas($chars / 4);
  printf "- %s shortened (builds, tests and installs that passed)\n", plural($n{short}, 'long output', 'long outputs') if $n{short};
  printf "- %s tidied\n", plural($n{tidy}, 'other output', 'other outputs') if $n{tidy};
  my @runs = (($n{skip} ? "$n{skip} had already passed" : ()), ($n{again} ? "$n{again} had just failed" : ()));
  printf "- %s not repeated on unchanged code: %s%s\n", plural($n{skip} + $n{again}, 'test run', 'test runs'), join(', ', @runs),
    $secs >= 60 ? sprintf('. That is %s of testing', plural(int($secs / 60 + 0.5), 'minute', 'minutes')) : $secs >= 1 ? sprintf('. That is %s of testing', plural(int $secs, 'second', 'seconds')) : '' if @runs;
  printf "- %s searched instead of read whole (not in the total)\n", plural($n{guard}, 'big file', 'big files') if $n{guard};
  printf "- %s read in full after all (taken off the total)\n", plural($n{reread}, 'log was', 'logs were') if $n{reread};
  print "\nAn estimate: 4 characters count as one token, and each output counts once, although Claude re-reads the conversation on every turn.\n";
  return;
}

# ---- usage ----

# Where the tokens went, from the logs Claude Code keeps in your home folder. Only this computer, and nothing leaves it.
sub usage {
  my $days = ($_[0] // '') =~ /^(\d{1,3})$/ && $1 > 0 ? $1 : 7;
  require File::Find; require Time::HiRes;
  my $dir  = ($ENV{CLAUDE_CONFIG_DIR} || "$home/.claude") . '/projects';
  my $from = time - $days * 86400;
  my @g = gmtime $from;
  my $iso = sprintf '%04d-%02d-%02dT%02d:%02d', $g[5] + 1900, $g[4] + 1, @g[3, 2, 1];
  my @files;
  File::Find::find({ no_chdir => 1, wanted => sub { my @s = stat; push @files, [$_, $s[9]] if /\.jsonl$/ && @s && $s[9] > $from } }, $dir) if -d $dir;
  my ($stop, $left, %tool, %size, %count, %seen, %sum, @big, %chat) = (Time::HiRes::time() + 20, 0);
  for my $f (map { $_->[0] } sort { $b->[1] <=> $a->[1] } @files) {
    if (Time::HiRes::time() > $stop) { $left++; next }
    open my $h, '<:raw', $f or next;
    while (my $l = <$h>) {
      next unless $l =~ /"timestamp":"([^"]+)"/ && $1 ge $iso;
      if ($l =~ /"type":"assistant"/) {
        while ($l =~ /"type":"tool_use","id":"([^"]+)","name":"([^"]+)"(?:,"input":\{"command":"((?:[^"\\]++|\\.)*+)")?/g) { $tool{$1} = [$2, $3] }
        next unless $l =~ /"message":\{.*?"id":"(msg_[^"]+)"/ && !$seen{$1}++;
        $sum{turns}++; $chat{$f} = 1;
        for my $k (qw(input_tokens cache_read_input_tokens cache_creation_input_tokens output_tokens)) { $sum{$k} += $1 if $l =~ /"usage":\{[^}]*?"$k":(\d+)/ || $l =~ /"$k":(\d+)/ }
      } elsif ($l =~ /"type":"user"/) {
        while ($l =~ /"tool_use_id":"([^"]+)"/g) {
          my ($id, $at) = ($1, pos $l);
          next if $seen{$id}++;
          my $n = 0;
          # the result is a string, or a list of blocks with text in them; what follows it in the line is Claude Code's own copy
          my $part = substr $l, $at, 400_000;
          $part =~ s/"toolUseResult":.*//s;
          if ($part =~ /^[^"]*(?:"type":"tool_result",)?"content":"((?:[^"\\]++|\\.)*+)"/) { $n = length $1 }
          else { $n += length $1 while $part =~ /"text":"((?:[^"\\]++|\\.)*+)"/g }
          my $t = $tool{$id} or next;
          my $name = $t->[0] =~ /^mcp__(.+?)__/ ? "$1 (MCP)" : $t->[0];
          $size{$name} += $n; $count{$name}++;
          push @big, [$n, $name, $t->[1] // ''] if $n > 8000;
        }
      }
    }
  }
  my $span = $days == 1 ? 'the last 24 hours' : "the last $days days";
  if (!$sum{turns}) { print "No Claude Code sessions on this computer in $span.\n"; return }
  $_ //= 0 for @sum{qw(input_tokens cache_read_input_tokens cache_creation_input_tokens output_tokens)};
  my $in  = $sum{input_tokens} + $sum{cache_read_input_tokens} + $sum{cache_creation_input_tokens};
  my $avg = $in / $sum{turns};
  my $k   = sub { my $v = shift; return $v >= 1e6 ? sprintf('%.1fM', $v / 1e6) : $v >= 1000 ? sprintf('%.0fk', $v / 1000) : sprintf '%.0f', $v };
  printf "In %s: %s and %s.\n", $span, plural(scalar keys %chat, 'session', 'sessions'), plural($sum{turns}, 'request', 'requests');
  printf "Each request sent %s tokens on average, because Claude gets the whole conversation again every time.\n\n", $k->($avg);
  my $all = 0; $all += $_ for values %size;
  if ($all) {
    print "What tools put into the conversation (about 4 characters a token):\n\n| Tool | Tokens | Share | Calls |\n|---|---|---|---|\n";
    my @t = sort { $size{$b} <=> $size{$a} } keys %size;
    printf "| %s | %s | %.0f%% | %s |\n", $_, $k->($size{$_} / 4), 100 * $size{$_} / $all, commas($count{$_}) for grep { defined } @t[0 .. 5];
  }
  @big = sort { $b->[0] <=> $a->[0] } @big;
  if (@big) {
    print "\nThe biggest single results:\n\n";
    for (grep { defined } @big[0 .. 4]) { my $c = $_->[2]; $c =~ s/\\[nt]/ /g; $c =~ s/\\(.)/$1/g; $c =~ s/`//g; $c =~ s/\s+/ /g; printf "- %s tokens: %s%s\n", $k->($_->[0] / 4), $_->[1], $c ne '' ? ' `' . substr($c, 0, 70) . (length $c > 70 ? '...' : '') . '`' : '' }
  }
  my @do;
  push @do, sprintf 'Conversations are long (%s tokens per request). Start a new topic with /clear, and use /compact when you stay on the same one.', $k->($avg) if $avg > 80_000;
  push @do, sprintf '%.0f%% of what was sent was not in the cache yet, and that part costs far more. Long breaks do this: finish a task before you leave it, or start fresh when you are back.', 100 * $sum{cache_creation_input_tokens} / $in if $in && $sum{cache_creation_input_tokens} / $in > 0.15;
  my ($mcp) = sort { $size{$b} <=> $size{$a} } grep { /\(MCP\)$/ } keys %size;
  push @do, sprintf '%s returned %s tokens. Turn it off with /mcp in projects that do not need it.', $mcp, $k->($size{$mcp} / 4) if $mcp && $size{$mcp} > 0.15 * $all;
  push @do, 'Reading files is the largest part. Name the file and the function you mean, so Claude does not have to look around.' if $all && ($size{Read} // 0) > 0.5 * $all;
  my $md = ($ENV{CLAUDE_CONFIG_DIR} || "$home/.claude") . '/CLAUDE.md';
  for my $f ($md, 'CLAUDE.md') { push @do, sprintf '%s is %s tokens and goes along with every request. Shorten it, or move parts into skills.', $f eq $md ? 'Your own CLAUDE.md' : 'The CLAUDE.md of this project', $k->((-s $f) / 4) if (-s $f || 0) > 12_000 }
  if (@do) { print "\nWhat would help most:\n\n"; print "- $_\n" for @do }
  printf "\n%s not read, to keep this quick. Ask for fewer days to see everything.\n", plural($left, 'older log was', 'older logs were') if $left;
  return;
}

if ($mode eq 'start') {
  # resuming a long conversation after a break: tell the person (not Claude) what the next message costs
  if (on('resume_hint') && !-t STDIN) {
    my $raw = do { local $/; <STDIN> } // '';
    my ($n) = $raw =~ /"context_tokens"\s*:\s*(\d+)/;
    if ($n && $n >= 100_000 && $raw =~ /"source"\s*:\s*"(?:resume|fork)"/ && $raw =~ /"prompt_cache_likely_expired"\s*:\s*true/) {
      my ($usd) = $raw =~ /"estimated_cache_write_usd"\s*:\s*([\d.]+)/;
      $hint = sprintf 'yare-saver: this conversation is %dk tokens and no longer cached, so your next message sends all of it at full price%s. New topic? /clear first. Staying on it for a while? /compact.', $n / 1000, $usd && $usd >= 0.01 ? sprintf(' (about $%.2f)', $usd) : '';
    }
  }
  exit 0 unless on('shorten') || on('skip_repeats') || $hint;
  my @say;
  push @say, 'Run builds and tests as plain commands, without "| tail", "| head" or "; echo $?": when they pass, the output is shortened for you.' if on('shorten');
  push @say, 'If a test run is skipped because the same code already passed or failed, that result is real and you can use it.' if on('skip_repeats');
  my @out;
  push @out, '"systemMessage":"' . $hint . '"' if $hint;
  push @out, '"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"' . join(' ', map { s/"/\\"/gr } @say) . '"}' if @say;
  print '{', join(',', @out), '}';
  exit 0;
}
if ($mode eq 'report') { report(@ARGV); exit 0 }
if ($mode eq 'usage') { usage(@ARGV); exit 0 }
eval {
  binmode STDIN;
  my $raw = do { local $/; <STDIN> } // '';
  # most commands are of no interest: leave before loading the JSON reader
  exit 0 unless ($mode eq 'after' && length $raw > $MIN) || $raw =~ /test|lint|check|build|make|install|\bci\b|tsc|types|mypy|pyright|ruff|vet|clippy|rspec|jest|yarn|sync|webpack|turbo|vite|next|rollup|\bnx\b|\badd\b|\bi\b|update|upgrade|assemble|package|restore|download|"Read"|yare-saver|"command"\s*:\s*"\s*(?:cat|less|more|bat) /;
  exit 0 if $raw =~ /"tool_name"\s*:\s*"Read"/ && $raw !~ /lock|\.sum|\.map|\.min\.|shrinkwrap|Package\.resolved|\.(?:log|csv|tsv|jsonl|ndjson|sql|svg|snap|har)"|yare-saver/i;
  require JSON::PP;
  my $in = JSON::PP->new->utf8->decode($raw);
  $mode eq 'before' ? before($in) : $mode eq 'after' ? after($in) : $mode eq 'failed' ? failed($in) : ();
  1;
};
exit 0;

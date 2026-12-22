#!/usr/bin/env perl
# Yare Saver: the hook behind the plugin. It reads what Claude Code sends on stdin and answers with JSON.
#
#   saver.pl start         SessionStart: one line that tells Claude how to run builds and tests
#   saver.pl before        PreToolUse for Bash and Read: skips a repeated test run, guards generated files
#   saver.pl after         PostToolUse for Bash: shortens the output of a build, test or install that passed
#   saver.pl report DAYS   what it saved, as text
#
# It never approves a command, never changes one, and makes no network calls. If anything goes wrong it stays silent and
# Claude Code carries on as if the plugin were not there. It writes only to its own data folder.
# Needs only perl, which macOS, Git for Windows and nearly every Linux already have.
use strict;
use warnings;

my $FRESH   = 30 * 60;         # a pass counts for this long
my $KEEP    = 7 * 86400;       # full logs are deleted after this long
my $MIN     = 3000;            # shorter output than this is left alone
my $mode    = shift // '';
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
  my ($text) = @_;
  $text =~ s/\e\[[0-9;?]*[A-Za-z]//g;
  $text =~ s/\r\n/\n/g;
  $text =~ s/[^\n]*\r(?!\n)//g;                 # progress bars redraw one line
  my @l = split /\n/, $text;
  my $n = @l;
  for (@l) { $_ = substr($_, 0, 300) . ' ...' if length > 300 }
  my $from = $n > 20 ? $n - 20 : 0;
  my (@keep, %seen, $more);
  for my $i (0 .. $from - 1) {
    next unless $l[$i] =~ /\b(?:warn(?:ing)?s?|errors?|fail\w*|deprecated|vulnerab\w+|skipped|panic|exception)\b/i;
    (my $k = $l[$i]) =~ s/\d+/0/g;
    next if $seen{$k}++;
    if (@keep < 25) { push @keep, $l[$i] } else { $more++ }
  }
  push @keep, "... and $more more lines like these" if $more;
  return ($n, join "\n", (@keep ? (@keep, '...') : ()), @l[$from .. $n - 1]);
}

# ---- the two hooks ----

sub before {
  my ($in) = @_;
  my $t = $in->{tool_input} || {};
  if (($in->{tool_name} // '') eq 'Read') {
    my $f = $t->{file_path} // return;
    my $size = -s $f || 0;
    if (index($f, "$data/logs/") == 0) { note('reread', $size, 0); return }     # Claude wanted the full log after all: not a saving
    return if !on('guard') || defined $t->{limit} || defined $t->{offset} || $size < 20_000;
    return unless $f =~ m{(?:^|[/\\])(?:package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lock|Cargo\.lock|poetry\.lock|uv\.lock|Pipfile\.lock|composer\.lock|Gemfile\.lock|go\.sum|Podfile\.lock|Package\.resolved)$|\.min\.(?:js|css)$|\.(?:js|css)\.map$};
    return if asked($in, $f);
    note('guard', 0, 0);
    return answer('PreToolUse', permissionDecision => 'deny', permissionDecisionReason =>
      sprintf('This is a generated file of %d KB, so reading all of it costs a lot of tokens. Search it with Grep, or read a part with offset and limit. If you do need all of it, make the same call again and it will go through.', $size / 1024));
  }
  my $c = $t->{command} // return;
  if (index($c, "$data/logs/") >= 0) { my ($f) = $c =~ /(\Q$data\E\/logs\/[\w.-]+)/; note('reread', ($f && -s $f) || 0, 0); return }
  return if !on('skip_repeats') || $t->{run_in_background} || !is_check($c);
  my $cwd = $in->{cwd} // return;
  my $now = state_of($cwd, $c) // return;
  my $k   = key($cwd, same($c));
  my $old = load(folder("$data/passed") . "/$k");
  if (defined $old) {
    my ($state, $when, $secs, $chars, $who, $end) = split /\n/, $old, 6;
    if ($state eq $now && time - $when < $FRESH && !asked($in, $k)) {
      note('skip', $chars, $secs);
      my $same = $who eq ($in->{session_id} // '');
      return answer('PreToolUse', permissionDecision => 'deny', permissionDecisionReason =>
        'Not run again, because it already passed: ' . ($same ? 'you ran' : 'another Claude session ran') . ' this exact command here ' . ago(time - $when)
        . ", and no file has changed since. Treat it as passed. It ended with:\n\n$end\n\nIf the user asked for a fresh run, or you have another reason, make the same call again and it will go through.");
    }
  }
  # the state before the run: the pass only counts if nothing changes while it runs
  save(folder("$data/running") . '/' . key($in->{tool_use_id} // ''), join "\n", $now, time) if $in->{tool_use_id};
  return;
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
  ($lines, $short) = shorten($all) if $dull || is_check($c);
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
  # remember the pass, unless a file changed while it ran
  my $run = "$data/running/" . key($in->{tool_use_id} // '');
  my $was = load($run) // return;
  unlink $run;
  my ($state, $start) = split /\n/, $was;
  my $cwd = $in->{cwd} // return;
  return unless is_check($c) && $state eq (state_of($cwd, $c) // '');
  my $secs = defined $in->{duration_ms} ? $in->{duration_ms} / 1000 : time - $start;
  my @end = grep { /\S/ } split /\n/, $short;
  splice @end, 0, @end - 6 if @end > 6;
  my $end = join "\n", @end;
  utf8::encode($end);
  save(folder("$data/passed") . '/' . key($cwd, same($c)), join "\n", $state, time, sprintf('%.0f', $secs), $seen, $in->{session_id} // '', $end);
  return;
}
sub sweep { # old files go, at most once an hour
  my $mark = "$data/swept";
  return if -e $mark && time - (stat _)[9] < 3600;
  save($mark, '');
  for my $d (qw(logs passed running told)) {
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
      $n{$what}++; $ch{$what} += $c; $secs += $s if $what eq 'skip';
    }
  }
  $_ //= 0 for @n{qw(short skip guard reread)}, @ch{qw(short skip reread)};
  my $span = $days == 1 ? 'Last 24 hours' : "Last $days days";
  if (!$n{short} && !$n{skip} && !$n{guard}) { print "$span: nothing saved yet. It works when a build or test passes with long output, or when the same tests run twice.\n"; return }
  my $chars = $ch{short} + $ch{skip} - $ch{reread};
  $chars = 0 if $chars < 0;
  printf "%s: about %s tokens that Claude did not have to read.\n\n", $span, commas($chars / 4);
  printf "- %s shortened\n", plural($n{short}, 'long output', 'long outputs') if $n{short};
  printf "- %s skipped after passing on the same code%s\n", plural($n{skip}, 'test run', 'test runs'), $secs >= 60 ? sprintf(' (%s of testing)', plural(int($secs / 60 + 0.5), 'minute', 'minutes')) : $secs >= 1 ? sprintf(' (%s of testing)', plural(int $secs, 'second', 'seconds')) : '' if $n{skip};
  printf "- %s searched instead of read whole (not in the total)\n", plural($n{guard}, 'generated file', 'generated files') if $n{guard};
  printf "- %s read in full after all (taken off the total)\n", plural($n{reread}, 'log was', 'logs were') if $n{reread};
  print "\nAn estimate: 4 characters count as one token, and each output counts once, although Claude re-reads the conversation on every turn.\n";
  return;
}

if ($mode eq 'start') {
  exit 0 unless on('shorten') || on('skip_repeats');
  my @say;
  push @say, 'Run builds and tests as plain commands, without "| tail", "| head" or "; echo $?": when they pass, the output is shortened for you.' if on('shorten');
  push @say, 'If a test run is skipped because it already passed on the same code, that result is real and you can use it.' if on('skip_repeats');
  print '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"', join(' ', map { s/"/\\"/gr } @say), '"}}';
  exit 0;
}
if ($mode eq 'report') { report(@ARGV); exit 0 }
eval {
  binmode STDIN;
  my $raw = do { local $/; <STDIN> } // '';
  # most commands are of no interest: leave before loading the JSON reader
  exit 0 unless $raw =~ /test|lint|check|build|make|install|\bci\b|tsc|types|mypy|pyright|ruff|vet|clippy|rspec|jest|yarn|sync|webpack|turbo|vite|next|rollup|\bnx\b|\badd\b|\bi\b|update|upgrade|assemble|package|restore|download|"Read"|yare-saver/;
  exit 0 if $raw =~ /"tool_name"\s*:\s*"Read"/ && $raw !~ /lock|\.sum|\.map|\.min\.|shrinkwrap|Package\.resolved|yare-saver/;
  require JSON::PP;
  my $in = JSON::PP->new->utf8->decode($raw);
  $mode eq 'before' ? before($in) : $mode eq 'after' ? after($in) : ();
  1;
};
exit 0;

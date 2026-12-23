#!/usr/bin/env perl
# Yare Saver: the hook behind the plugin. It reads what Claude Code sends on stdin and answers with JSON.
#
#   saver.pl start         SessionStart: hands over the note from /yare-saver:fresh, or warns you before you resume a big session
#   saver.pl keep          saves that note
#   saver.pl compact       PreCompact: what must not get lost when Claude Code sums up a conversation
#   saver.pl prompt        UserPromptSubmit: remembers when you last wrote, and tells you when the conversation has become long
#   saver.pl before        PreToolUse: skips a repeated test run, shares one that is running, lets heavy builds take turns,
#                          guards big files, notices changes
#   saver.pl after         PostToolUse for Bash: takes passing tests and progress lines out of build and test output, tidies the rest
#   saver.pl failed        PostToolUseFailure for Bash: remembers that the tests failed on this code
#   saver.pl report DAYS   what it saved, as text
#   saver.pl usage DAYS    where the tokens went, from Claude Code's own logs, as text
#
# Two rules keep Claude's work as good as without it:
#   1. A line is left out only if it is known to be noise (see noise). A line nobody has seen before always stays.
#   2. A result is used again only if nothing happened since that could change it. In doubt, the tests run.
#
# It never approves a command, never changes one, and makes no network calls. If anything goes wrong it stays silent and
# Claude Code carries on as if the plugin were not there. It writes only to its own data folder.
# Needs only perl, which macOS, Git for Windows and nearly every Linux already have.
use strict;
use warnings;

my $FRESH   = 30 * 60;         # a pass counts for this long
my $FAILED  = 10 * 60;         # a failure for this long: a machine recovers sooner than code does
my $WAIT    = $ENV{YARE_SAVER_WAIT} // 60;   # the longest to wait for the same tests in another session, in seconds
my $TURN    = $ENV{YARE_SAVER_TURN} // 120;  # the longest a build waits for its turn, in seconds. Then it starts anyway
my $ROOM    = 0.4;             # with this much of the processor idle there is room for one more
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
my $DETAIL  = qr/(?:^|\s)(?:-v{1,3}|-s|--nocapture|--verbose|--list\S*|--json|--help|-h|--version|--dry-run|--print\S*|--showConfig|--reporters?\S*|-showBuildSettings|-list)(?=\s|=|$)/;
my $DETAIL_ONLY = qr/\s(?:--list\S*|--help|-h|--version|--dry-run|-showBuildSettings|-list)(?=\s|=|$)/;   # prints something and is done
# writes files, never ends, or talks to something outside the repository
my $NOREUSE = qr/--watch|(?:^|\s)-w\b|--fix|--write|(?:^|\s)-u\b|--update|--snapshot-update|--coverage|--cov\b|--ui\b|e2e|integration|smoke|live|staging|prod/i;

# "npm test 2>&1 | tail -30; echo $?" is "npm test" with an end that only shows less. Returns both.
my $WORD = qr/(?:[^|;&<>`\$"'\\\n]|"[^"`\$]*"|'[^']*')*/;
sub core {
  my ($c) = @_;
  $c =~ s/^\s+|\s+$//g;
  my $end = '';
  $end = $1 if $c =~ s/(\s*;\s*echo\s+["']?[\w :=-]*(?:\$\?|\$\{PIPESTATUS\[0\]\})["']?)$//;
  $end = $1 . $end while $c =~ s/(\s*\|\s*(?:tail(?!\s+-[fF])|head|grep|egrep)\b$WORD)$//;
  $c =~ s/\s+2>&1$//;
  return ($c, $end);
}
# The parts of "cd app && CI=1 npm test", or nothing when the shell does more than run things in a row
sub parts {
  my ($c) = core($_[0]);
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
# Worth shortening: a command with a build or a test in it, unless somebody asked for detail or is looking for something in
# the output. 1 when that is all it does, 2 when it does more, such as "cat package.json && npm test".
sub is_dull {
  my ($c) = @_;
  my @p = parts($c);
  return 1 if @p && (core($c))[1] !~ /grep/ && !grep { ($_ !~ $CHECK && $_ !~ $BUILD) || $_ =~ $DETAIL } @p;
  $c =~ s/"[^"`]*"|'[^']*'/x/g;
  return 0 if $c =~ /<</ || $c =~ /(?<![&>])&(?![&\d])/;            # a text that only mentions it, or a job in the background
  my $found = 0;
  for my $s (split /&&|\|\||;|\n/, $c) {
    next if $s =~ /[`(<>](?!&1)/;                                 # into a file or a variable: not on the screen
    my ($run, @pipe) = split /\|/, $s;
    ($run) = core($run // '');
    $run =~ s/^\s*(?:[A-Za-z_]\w*=\S*\s+)*//;
    $run =~ s/\s+/ /g;
    next unless $run =~ $CHECK || $run =~ $BUILD;
    return 0 if $run =~ $DETAIL || grep { !/^\s*(?:tail|head)\b(?!\s+-[fF])/ } @pipe;
    $found = 2;
  }
  return $found;
}
# A build or a test run, which can fill the whole machine. Installs mostly wait for the network, and a watcher never ends.
sub is_heavy {
  my ($c) = @_;
  $c =~ s/"[^"`]*"|'[^']*'/x/g;
  return 0 if $c =~ /<</;
  for my $s (split /&&|\|\||[|;&\n]/, $c) {
    $s =~ s/^\s*(?:[A-Za-z_]\w*=\S*\s+)*//;
    $s =~ s/\s+/ /g;
    next if $s =~ /^(?:$RUN (?:ci|install|i|add)|yarn(?= -|$)|(?:python3? -m )?pip|uv (?:sync|pip)|poetry install|bundle install|composer|brew|sudo|apt|go mod|dotnet restore|pod|shellcheck)\b/;
    return 1 if ($s =~ $CHECK || $s =~ $BUILD) && $s !~ $DETAIL_ONLY && $s !~ /--watch|\s-w\b|--ui\b/;
  }
  return 0;
}
# only looks at things: cannot change how a test ends
sub only_looks {
  my ($c) = @_;
  return 1 if is_check($c);
  $c =~ s/"[^"`\$]*"|'[^']*'/x/g;
  $c =~ s/\d?>&\d|\d?>\s*\/dev\/null//g;
  return 0 if $c =~ /[>`]|\$\(/;
  for (split /&&|\|\||[|;&\n]/, $c) {
    next if /^\s*$/;
    return 0 unless /^\s*(?:cd|ls|cat|head|tail|wc|grep|egrep|rg|pwd|echo|printf|tree|stat|file|which|type|date|sort|uniq|cut|jq|diff|true|sleep|less|sed(?!.*\s-\w*i)|find(?!.*-(?:exec|ok|delete|fprint))|git\s+(?:-C\s+\S+\s+)?(?:status|diff|log|show|branch|rev-parse|ls-files|blame|grep|add|commit|push))(?=\s|$)/;
  }
  return 1;
}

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
# If Claude keeps going around one of the plugin's ideas in a project, that idea is wrong there: stop it for a week.
sub mark { my ($dir, $what, $good) = @_; folder("$data/trust"); open my $h, '>>', "$data/trust/" . key($dir, $what) or return; syswrite $h, $good ? '+' : '-'; return }
sub trust {
  my ($dir, $what) = @_;
  my $t = substr(load("$data/trust/" . key($dir, $what)) // '', -12);
  my $bad = $t =~ tr/-//;
  return $bad < 3 || $bad * 3 < length($t);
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
# The folder a command runs in, and the repository around it
sub where {
  my ($cwd, $c) = @_;
  my $dir = $cwd;
  while (($c // '') =~ /(?:^|&&)\s*cd\s+("[^"\$`]+"|'[^']+'|(?!~)[^\s"'&|;\$`]+)/g) { (my $d = $1) =~ s/^["']|["']$//g; $dir = $d =~ m{^(?:/|[A-Za-z]:)} ? $d : "$dir/$d" }
  return $dir;
}
sub repo_of { # without starting git: this runs for every command
  my ($d) = @_;
  require Cwd;
  $d = Cwd::abs_path($d) // return;
  while (1) { return $d if -e "$d/.git"; $d =~ s{/[^/]*$}{} or return; return if $d eq '' }
}
# Something ran that could change how the tests end, without git seeing it: a build into an ignored folder, a service, a database
sub moved {
  my ($cwd, $c) = @_;
  require Time::HiRes;
  my %r = map { $_ => 1 } grep { defined } map { repo_of($_) } $cwd, where($cwd, $c);
  save(folder("$data/moved") . '/' . key($_), Time::HiRes::time() . " $$") for keys %r;
  return;
}
# One word for the state of the code: the commit, every changed or new file with its size and time, and what ran since.
sub state_of {
  my ($cwd, $c) = @_;
  $cwd = where($cwd, $c);
  my $top = git($cwd, 'rev-parse', '--show-toplevel') // return;
  chomp $top;
  return if join(' ', parts($c)) =~ m{(?:^|[\s=:"'])(?:/|~|\.\./)};       # points outside: not ours to judge
  my $head = git($cwd, 'rev-parse', '-q', '--verify', 'HEAD') // return;
  my $st   = git($top, 'status', '--porcelain=v1', '-z', '--untracked-files=all', '--no-renames') // return;
  my @f    = map { substr $_, 3 } grep { length > 3 } split /\0/, $st;
  return if @f > 2000;
  require Digest::MD5; require Time::HiRes;
  my $s = $head . $st . (load("$data/moved/" . key(repo_of($cwd) // $top)) // '');
  # files git ignores but a test can depend on
  for my $f (map({ "$top/$_" } @f), map { my $d = $_; map { "$d/$_" } '.env', '.env.local', '.env.test', 'node_modules/.package-lock.json', 'node_modules/.modules.yaml', 'node_modules/.yarn-integrity', '.venv/pyvenv.cfg' } $top, $cwd) {
    my @t = Time::HiRes::stat($f);
    $s .= "\0$f:" . (@t ? "$t[7]:$t[9]" : '-');
  }
  return Digest::MD5::md5_hex($s);
}
# small differences in how the same thing is written
sub same { my ($c) = @_; $c =~ s/^\s+|\s+$//g; $c =~ s/\s+2>&1$//; $c =~ s/\b(npm|pnpm|yarn) run test(?=\s|$)/$1 test/g; return $c }
sub key { require Digest::MD5; return Digest::MD5::md5_hex(join "\0", map { my $x = $_; utf8::encode($x) if utf8::is_utf8($x); $x } @_) }

# ---- shorten ----

# Lines that say "this is fine" or "still busy", as the tools print them. This list is the whole of what can be left out:
# a warning, a failure, a print somebody added, or a line from a tool nobody here knows is not on it.
my $NOISE = qr/^(?:
    \s*[\x{2713}\x{2714}\x{221a}\x{25c7}]\s.* | \s*ok\ \d+\b.* | ok\s+\S+\s+(?:[\d.]+s|\(cached\)) | PASS\s\S.* | \s*---\ PASS:.* | ===\ (?:RUN|PAUSE|CONT|NAME)\b.*   # mocha, jest, vitest, TAP, go
  | test\ \S.*\ \.\.\.\ ok | (?:\S+\.py\ )?\.+\s*(?:\[\s*\d+%\])? | Test\ (?:Case|Suite)\ .*\ (?:started|passed)\b.* | \s+Passed\ \S.*\[.*\bms\]            # cargo, pytest, XCTest, dotnet
  | \s*\#\ Subtest:\ .* | \s+(?:---|\.\.\.|duration_ms:\ [\d.]+|type:\ '(?:test|suite)')                                                             # node --test
  | \[INFO\]\s*(?:-+|Down\w+(?:\ from)?\b.*|Running\ \S+|Tests\ run:\ \d+,\ Failures:\ 0,\ Errors:\ 0,\ Skipped:\ 0,\ Time\ elapsed.*)? | Progress\ \(\d+\):.* | >\ Task\ \S+(?:\ (?:UP-TO-DATE|NO-SOURCE|FROM-CACHE))?   # maven, gradle
  | \s+(?:Compiling|Checking|Downloading|Downloaded|Fresh|Documenting|Adding|Locking|Updating)\ \S+\ v\d.*                                    # cargo
  | \s*(?:Collecting\ \S|Downloading\ \S|Using\ cached\ \S|Requirement\ already\ satisfied:|Preparing\ metadata|Getting\ requirements\ to|Installing\ build\ dependencies|Building\ wheels?\ for|Created\ wheel\ for|Stored\ in\ directory:).*   # pip
  | (?:Get:\d+\ |Hit:\d+\ |Ign:\d+\ |Selecting\ previously\ unselected|Preparing\ to\ unpack|Unpacking\ \S|Setting\ up\ \S|Processing\ triggers\ for|\(Reading\ database).*    # apt
  | (?:==>\ (?:Downloading|Fetching|Pouring)\b|\#{3,}).* | Progress:\ resolved\ .* | npm\ (?:http|timing|sill|verb)\ .*                              # brew, pnpm, npm
  | \#\d+\ (?:sha256:|extracting\ |transferring\ |resolve\ |DONE\b|CACHED\b).*                                                                # docker
  | \[\s*(?:\d+%|\d+\/\d+)\]\ (?:Building|Linking|Built\ target|Compiling|Emitting|Merging|Wrapping|Planning|Copying|Write)\b.*                    # cmake, ninja, swift
  | make(?:\[\d+\])?:\ (?:Entering|Leaving)\ directory\ .* | \s*(?:\S*\/)?(?:gcc|g\+\+|cc|c\+\+|clang|clang\+\+|rustc|swiftc|javac)\ -.*               # make
  | (?:CompileC|CompileSwift\w*|Swift\w+|EmitSwiftModule|Ld|Libtool|CodeSign|Cp\w+|Copy\w*|Process\w+|ScanDependencies|ClangStatCache|Create\w+|MkDir|Touch|WriteAuxiliaryFile|RegisterExecutionPolicyException|Validate|GenerateDSYMFile|CompileAssetCatalog\w*|LinkStoryboards|RegisterWithLaunchServices|ExtractAppIntentsMetadata)\ .*\(in\ target\ .*   # xcodebuild
  | \ {4}(?:cd\ \/|export\ \w+\\?=|builtin-\w|write-file\ |\/Applications\/Xcode).*
)$/x;
# passing, but something about it is worth knowing: slow, or partly skipped
my $EVEN_SO = qr/\(\d{4,}\s?ms\)|\s\d{4,}ms$|\(\d+(?:\.\d+)?\s?s\)$|\#\s*(?:SKIP|TODO)\b|\|\s*\d+\s+(?:skipped|failed|todo)|\bwarn(?:ing)?s?:/i;

sub noise { return $_[0] =~ $NOISE && $_[0] !~ $EVEN_SO }

# Takes the noise out. Returns how many lines are gone, and the rest, in order and unchanged.
sub shorten {
  my ($text, $mixed) = @_;
  $text =~ s/\e\[[0-9;?]*[A-Za-z]//g;
  $text =~ s/\r\n/\n/g;
  $text =~ s/[^\n]*\r(?!\n)//g;                 # progress bars redraw one line
  my @l = split /\n/, $text;
  my @gone = map { noise($_) } @l;
  # The name of a group of tests, when everything in it went: "  cart" above "    works". It moves to one line at the end,
  # because something a test printed can look the same.
  my (@group, %times);
  my $deep = sub { $l[$_[0]] =~ /^( *)\S/ ? length $1 : -1 };
  my (@open);                                   # the lines below, from the inside out: [indent, all gone]
  for my $i (reverse 0 .. $#l) {
    my $d = $deep->($i);
    next if $d < 0;
    my ($in, $all) = (0, 1);
    while (@open && $open[-1][0] > $d) { my $o = pop @open; $in = $o->[0]; $all &&= $o->[1] }
    if (!$gone[$i] && $d >= 2 && $in == $d + 2 && $all) { $gone[$i] = 1; (my $g = $l[$i]) =~ s/^\s+|\s+$//g; unshift @group, $g unless $times{$g}++ }
    push @open, [$d, $gone[$i] ? 1 : 0];
    if (@open > 1 && $open[-2][0] == $d) { my $o = pop @open; $open[-1][1] &&= $o->[1] }
  }
  if ($mixed) { # something else is in here too, perhaps a file: touch only long blocks, which a file does not have
    my ($from, $many) = (0, 0);
    for my $i (0 .. @l) {
      if ($i < @l && ($gone[$i] || $l[$i] !~ /\S/)) { $many++ if $gone[$i]; next }
      if ($many < 10) { $gone[$_] = 0 for $from .. $i - 1 }
      ($from, $many) = ($i + 1, 0);
    }
    @group = ();
    %times = ();
    for my $i (grep { $gone[$_] && !noise($l[$_]) } 0 .. $#l) { (my $g = $l[$i]) =~ s/^\s+|\s+$//g; push @group, $g unless $times{$g}++ }
  }
  my ($n, @o) = (0);
  for my $i (0 .. $#l) {
    if ($gone[$i]) { $n++; next }
    if ($l[$i] !~ /\S/ && (!@o || $o[-1] !~ /\S/)) { $n++ if $i && $gone[$i - 1]; next }
    push @o, length $l[$i] > 2000 ? substr($l[$i], 0, 1500) . ' [...] ' . substr($l[$i], -400) : $l[$i];
  }
  push @o, '', 'All passed in: ' . join(' | ', map { $times{$_} > 1 ? "$_ (x$times{$_})" : $_ } @group) if @group;
  return ($n, join "\n", @o);
}

# For any other command: the same content in fewer characters. Returns the text, and whether something was left out.
sub tidy {
  my ($text, $c) = @_;
  # the text of a file stays as it is: Claude may need it to the letter to edit it
  return ($text, 0) if $c =~ /(?:^|[;&|(\n]\s*)(?:cat|head|tail|sed|awk|less|more|bat|nl|git\s+(?:show|diff))\b/;
  # a search that hits a very long line: show the part around the hit
  my ($hit) = $c =~ /\b(?:grep|rg)\b[^|]*?(?:"([^"]+)"|'([^']+)')/ ? grep { defined } $1, $2 : ();
  $text =~ s/\e\[[0-9;?]*[A-Za-z]//g;
  $text =~ s/\r\n/\n/g;
  $text =~ s/[^\n]*\r(?!\n)//g;
  # JSON without its indentation
  if ($text =~ /^\s*[\[{]/ && length $text < 400_000 && eval { JSON::PP->new->decode($text); 1 }) {
    $text =~ s/("(?:[^"\\]++|\\.)*+")|\s+/defined $1 ? $1 : ''/ge;
    return ($text, 0);
  }
  my ($cut, $same, @o) = (0, 0);
  my $flush = sub { push @o, $same > 1 ? "[the line above, $same more times]" : $o[-1] if $same; $same = 0 };
  for my $l (split /\n/, $text, -1) {
    if (@o && $l eq $o[-1] && length $l) { $same++; next }
    $flush->();
    if (length $l > 2000) { my $at = defined $hit && $l =~ /\Q$hit\E/i ? $-[0] : 0;
      $at = $at > 700 ? $at - 500 : 0;
      $l = ($at ? substr($l, 0, 200) . ' [...] ' : '') . substr($l, $at, 1000) . ' [... ' . (length($l) - 1000) . ' more characters on this line]'; $cut = 1 }
    push @o, $l;
  }
  $flush->();
  return (join("\n", @o), $cut);
}

# ---- the hooks ----

# files nobody reads from top to bottom: written by a tool, or data
sub guard {
  my ($in, $f, $size) = @_;
  return 0 if !on('guard') || $size < 20_000 || !trust($in->{cwd} // '', 'guard');
  my $made = $f =~ m{(?:^|[/\\])(?:package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lock|Cargo\.lock|poetry\.lock|uv\.lock|Pipfile\.lock|composer\.lock|Gemfile\.lock|go\.sum|Podfile\.lock|Package\.resolved)$|\.min\.(?:js|css)$|\.(?:js|css)\.map$};
  return 0 unless $made || ($size > 100_000 && $f =~ /\.(?:log|csv|tsv|jsonl|ndjson|sql|svg|snap|har)$/i);
  if (asked($in, $f)) { note('unguard', 0, 0); mark($in->{cwd} // '', 'guard', 0); return 0 }
  note('guard', 0, 0);
  mark($in->{cwd} // '', 'guard', 1);
  answer('PreToolUse', permissionDecision => 'deny', permissionDecisionReason =>
    sprintf('This is a %s file of %d KB, so reading all of it costs a lot of tokens. Search it with Grep, or read a part with offset and limit. If you do need all of it, make the same call again and it will go through.', $made ? 'generated' : 'data', $size / 1024));
  return 1;
}

sub prompt { # nothing of what you wrote is kept, only when, and whether it sounds like "run it"
  my ($in) = @_;
  save(folder("$data/turn") . '/' . key($in->{session_id} // ''), time . ' ' . (($in->{prompt} // '') =~ /\b(?:re-?run|run|again|test|tests|testing|lint|check|checks|verify|try|retry|flak\w+)\b/i ? 1 : 0));
  # you wrote, so nothing of this conversation is running in the foreground any more, even if you stopped it with Esc
  for (glob_run("$data/turns")) { unlink $_ if ((split /\n/, load($_) // '')[0] // '') eq ($in->{session_id} // '') . '/' }
  sweep();
  # Everything said so far goes along with every request. Say so when a conversation gets long: once at each step, to you, not to Claude.
  my $f = $in->{transcript_path};
  return unless on('resume_hint') && defined $f && !ref $f && open my $h, '<:raw', $f;
  my $size = -s $h;
  seek $h, $size - 200_000, 0 if $size > 200_000;
  my $tail = do { local $/; <$h> } // '';
  my ($last) = $tail =~ /.*"usage"\s*:\s*\{([^\n]*)/s or return;       # the last request, and what was sent with it
  my $n = 0;
  for my $k (qw(input_tokens cache_creation_input_tokens cache_read_input_tokens)) { $n += $1 if $last =~ /"$k"\s*:\s*(\d+)/ }
  my $told = "$data/long/" . key($in->{session_id} // '');
  my $before = load($told) // 0;
  unlink $told if $n < 100_000;                                       # after /compact it starts over
  my ($step) = grep { $n >= $_ } 600_000, 300_000, 150_000 or return;
  return if $before >= $step;
  folder("$data/long");
  save($told, $step);
  print JSON::PP->new->ascii->encode({ systemMessage => sprintf 'yare-saver: this conversation is %dk tokens, and all of it goes along with every step Claude takes. New topic? /clear. Same topic? /yare-saver:fresh, then /clear: Claude carries on from a short note.', $n / 1000 });
  return;
}
sub before {
  my ($in) = @_;
  my $t = $in->{tool_input} || {};
  if (($in->{tool_name} // '') !~ /^(?:Read|Bash)$/) { moved($in->{cwd}, '') if defined $in->{cwd}; return }   # an edit, or a tool that can do anything
  if (($in->{tool_name} // '') eq 'Read') {
    my $f = $t->{file_path} // return;
    my $size = -s $f || 0;
    if (index($f, "$data/logs/") == 0) { note('reread', $size, 0); mark($in->{cwd} // '', 'shorten', 0); return }     # Claude wanted the full log after all: not a saving
    return if defined $t->{limit} || defined $t->{offset};
    return guard($in, $f, $size);
  }
  my $c = $t->{command} // return;
  if (index($c, "$data/logs/") >= 0) { my ($f) = $c =~ /(\Q$data\E\/logs\/[\w.-]+)/; note('reread', ($f && -s $f) || 0, 0); mark($in->{cwd} // '', 'shorten', 0); return }
  my $cwd = $in->{cwd} // return;
  moved($cwd, $c) unless only_looks($c);
  if ($c =~ /^\s*(?:cat|less|more|bat)\s+(["']?)([^\s"'|;&<>\$`*?]+)\1\s*$/) {   # the same file, by way of the shell
    my $f = $2 =~ m{^(?:/|[A-Za-z]:)} ? $2 : "$cwd/$2";
    return if guard($in, $f, -s $f || 0);
  }
  return if $t->{run_in_background};
  my $reuse = on('skip_repeats') && is_check($c) && trust($cwd, 'skip');
  my $now = $reuse ? state_of($cwd, $c) : undef;
  my $k   = key($cwd, same($c));
  my $fly = "$data/inflight/$k";
  if (defined $now) {
    return if known($in, $k, $now);
    # The same tests, on the same code, are running in another session right now: wait for that result, not for a second run
    if (my $f = load($fly)) {
      my ($state, $start, $who) = split /\n/, $f;
      if ($state eq $now && $who ne who($in) && time - $start < 600) {
        my $end = time + $WAIT;
        select undef, undef, undef, 0.3 while time < $end && (load($fly) // '') eq $f;
        $now = state_of($cwd, $c);
        return if defined $now && known($in, $k, $now);
      }
    }
  }
  if (on('take_turns') && is_heavy($c) && my_turn($in) && defined $now) {   # it waited: another session may have run the same tests by now
    $now = state_of($cwd, $c);
    if (defined $now && known($in, $k, $now)) { leave($in); return }
  }
  # the state before the run: the result only counts if nothing changes while it runs
  if (defined $now && $in->{tool_use_id}) {
    save(folder("$data/running") . '/' . key($in->{tool_use_id}), join "\n", $now, time);
    folder("$data/inflight");
    save($fly, join "\n", $now, time, who($in), $in->{tool_use_id});
  }
  return;
}

# ---- taking turns ----
#
# Three builds at once each get a third of the processor, so all three are slow. In turns the first is done in a third of
# the time, and the last at about the same time as before. That only holds while the machine is full, so a build waits only if
#   - another session, another agent or you are building right now, and
#   - the processor is busy, or memory is short.
# It never waits longer than $TURN, never for its own session, and when it cannot tell, it starts.

# How much of the processor was idle during the last second: 0 to 1, -1 to look at everything again, or nothing if this system will not say
sub idle {
  my ($stop) = @_;                                                 # says when there is no need to look any longer
  return $ENV{YARE_SAVER_IDLE} if defined $ENV{YARE_SAVER_IDLE};   # for the tests
  if (-r '/proc/stat') {                                           # Linux, and Git for Windows
    my $look = sub { my ($l) = split /\n/, load('/proc/stat') // ''; my (undef, @n) = split ' ', $l // ''; my $all = 0; $all += $_ for @n[0 .. ($#n < 7 ? $#n : 7)]; return ($all, ($n[3] // 0) + ($n[4] // 0)) };
    my ($a, $i) = $look->();
    for (1 .. 8) { select undef, undef, undef, 0.125; return -1 if $stop && $stop->() }
    my ($b, $j) = $look->();
    return $b > $a ? ($j - $i) / ($b - $a) : undef;
  }
  return unless $^O eq 'darwin';
  my @l = split /\n/, `/usr/sbin/iostat -n 0 -c 2 -w 1 2>/dev/null` // '';   # the second line of numbers is the last second
  return @l >= 4 && $l[-1] =~ /^\s*(\d+)\s+(\d+)\s+(\d+)\s/ ? $3 / 100 : undef;
}
sub short_of_memory {
  return 0 if defined $ENV{YARE_SAVER_IDLE};
  if ($^O eq 'darwin') { return (`/usr/sbin/sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null` || 0) >= 2 }   # 1 is normal
  my $m = load('/proc/meminfo') // return 0;
  my ($all) = $m =~ /^MemTotal:\s+(\d+)/m;
  my ($left) = $m =~ /^MemAvailable:\s+(\d+)/m;
  return $all && defined $left && $left / $all < 0.08;
}
# A build that no Claude session with this plugin started: yours, in a terminal or an editor, or another agent's
my $TOOL = qr{^(?:\S*/)?(?:
    xcodebuild(?=\s).*\b(?:build|test|archive)\b | (?:cargo|swift|go)\s+(?:build|test|check|clippy|vet|nextest)\b | swift-(?:build|test)\b | rustc\s | swift-frontend\s | clang\s.*\s-c\s | ninja\b | cmake\s+--build
  | (?:python[\d.]*\s+)?(?:-m\s+|\S*/)?pytest\b
  | (?:node|bun)\s+(?:\S*/)?(?:jest|tsc|webpack|eslint|(?:next|vite|turbo|nx)(?:\.m?js)?\s+build|vitest(?:\.m?js)?\s+run)\b
)}x;
sub yours {
  my $ps = $ENV{YARE_SAVER_PS} // ($^O =~ /^(?:msys|cygwin|MSWin32)$/ ? '' : `ps -axww -o pid= -o ppid= -o etime= -o args= 2>/dev/null`) // '';
  my (%up, %args, @hit);
  for (split /\n/, $ps) {
    my ($pid, $ppid, $age, $args) = /^\s*(\d+)\s+(\d+)\s+(\S+)\s+(.*)/ or next;
    ($up{$pid}, $args{$pid}) = ($ppid, $args);
    # more than ten minutes, or a watcher: that is not a build you are waiting for
    push @hit, $pid if $args =~ $TOOL && $args !~ /--?watch|\s-w\b|\sdev\b|--version|--help/ && $age =~ /^(?:0?\d:)?\d\d$/;
  }
  for my $pid (@hit) {
    my ($p, $claude, $n) = ($pid, 0, 0);
    while ($p && $p > 1 && $n++ < 40) { $claude = 1, last if ($args{$p} // '') =~ m{(?:^|/)claude(?:\.exe)?(?=\s|$)|^(?:\S*/)?(?:node|bun)\s+\S*claude}; $p = $up{$p} }
    return 1 unless $claude;
  }
  return 0;
}
sub leave { my ($in) = @_; unlink "$data/turns/run-" . key($in->{tool_use_id}) if defined $in->{tool_use_id}; return }
# Comes back when this build may start. True if it had to wait.
sub my_turn {
  my ($in) = @_;
  return 0 if !defined $in->{tool_use_id} || !trust('', 'turns');
  require Time::HiRes;
  my $dir    = folder("$data/turns");
  my $began  = Time::HiRes::time();
  my $ticket = sprintf 'wait-%015.3f-%d', $began, $$;
  my $go     = 0;
  my $waited = 0;
  open my $door, '>>', "$data/turns.door" or return 0;
  while (1) {
    flock $door, 2;                                                # one at a time from here
    my ($mine, $others, $newest, $first) = line_up($dir, $ticket, who($in));
    my $now  = Time::HiRes::time();
    my $late = $now - $began >= $TURN;
    # when its own session is building already, that build may be waiting for this call
    $go = 1 if $mine || $late || ($first && !$others && !yours());
    if (!$go && $first && $now - $newest >= 2) {                   # a build needs a moment before it shows
      flock $door, 8;
      $go = roomy(sub { $others && !(line_up($dir, $ticket, who($in)))[1] });
      flock $door, 2;
      $go = 0 if $go && (line_up($dir, $ticket, who($in)))[2] > $now;   # somebody started while this one looked
    }
    if ($go) {
      save("$dir/run-" . key($in->{tool_use_id}), join "\n", who($in), Time::HiRes::time());
      unlink "$dir/$ticket";
      flock $door, 8;
      return 0 unless $waited;
      note('turn', 0, sprintf '%.0f', Time::HiRes::time() - $began);
      mark('', 'turns', $late ? 0 : 1);
      return 1;
    }
    save("$dir/$ticket", '');                                      # still here
    $waited = 1;
    flock $door, 8;
    select undef, undef, undef, 0.15;
  }
}
# Who is building, and is anybody ahead of this ticket?
sub line_up {
  my ($dir, $ticket, $me) = @_;
  my ($mine, $others, $newest, $first) = (0, 0, 0, 1);
  opendir my $h, $dir or return (1, 0, 0, 1);
  for my $f (readdir $h) {
    if ($f =~ /^run-/) {
      my ($who, $start) = split /\n/, load("$dir/$f") // '';
      next unless defined $start;
      if (time - $start > 900) { unlink "$dir/$f" }                # lost track of it
      elsif ($who eq $me) { $mine = 1 }
      else { $others++; $newest = $start if $start > $newest }
    }
    elsif ($f =~ /^wait-/ && $f lt $ticket) {
      my $seen = (stat "$dir/$f")[9] // next;
      if (time - $seen > 10) { unlink "$dir/$f" } else { $first = 0 }   # no sign for 10 seconds: gone
    }
  }
  return ($mine, $others, $newest, $first);
}
sub glob_run { my ($d) = @_; opendir my $h, $d or return; return map { "$d/$_" } grep { /^run-/ } readdir $h }
sub roomy { my $i = idle(@_); return 1 unless defined $i; return $i >= $ROOM && !short_of_memory() }
sub who { return ($_[0]{session_id} // '') . '/' . ($_[0]{agent_id} // '') }   # subagents share the session's id
# Answers for Claude when this command already ran on exactly this code
sub known {
  my ($in, $k, $now) = @_;
  my ($turn, $run) = split / /, load("$data/turn/" . key($in->{session_id} // '')) // '0 0';
  for my $how (qw(passed failed)) {
    my $old = load("$data/$how/$k") // next;
    my ($state, $when, $secs, $chars, $who, $code, $end) = split /\n/, $old, 7;
    next if $state ne $now || time - $when >= ($how eq 'passed' ? $FRESH : $FAILED);
    next if $when <= $turn && ($run || $how eq 'failed');       # you wrote since: you want it run, or you may have fixed something
    if (asked($in, $k)) { note('undo', $chars, $secs); mark($in->{cwd}, 'skip', 0); next }
    note($how eq 'passed' ? 'skip' : 'again', $chars, $secs);
    mark($in->{cwd}, 'skip', 1);
    my $mine = $who eq ($in->{session_id} // '');
    $end = ending(6, $end) if $mine;                            # Claude has seen the rest
    answer('PreToolUse', permissionDecision => 'deny', permissionDecisionReason =>
      sprintf("Not run again: %s ran this exact command %s, and nothing has changed since, so this result still stands. Exit code %s. It ended with:\n\n%s\n\nTo run it anyway, make the same call again. Do that if it depends on something outside the code, or fails only sometimes.",
        $mine ? 'you' : 'another Claude session', ago(time - $when), $code, $end));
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
  $e = substr $e, -3000 if length $e > 3000;
  utf8::encode($e) if utf8::is_utf8($e);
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
  leave($in);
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
  ($lines, $short) = shorten($all, $dull == 2) if $dull || is_check($c);
  my $left = 'passing tests and progress lines, nothing else';
  if ($file && $dull && length $short > 9000) {   # Claude Code would show 2,000 characters of this: show the beginning and the ending
    $short = substr($short, 0, 3000) . "\n[... the middle is only in the log ...]\n" . substr($short, -5000);
    $left  = 'passing tests, progress lines and the middle';
  }
  if ($dull && on('shorten') && trust($in->{cwd} // '', 'shorten') && length $all > $MIN && length($all) - length($short) > $MIN / 2) {
    my $log = folder("$data/logs") . '/' . time . "-$$.log";
    my $raw = $all;
    utf8::encode($raw);
    if (save($log, $raw)) {
      my $text = "$short\n\n[yare-saver left out $lines lines: $left. All of it: $log]";
      if (length $text < length $all) {
        mark($in->{cwd} // '', 'shorten', 1);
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
  moved($in->{cwd}, $c) if defined $in->{cwd} && !only_looks($c);         # it is done only now
  # remember the pass, unless a file changed while it ran
  my ($k, $state, $secs, $run) = finished($in, $c) or return;
  if ($state) {
    save(folder("$data/passed") . "/$k", join "\n", $state, time, sprintf('%.0f', $secs), $seen, $in->{session_id} // '', 0, ending(30, $short));
    unlink "$data/failed/$k";
  }
  landed($in, $k, $run);
  return;
}
sub failed {
  my ($in) = @_;
  leave($in);
  my $c = $in->{tool_input}{command} // return;
  my $e = $in->{error} // '';
  moved($in->{cwd}, $c) if defined $in->{cwd} && !only_looks($c);
  my ($k, $state, $secs, $run) = finished($in, $c) or return;
  # only an ordinary "tests failed": not a crash, a missing program, a signal or a time limit
  if ($state && !ref $e && !$in->{is_interrupt} && $e =~ /^Exit code (\d+)/ && $1 < 126 && $e !~ /timed? ?out|ECONN|EADDRINUSE|ENOTFOUND|connection refused|No space left/i) {
    save(folder("$data/failed") . "/$k", join "\n", $state, time, sprintf('%.0f', $secs), length $e, $in->{session_id} // '', $1, ending(30, (shorten($e))[1]));
    unlink "$data/passed/$k";
  }
  landed($in, $k, $run);
  return;
}
sub sweep { # old files go, at most once an hour
  my $mark = "$data/swept";
  return if -e $mark && time - (stat _)[9] < 3600;
  save($mark, '');
  for my $d (qw(logs trust passed failed running inflight told turn turns moved long)) {
    opendir my $h, "$data/$d" or next;
    for (readdir $h) { my $f = "$data/$d/$_"; unlink $f if -f $f && time - (stat _)[9] > ($d eq 'logs' || $d eq 'trust' ? $KEEP : 86400) }
  }
  return;
}

# ---- report ----

sub commas { my $n = reverse sprintf '%d', $_[0]; $n =~ s/(\d{3})(?=\d)/$1,/g; return scalar reverse $n }
sub plural { my ($n, $one, $many) = @_; return $n == 1 ? "1 $one" : commas($n) . " $many" }
sub report {
  my $days = ($_[0] // '') =~ /^(\d{1,3})$/ && $1 > 0 ? $1 : 7;
  my (%n, %ch, $secs, $wait);
  $secs = $wait = 0;
  if (open my $h, '<', "$data/saved.tsv") {
    while (<$h>) {
      chomp;
      my ($t, $what, $c, $s) = split /\t/;
      next unless defined $s && $t =~ /^\d+$/ && $t > time - $days * 86400;
      $n{$what}++; $ch{$what} += $c; $secs += $what eq 'undo' ? -$s : $s if $what =~ /^(?:skip|again|undo)$/; $wait += $s if $what eq 'turn';
    }
  }
  $_ //= 0 for @n{qw(short skip again tidy guard reread undo unguard turn)}, @ch{qw(short skip again tidy reread undo)};
  my $span = $days == 1 ? 'Last 24 hours' : "Last $days days";
  if (!grep { $_ } @n{qw(short skip again tidy guard turn)}) { print "$span: nothing saved yet. It works when a command prints a lot, or when the same tests run twice on the same code, or when two sessions build at once.\n"; return }
  my $chars = $ch{short} + $ch{skip} + $ch{again} + $ch{tidy} - $ch{reread} - $ch{undo};
  $chars = 0 if $chars < 0;
  $secs  = 0 if $secs < 0;
  printf "%s: about %s tokens that Claude did not have to read.\n\n", $span, commas($chars / 4);
  printf "- %s shortened (passing tests and progress lines left out)\n", plural($n{short}, 'long output', 'long outputs') if $n{short};
  printf "- %s tidied\n", plural($n{tidy}, 'other output', 'other outputs') if $n{tidy};
  my @runs = (($n{skip} ? "$n{skip} had already passed" : ()), ($n{again} ? "$n{again} had just failed" : ()));
  printf "- %s not repeated on unchanged code: %s%s\n", plural($n{skip} + $n{again}, 'test run', 'test runs'), join(', ', @runs),
    $secs >= 60 ? sprintf('. That is %s of testing', plural(int($secs / 60 + 0.5), 'minute', 'minutes')) : $secs >= 1 ? sprintf('. That is %s of testing', plural(int $secs, 'second', 'seconds')) : '' if @runs;
  printf "- %s searched instead of read whole (not in the total)\n", plural($n{guard}, 'big file', 'big files') if $n{guard};
  printf "- %s read after all (taken off the total)\n", plural($n{reread}, 'full log was', 'full logs were') if $n{reread};
  printf "- %s run anyway (taken off the total)\n", plural($n{undo}, 'skipped test was', 'skipped tests were') if $n{undo};
  printf "- %s a turn instead of competing for the processor, %s on average\n", plural($n{turn}, 'build waited for', 'builds waited for'), plural(int($wait / $n{turn} + 0.5), 'second', 'seconds') if $n{turn};
  my $around = $n{reread} + $n{undo} + $n{unguard};
  printf "- Claude went around it %s, which costs an extra step each time\n", plural($around, 'time', 'times') if $around;
  opendir my $d, "$data/trust"; my $off = $d ? grep { my $t = substr(load("$data/trust/$_") // '', -12); my $b = $t =~ tr/-//; $b >= 3 && $b * 3 >= length $t } readdir $d : 0;
  printf "- It turned itself off for %s where it did not fit the project\n", plural($off, 'thing', 'things') if $off;
  print "\nAn estimate: 4 characters count as one token, and each output counts once, although Claude re-reads the conversation on every turn.\n";
  return;
}

# ---- usage ----

# Where the tokens went, from the logs Claude Code keeps in your home folder. Only this computer, and nothing leaves it.
# What the same work would have cost with a short note and a new conversation (/yare-saver:fresh) each time it reached $size.
# $steps: what was sent and written, request by request, in one conversation. In tokens at the price of new input.
sub replay {
  my ($steps, $size) = @_;
  my ($start, $cuts, $after) = ($steps->[0][0], 0, 0);
  for (1 .. $#$steps) { if ($steps->[$_][0] < $steps->[$_ - 1][0] - 20_000) { $cuts++; $after += $steps->[$_][0] } }
  $after = $cuts ? $after / $cuts : 0;                                # how big compaction left it
  return if $size && $size < $start + 60_000;
  my ($now, $cost) = ($start, 2 * $start);
  for my $i (1 .. $#$steps) {
    my $more = $steps->[$i][0] - $steps->[$i - 1][0];
    my $cut  = $more < -20_000;
    $more = $steps->[$i][1] + 1500 if $cut;                           # an ordinary step's worth
    $more = 0 if $more < 0;
    if ($size ? $now + $more > $size : $cut) {
      # two steps to write the note, or one to sum up; then what the new start costs, and looking things up again
      $cost += $size ? 0.2 * $now + 7 * 2000 + 0.1 * $start + 2 * 10_000 : 0.1 * $now + 5 * 6000 + 2 * $after;
      $now = $size ? $start + 2000 : $after;
      $cost += 0.3 * $now + 2 * 10_000;
      $now += 10_000;
    }
    $cost += 0.1 * $now + 2 * $more + 5 * $steps->[$i][1];
    $now += $more;
  }
  return $cost;
}
sub fresh { # how much that would have saved, in percent, over all conversations; nothing if it hardly matters
  my ($was, $new) = (0, 0);
  for my $c (grep { @$_ > 1 } @_) { my $x = replay($c); my $y = replay($c, 150_000); $was += $x; $new += defined $y && $y < $x ? $y : $x }
  return $was && $new < 0.95 * $was ? 100 - 100 * $new / $was : 0;
}
sub usage {
  my $days = ($_[0] // '') =~ /^(\d{1,3})$/ && $1 > 0 ? $1 : 7;
  require File::Find; require Time::HiRes;
  my $dir  = ($ENV{CLAUDE_CONFIG_DIR} || "$home/.claude") . '/projects';
  my $from = time - $days * 86400;
  my @g = gmtime $from;
  my $iso = sprintf '%04d-%02d-%02dT%02d:%02d', $g[5] + 1900, $g[4] + 1, @g[3, 2, 1];
  my @files;
  File::Find::find({ no_chdir => 1, wanted => sub { my @s = stat; push @files, [$_, $s[9]] if /\.jsonl$/ && @s && $s[9] > $from } }, $dir) if -d $dir;
  my ($stop, $left, %tool, %size, %count, %seen, %sum, @big, %chat, %steps) = (Time::HiRes::time() + 20, 0);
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
        if ($f !~ m{[/\\]subagents[/\\]}) {
          my %u; for my $k (qw(input_tokens cache_read_input_tokens cache_creation_input_tokens output_tokens)) { $u{$k} = $l =~ /"usage":\{[^}]*?"$k":(\d+)/ || $l =~ /"$k":(\d+)/ ? $1 : 0 }
          my $sent = $u{input_tokens} + $u{cache_read_input_tokens} + $u{cache_creation_input_tokens};
          push @{ $steps{$f} }, [$sent, $u{output_tokens}] if $sent;
        }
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
  my $less = fresh(values %steps);
  push @do, sprintf 'Start over sooner: at about 150k tokens, type `/yare-saver:fresh` and then `/clear`. Claude carries on from a short note. The same work would have cost about %.0f%% less in %s.', $less, $span if $less;
  push @do, sprintf 'Start a new topic with /clear. A request sends %s tokens on average, and what the last topic left behind goes along every time.', $k->($avg) if $avg > 80_000;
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

# ---- a note instead of a long conversation ----

sub keep { # /yare-saver:fresh: Claude writes the note, this saves it for the next conversation in the same folder
  my ($where, $dir, $id) = @_;
  $data = $where if defined $where && $where =~ m{[/\\]};
  binmode STDIN; binmode STDOUT;
  my $text = do { local $/; <STDIN> } // '';
  $text =~ s/\r\n/\n/g;
  $text =~ s/^\s+|\s+$//g;
  if (length $text < 200)    { print "Not saved: this note is empty or too short to carry on from. Write it again.\n"; return }
  if (length $text > 9000)   { printf "Not saved: %s characters is too long. Bring it under 8,000 and save it again. Keep the rules, names and numbers; shorten the rest.\n", commas(length $text); return }
  my ($log, $all) = (undef, ($ENV{CLAUDE_CONFIG_DIR} || "$home/.claude") . '/projects');
  if (($id // '') =~ /^[\w-]+$/ && opendir my $h, $all) { ($log) = grep { -f } map { "$all/$_/$id.jsonl" } grep { !/^\./ } readdir $h }
  $text .= "\n\nThe whole earlier conversation is in $log (one JSON object a line). If something you need is not in this note, search that file with grep instead of guessing." if $log;
  folder("$data/notes");
  save("$data/notes/" . key($dir // ''), $text) or do { print "Not saved: the plugin's folder cannot be written.\n"; return };
  printf "Saved (about %s tokens). Tell the user: Type /clear and carry on. The new conversation starts from this note.\n", commas(length($text) / 4);
  return;
}
sub carry { # the next conversation: once, and only soon after, so that it never turns up out of nowhere
  my ($raw) = @_;
  my ($why) = $raw =~ /"source"\s*:\s*"(clear|startup)"/ or return;
  require JSON::PP;
  my $in = JSON::PP->new->utf8->decode($raw);
  for my $dir (grep { defined && length } $ENV{CLAUDE_PROJECT_DIR}, $in->{cwd}) {
    my $f = "$data/notes/" . key($dir);
    my $age = -e $f ? time - (stat _)[9] : next;
    next if $age > ($why eq 'clear' ? 86400 : 1800);
    my $text = load($f) // next;
    unlink $f;
    utf8::decode($text);
    print JSON::PP->new->ascii->canonical->encode({
      hookSpecificOutput => { hookEventName => 'SessionStart', additionalContext => "This continues an earlier conversation with the same user, who asked for this note and then started over to save tokens. What it says about the user's wishes still holds. Files may have changed since.\n\n$text" },
      systemMessage => 'yare-saver: Claude has the note from your last conversation. Just carry on.' });
    return 1;
  }
  return;
}

if ($mode eq 'start') {
  # resuming a long conversation after a break: tell the person (not Claude) what the next message costs
  my $raw = -t STDIN ? '' : do { local $/; <STDIN> } // '';
  exit 0 if $raw && eval { carry($raw) };
  if (on('resume_hint')) {
    my ($n) = $raw =~ /"context_tokens"\s*:\s*(\d+)/;
    if ($n && $n >= 100_000 && $raw =~ /"source"\s*:\s*"(?:resume|fork)"/ && $raw =~ /"prompt_cache_likely_expired"\s*:\s*true/) {
      my ($usd) = $raw =~ /"estimated_cache_write_usd"\s*:\s*([\d.]+)/;
      $hint = sprintf 'yare-saver: this conversation is %dk tokens and no longer cached, so your next message sends all of it at full price%s. New topic? /clear first. Staying on it? /yare-saver:fresh, then /clear: Claude carries on from a short note.', $n / 1000, $usd && $usd >= 0.01 ? sprintf(' (about $%.2f)', $usd) : '';
    }
  }
  print '{"systemMessage":"' . $hint . '"}' if $hint;
  exit 0;
}
if ($mode eq 'compact') { # Claude Code adds this to what it asks for when it sums up the conversation
  print <<'END' if on('compact_notes');
Keep word for word: every rule, limit, name, number and ID the user gave that can still matter, and every decision with its reason.
Keep: which files were changed and why, how to run the tests and their last result, what was tried and did not work, and what is still open.
Leave out the text of files and logs. Name the file instead: it can be read again.
END
  exit 0;
}
if ($mode eq 'keep') { keep(@ARGV); exit 0 }
if ($mode eq 'report') { report(@ARGV); exit 0 }
if ($mode eq 'usage') { usage(@ARGV); exit 0 }
eval {
  binmode STDIN;
  my $raw = do { local $/; <STDIN> } // '';
  # most calls are of no interest: leave before loading the JSON reader
  exit 0 if $raw =~ /"tool_name"\s*:\s*"Read"/ && $raw !~ /lock|\.sum|\.map|\.min\.|shrinkwrap|Package\.resolved|\.(?:log|csv|tsv|jsonl|ndjson|sql|svg|snap|har)"|yare-saver/i;
  exit 0 if $mode eq 'before' && $raw =~ /"command"\s*:\s*"(?:ls|rg|grep|pwd|git (?:status|diff|log|show)|sed -n|head|tail|wc)\b[^|;&>`\$\\]*"/ && $raw !~ /yare-saver/;
  require JSON::PP;
  my $in = JSON::PP->new->utf8->decode($raw);
  $mode eq 'before' ? before($in) : $mode eq 'after' ? after($in) : $mode eq 'failed' ? failed($in) : $mode eq 'prompt' ? prompt($in) : ();
  1;
};
exit 0;

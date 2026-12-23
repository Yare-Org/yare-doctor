# Drives the yare-saver hook the way Claude Code does: JSON on stdin, JSON (or nothing) on stdout.
# Usage: python3 tests/saver_test.py
import json, os, pathlib, random, re, subprocess, sys, tempfile, threading, time
sys.stdout.reconfigure(errors="replace")

ROOT = pathlib.Path(__file__).resolve().parents[1]
SAVER = ROOT / 'plugins/yare-saver/scripts/saver.pl'
tmp = pathlib.Path(tempfile.mkdtemp())
data, repo = tmp / 'yare-saver', tmp / 'my repo'
(repo / 'app').mkdir(parents=True)
fails = count = 0


def check(name, ok, got=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL  {name}  {got}')


def git(*a):
    subprocess.run(['git', '-C', repo, '-c', 'user.name=t', '-c', 'user.email=t@example.com', '-c', 'commit.gpgsign=false', *a], check=True, capture_output=True)


def raw(mode, text, **env):
    r = subprocess.run(['perl', SAVER, mode], input=text, capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(data), 'YARE_SAVER_IDLE': '1', 'YARE_SAVER_PS': '', **env})
    check('never fails and never prints an error', r.returncode == 0 and r.stderr == '', r.stderr[:300])
    return json.loads(r.stdout)['hookSpecificOutput'] if r.stdout else None


n = 0


def before(command, session='a', tool='Bash', extra=None, **env):
    global n
    n += 1
    inp = {'command': command} if tool == 'Bash' else {'file_path': command}
    return raw('before', json.dumps({'session_id': session, 'cwd': str(repo), 'tool_name': tool, 'tool_use_id': f't{n}', 'tool_input': {**inp, **(extra or {})}}), **env)


def after(command, stdout='', stderr='', session='a', extra=None, **env):
    body = {'stdout': stdout, 'stderr': stderr, 'interrupted': False, 'isImage': False, 'noOutputExpected': False, **(extra or {})}
    return raw('after', json.dumps({'session_id': session, 'cwd': str(repo), 'tool_name': 'Bash', 'tool_use_id': f't{n}', 'duration_ms': 90000, 'tool_input': {'command': command}, 'tool_response': body}), **env)


def run(command, stdout='ok\n', **kw):
    """One whole call: True when it was allowed to run."""
    b = before(command, **kw)
    if b:
        return False
    after(command, stdout, **kw)
    return True


git('init', '-q')
(repo / 'a.txt').write_text('1')
(repo / '.gitignore').write_text('.env\nbuilt\n')
git('add', '.')
git('commit', '-qm', 'a')
long = ''.join(f'   Compiling module-number-{i} v1.0.{i}\n' for i in range(400)) + 'warning: unused variable `x`\n' + 'more\n' * 30 + '\x1b[32mTests: 412 passed\x1b[0m\n'

# shorten
a = after('npm run build 2>&1', long)
s = a['updatedToolOutput']
check('a long passing build is shortened', a['hookEventName'] == 'PostToolUse' and len(s['stdout']) < 1500, len(s['stdout']))
check('it keeps the warning, the ending and no colour codes', 'warning: unused' in s['stdout'] and 'Tests: 412 passed' in s['stdout'] and '\x1b' not in s['stdout'])
check('it keeps the other fields Claude Code sent', s['noOutputExpected'] is False and s['stderr'] == '')
log = s['stdout'].split('All of it: ')[1].rstrip(']')
check('the full log is on disk, unchanged, and only for the user', open(log, encoding='utf-8').read() == long and (os.name == 'nt' or os.stat(log).st_mode & 0o77 == 0))
check('output on stderr is shortened too', 'updatedToolOutput' in (after('cargo build --release', '', long) or {}))
uni = after('npm ci', 'über ✓ 日本\n' * 3 + '  ✓ prüft 日本\n' * 900 + 'done ✓\n')['updatedToolOutput']['stdout']
check('other alphabets survive', uni.count('über ✓ 日本') == 3 and 'prüft' not in uni and 'done ✓' in uni)
check('a progress bar counts as its last state', 'done' in after('npm install', ''.join(f'\rstep {i}' for i in range(900)) + '\rdone\n' + 'x\n' * 15 + 'y' * 200)['updatedToolOutput']['stdout'])
warns = [f'warning: thing{i} is old' for i in range(300)]
w = after('npm run build', '\n'.join(warns) + '\n' + long)['updatedToolOutput']['stdout'].split('\n')
check('every warning stays, however many', all(x in w for x in warns))
unknown = ''.join(f'step {i} of a tool nobody knows\n' for i in range(400))
check('output it does not recognise stays whole', after('npm run build', unknown) is None)
for c in ['npm test | grep Compiling', 'npm test | tail -f', 'npm test | tee x', 'pytest -s',  'npm run dev', 'yarn deploy', 'make deploy', 'make help', 'next dev', 'vite', 'turbo dev', 'cat build.log', 'git log', 'npm run build -- --verbose', 'pytest -v',
          'cargo test --list', 'npm test > out.txt', 'npm run build &', 'echo $(npm test)', 'cat <<X\nnpm test\nX', 'npm run tests-and-deploy', 'terraform apply', 'psql -c "select 1 from test"']:
    check(f'left alone: {c!r}', after(c, long) is None)
for c in ['npm test | tail -300', 'npm run build 2>&1 | head -500', 'npm test; echo "exit: $?"', 'cargo test 2>&1 | tail -400; echo $?']:
    check(f'shortened: {c!r}', after(c, long) is not None)
check('short output is left alone', after('npm run build', 'ok\n' * 20) is None)
check('an interrupted run is left alone', after('npm run build', long, extra={'interrupted': True}) is None)
check('a background run is left alone', after('npm run build', long, extra={'backgroundTaskId': 'b1'}) is None)
check('shortening can be turned off', after('npm run build', long, CLAUDE_PLUGIN_OPTION_SHORTEN='false') is None)

# very long output: Claude Code sends the beginning and the name of a file
full = ''.join(f'ok {i} - a test with a rather long name number {i}\n' for i in range(1500)) + 'Tests: 1500 passed ✓\n'
(tmp / 'full.txt').write_text(full, encoding='utf-8', newline='')
cut = {'persistedOutputPath': str(tmp / 'full.txt'), 'persistedOutputSize': len(full)}
u = after('npm run build', full[:30000], extra=cut)['updatedToolOutput']
check('the ending comes from the saved file, not from the cut copy', 'Tests: 1500 passed ✓' in u['stdout'] and 'persistedOutputPath' not in u and len(u['stdout']) < 2500, u)
check('without that file it stays out of the way', after('npm run build', full[:30000], extra={'persistedOutputPath': str(tmp / 'gone.txt')}) is None)

# skip repeats
T = 'cd app && CI=1 npm test 2>&1'
check('the first run goes through', run(T, 'x\n412 passed\n'))
b = before(T)
check('the same tests on the same code are not run again', b and b['permissionDecision'] == 'deny' and '412 passed' in b['permissionDecisionReason'] and 'you ran' in b['permissionDecisionReason'], b)
check('asking twice runs them', run(T))
check('a small difference in writing is the same command', run('npm run test 2>&1') and before('npm test') is not None)
b = before(T, session='b')
check('another session gets the result too', b and 'another Claude session ran' in b['permissionDecisionReason'], b)
(repo / 'a.txt').write_text('2')
check('a changed file means a new run', run(T))
check('... and after that run it is known again', before(T) is not None)
(repo / 'new.txt').write_text('n')
check('a new file means a new run', run(T))
(repo / '.env').write_text('A=1')
check('a changed .env means a new run, although git ignores it', run(T))
(repo / 'app/.env').write_text('A=1')
check('so does one in the folder the command goes to', run(T))
run(T)
git('add', '.')
git('commit', '-qm', 'b')
check('a new commit means a new run', run(T))
before('pytest -q', session='c')
(repo / 'a.txt').write_text('3')
after('pytest -q', 'ok', session='c')
check('a file that changed during the run: the pass does not count', run('pytest -q', session='c'))
before('cargo test', session='c')
check('a failed run is never remembered (no "after" call comes)', before('cargo test', session='c') is None)
for c in ['npm test -- --watch', 'jest -u', 'npm run lint -- --fix', 'npm run test:e2e', 'npm run build', 'npm install', 'prettier --write .', 'npm test && npm run deploy', 'npm test | tee x', 'pytest ../other', 'pytest /tmp/x', 'jest --config=/etc/x', 'pytest --cov', 'npm run test:integration', 'ls', 'make install']:
    check(f'always runs: {c!r}', run(c) and run(c))
for c in ['npm test', 'bun run typecheck', 'npx tsc -p . --noEmit', 'python3 -m pytest tests -q', 'go vet ./... && go test ./...', 'swift test --filter A', 'make check', 'ruff check .', 'bundle exec rspec', './gradlew test', 'npm test 2>&1 | tail -20', 'npm test | grep -E "fail|pass" | head -5', 'pytest -q; echo "exit $?"']:
    check(f'can be skipped: {c!r}', run(c, session='d') and not run(c, session='d'))
for f in data.glob('passed/*'):
    p = f.read_text().split('\n')
    p[1] = str(int(p[1]) - 1900)
    f.write_text('\n'.join(p))
check('an old pass does not count', run('npm test', session='e'))
check('skipping can be turned off', before('npm test', session='f', CLAUDE_PLUGIN_OPTION_SKIP_REPEATS='false') is None)
nogit = json.dumps({'session_id': 'a', 'cwd': str(tmp), 'tool_name': 'Bash', 'tool_use_id': 'z', 'tool_input': {'command': 'npm test'}})
check('outside git nothing is skipped', raw('before', nogit) is None and raw('before', nogit) is None)

# guard
lock = repo / 'package-lock.json'
lock.write_text('x' * 90000)
check('reading a whole lockfile is stopped once', (before(str(lock), tool='Read') or {}).get('permissionDecision') == 'deny')
check('... and goes through the second time', before(str(lock), tool='Read') is None)
check('a part of it is fine', before(str(lock), tool='Read', session='g', extra={'limit': 50}) is None)
(repo / 'small.min.js').write_text('x')
(repo / 'big.js').write_text('x' * 90000)
check('small or ordinary files are fine', before(str(repo / 'small.min.js'), tool='Read') is None and before(str(repo / 'big.js'), tool='Read') is None)
check('the guard can be turned off', before(str(lock), tool='Read', session='h', CLAUDE_PLUGIN_OPTION_GUARD='false') is None)

check('it adds nothing to a session', raw('start', '{}') is None)

# a test that passed can have any name
names = ''.join(f'  \u2714 should handle error number {i}\n' for i in range(300)) + '  errors when closing\n(node:1) Warning: Closing a file descriptor\n  \u2714 warns about old options\n' + 'x\n' * 25 + '300 passing\n'
before('npm test')
b = after('npm test', names)
t_ = b and b['updatedToolOutput']['stdout']
check('names of passing tests are not mistaken for errors', t_ and 'should handle' not in t_ and '  errors when closing\n' in t_ and 'Warning: Closing' in t_ and 'warns about' not in t_ and '300 passing' in t_, t_)

# failed runs: not repeated on the same code either
def fail(command, error='Exit code 1\n2 tests failed: cart total', session='a', extra=None, **env):
    return raw('failed', json.dumps({'session_id': session, 'cwd': str(repo), 'tool_name': 'Bash', 'tool_use_id': f't{n}', 'duration_ms': 5000, 'tool_input': {'command': command}, 'error': error, **(extra or {})}), **env)


check('a first run goes through', before('npm run lint') is None)
check('a failure says nothing itself', fail('npm run lint') is None)
b = before('npm run lint')
check('the same failure is not run again', b and 'Exit code 1' in b['permissionDecisionReason'] and 'cart total' in b['permissionDecisionReason'], b)
check('asking twice runs it', before('npm run lint') is None)
fail('npm run lint')
(repo / 'a.txt').write_text('fixed')
check('a change runs it again', before('npm run lint') is None)
after('npm run lint', 'ok\n')
b = before('npm run lint')
check('a pass replaces the failure', b and 'Exit code 0' in b['permissionDecisionReason'], b)
for bad in ('Command timed out after 2m', 'Exit code 127\nnot found', 'Exit code 137\nKilled', 'Exit code 1\nconnect ECONNREFUSED 127.0.0.1:5432', 'Exit code 1\nTest timed out in 5000ms'):
    c = f'npm run test:u{len(bad)}'
    before(c); fail(c, bad)
    check(f'not remembered: {bad[:30]!r}', before(c) is None)
before('npm run test:stop'); fail('npm run test:stop', extra={'is_interrupt': True})
check('an interrupted run is not remembered', before('npm run test:stop') is None)
before('npm run test:off'); fail('npm run test:off')
check('it can be turned off', before('npm run test:off', CLAUDE_PLUGIN_OPTION_SKIP_REPEATS='false') is None)

# one run for two sessions
def later(what, *a, **k):
    th = threading.Timer(1.0, what, a, k); th.start(); return th


def in_flight(command, finish):
    """Session a starts the command; b asks while it runs. Returns what b hears, and how long it waited."""
    before(command, session='a'); mine = f't{n}'
    done = lambda: raw(finish, json.dumps({'session_id': 'a', 'cwd': str(repo), 'tool_name': 'Bash', 'tool_use_id': mine, 'duration_ms': 1000, 'tool_input': {'command': command},
                                          **({'error': 'Exit code 1\nboom'} if finish == 'failed' else {'tool_response': {'stdout': 'all good', 'stderr': '', 'interrupted': False, 'isImage': False}})}))
    th = later(done); t0 = time.time(); got = before(command, session='b'); took = time.time() - t0; th.join()
    return got, took


got, took = in_flight('npm run test:both', 'after')
check('a second session gets the result of the first', got and 'another Claude session ran' in got['permissionDecisionReason'] and 'all good' in got['permissionDecisionReason'], got)
check('it waits only as long as needed', .7 < took < 4, took)
got, took = in_flight('npm run test:bad', 'failed')
check('also when it fails', got and 'Exit code 1' in got['permissionDecisionReason'], got)
before('npm run test:gone', session='a')
t0 = time.time()
check('a run that never ends does not hold anyone', before('npm run test:gone', session='b', YARE_SAVER_WAIT='1') is None and time.time() - t0 < 5)
before('npm run test:own', session='a')
t0 = time.time()
check('a session does not wait for itself', before('npm run test:own', session='a') is None and time.time() - t0 < 1.5)

# ---- taking turns: a full machine is YARE_SAVER_IDLE=0, one with room is 1 ----
FULL = {'YARE_SAVER_IDLE': '0'}


def bash(mode, command, session, tid, extra=None, **env):
    more = {'tool_response': {'stdout': '', 'stderr': '', 'interrupted': False, 'isImage': False}} if mode == 'after' else {'error': 'Exit code 1'} if mode == 'failed' else {}
    return raw(mode, json.dumps({'session_id': session, 'cwd': str(repo), 'tool_name': 'Bash', 'tool_use_id': tid, 'tool_input': {'command': command, **(extra or {})}, **more}), **env)


def timed(*a, **k):
    t = time.time(); got = bash('before', *a, **k)
    return time.time() - t if got is None else -1


def clear():
    for f in (data / 'turns').glob('*'): f.unlink()


clear()
took = timed('cargo build', 'T1', 'x1', **FULL)
check('nobody else is building: no wait, even on a full machine', took < 1, took)
th = later(bash, 'after', 'cargo build', 'T1', 'x1')
took = timed('go build ./...', 'T2', 'x2', **FULL); th.join()
check('on a full machine the second build waits for the first', .8 < took < 3, took)
bash('failed', 'go build ./...', 'T2', 'x2')
check('a failed build gives up its turn too', not list((data / 'turns').glob('*')), list((data / 'turns').glob('*')))
bash('before', 'cargo build', 'T1', 'x3')
took = timed('go build ./...', 'T2', 'x4')
check('with room to spare it starts beside the other one', 0 <= took < 4, took)
clear(); bash('before', 'cargo build', 'T1', 'x5')
took = timed('go build ./...', 'T2', 'x6', YARE_SAVER_TURN='1', **FULL)
check('it never waits longer than the limit', .9 < took < 3, took)
clear(); bash('before', 'cargo build', 'T1', 'x7')
check('a session does not wait for its own build', timed('go test ./...', 'T1', 'x8', **FULL) < 1)
for c, more in (('ls -la && echo cargo build', {}), ('npm install', {}), ('npm run dev', {}), ('git commit -m "npm test"', {}), ('jest --watch', {}), ('cargo build --help', {}), ('cargo build', {'run_in_background': True})):
    check(f'does not wait: {c}', timed(c, 'T3', 'x9', more, **FULL) < 1)
check('it can be turned off', timed('cargo build', 'T3', 'x10', CLAUDE_PLUGIN_OPTION_TAKE_TURNS='false', **FULL) < 1)
raw('prompt', json.dumps({'session_id': 'T1', 'prompt': 'stop, do something else'}))
check('a build you stopped with Esc holds nobody once you write again', timed('cargo build', 'T3', 'x11', **FULL) < 1)
clear(); (data / 'turns/run-old').write_text(f'T9/\n{time.time() - 1000}')
check('a build that was lost track of holds nobody', timed('cargo build', 'T3', 'x12', **FULL) < 1)
clear(); (data / 'turns/wait-0000000001.000-1').write_text(''); os.utime(data / 'turns/wait-0000000001.000-1', (1, 1))
check('nor does somebody who waited and is gone', timed('cargo build', 'T3', 'x13', **FULL) < 1)
# three in a row: one at a time, in the order they came
clear(); bash('before', 'cargo build', 'T1', 'y0'); order, going, most = [], 0, 0


def queue(i):
    global going, most
    time.sleep(i * .5); bash('before', 'cargo build', f'Q{i}', f'y{i}', **FULL); going += 1; most = max(most, going)
    order.append(i); time.sleep(.7); going -= 1; bash('after', 'cargo build', f'Q{i}', f'y{i}')


lines = [threading.Thread(target=queue, args=(i,)) for i in (1, 2, 3)]
for th in lines: th.start()
time.sleep(2.5); bash('after', 'cargo build', 'T1', 'y0')
for th in lines: th.join()
check('first come, first served, one at a time', order == [1, 2, 3] and most == 1, (order, most))
# your own build, seen in the list of programs
MAC = '  1  0 10-01:02:03 /sbin/launchd\n 50 1 01:00:00 -zsh\n'
mine = {'YARE_SAVER_PS': MAC + ' 60 50 00:12 /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -scheme App build\n'}
clear(); took = timed('cargo test', 'T1', 'z1', YARE_SAVER_TURN='1', **mine, **FULL)
check('your own build in a terminal goes first', took > .9, took)
clear(); took = timed('cargo test', 'T1', 'z0', YARE_SAVER_TURN='1', YARE_SAVER_PS=MAC + ' 61 1 01:30 /Applications/Xcode.app/Contents/SharedFrameworks/SwiftBuild.framework/XCBBuildService\n 62 61 00:03 /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend -frontend -c a.swift\n', **FULL)
check('... also when it runs in Xcode', took > .9, took)
clear(); bash('before', 'cargo build', 'T3', 'z6'); bash('after', 'cargo build', 'T3', 'z6'); bash('before', 'cargo build', 'T3', 'z7')
th = later(bash, 'after', 'cargo build', 'T3', 'z7'); took = timed('cargo test', 'T1', 'z8', YARE_SAVER_TURN='3', **mine, **FULL); th.join()
check('... also when another agent finishes while yours still runs', took > 2.8, took)
clear(); bash('before', 'cargo build', 'T1', 'z9')
check('... unless there is room for both', 0 <= timed('go build ./...', 'T2', 'z2', **{**mine, 'YARE_SAVER_IDLE': '1'}) < 4)
for what, line in (("another Claude session's", ' 70 50 00:30 claude\n 71 70 00:02 /bin/zsh -c cargo test\n 72 71 00:02 cargo test\n'), ("a session's in the desktop app", ' 70 1 00:30 /Users/x/Library/Application Support/Claude/claude-code/2/claude.app/Contents/MacOS/claude --verbose\n 72 70 00:02 cargo test\n'), ('one that runs for hours', ' 60 50 02:00:12 cargo test\n'), ('a watcher', ' 60 50 00:12 node /x/node_modules/.bin/tsc --watch\n'), ('an editor', ' 60 50 00:12 vim cargo build.md\n')):
    clear(); check(f'not taken for your build: {what}', timed('go build ./...', 'T1', 'z3', YARE_SAVER_PS=MAC + line, **FULL) < 1)
real = subprocess.run(['perl', '-e', 'my $f = shift; local @ARGV; open my $h, "<", $f; local $/; my $c = <$h>; my ($s) = $c =~ /(sub load \\{.*?\\n)/; my ($i) = $c =~ /(sub idle \\{.*?\\n\\}\\n)/s; delete $ENV{YARE_SAVER_IDLE}; eval "$s $i 1" or die $@; my $v = idle(); print defined $v ? $v : "unknown"', str(SAVER)], capture_output=True, encoding='utf-8')
check('it can tell how busy this machine is', re.fullmatch(r'[01](\.\d+)?', real.stdout or '') is not None, real.stdout + real.stderr)
clear(); (data / 'trust').mkdir(exist_ok=True)

# tidy
def tidied(command, out, **env):
    before(command)
    r = after(command, out, **env)
    return r and r['updatedToolOutput']['stdout']


rows = json.dumps([{'id': i, 'name': f'a "quoted"  name\\n {i}', 'big': 12345678901234567890} for i in range(200)], indent=2)
short = tidied('gh api repos/x/y', rows)
check('JSON loses its indentation and nothing else', short and json.loads(short) == json.loads(rows) and len(short) < .8 * len(rows))
check('a file is shown to the letter', tidied('cat notes.txt', 'same line\n' * 900) is None and tidied('git diff', 'x' * 9000) is None and tidied('sed -n 1,900p a', 'same line\n' * 900) is None)
check('JSON of a file keeps its shape', tidied('cat data.json', rows) is None)
check('so does JSON at the end of a chain', tidied('cd app && cat data.json', rows) is None)
rep = 'start\n' + 'waiting for the server\n' * 300 + 'end\n'
short = tidied('./poll.sh', rep)
check('repeated lines fold', short == 'start\nwaiting for the server\n[the line above, 299 more times]\nend\n', short)
check('two equal lines stay', 'x\nx\n' in (tidied('./poll.sh', 'x\nx\n' + rep) or ''))
check('blank lines stay', '\n\n\n' in (tidied('./poll.sh', 'a\n\n\n\nb\n' + rep) or ''))
line = 'head ' + 'z' * 9000 + ' tail\nnext\n'
short = tidied('curl -s https://example.com', line)
cutlog = short and short.split('All of it: ')[1].rstrip(']')
check('long lines are cut, and kept on disk', short and len(short) < 1600 and 'next' in short and pathlib.Path(cutlog).read_text() == line, short)
short = tidied('grep -n "needle" dist/app.js', '1:' + 'z' * 9000 + 'needle' + 'y' * 9000 + '\n')
check('a search shows the part of a long line that it hit', short and 'zneedley' in short and len(short) < 1700, short)
check('progress bars and colours go', tidied('./get.sh', ''.join(f'\r{i}%' for i in range(2000)) + '\rdone\n\x1b[32mok\x1b[0m\n') == '\rdone\nok\n'.replace('\r', ''))
check('ordinary output is left alone', tidied('git log', ''.join(f'commit {i} did something\n' for i in range(400))) is None)
check('short output is left alone', tidied('./poll.sh', 'x\n' * 100) is None)
check('tidy can be turned off', tidied('./poll.sh', rep, CLAUDE_PLUGIN_OPTION_TIDY='false') is None)
check('text outside English survives', 'naïve 日本 ✓' in (tidied('./poll.sh', 'naïve 日本 ✓\n' + rep) or ''))

# guard: data files, and cat
(repo / 'events.csv').write_text('a,b\n' * 40000)
(repo / 'small.csv').write_text('a,b\n' * 400)
b = before(str(repo / 'events.csv'), tool='Read')
check('a big data file is searched, not read', b and 'data file' in b['permissionDecisionReason'], b)
check('a second try reads it', before(str(repo / 'events.csv'), tool='Read') is None)
check('a small one is just read', before(str(repo / 'small.csv'), tool='Read') is None)
b = before('cat events.csv')
check('cat counts as reading', b and 'data file' in b['permissionDecisionReason'], b)
check('cat into something else is fine', before('cat events.csv | wc -l') is None)

# start: the warning before a big resume is for the person
def start(**f):
    r = subprocess.run(['perl', SAVER, 'start'], input=json.dumps({'hook_event_name': 'SessionStart', **f}), capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(data)})
    return json.loads(r.stdout or '{}')


old = {'source': 'resume', 'context_tokens': 182000, 'prompt_cache_likely_expired': True, 'estimated_cache_write_usd': 1.137}
s = start(**old)
check('a big cold resume is announced with its price', '182k tokens' in s.get('systemMessage', '') and '$1.14' in s['systemMessage'], s)
check('Claude is told nothing', 'hookSpecificOutput' not in s)
for k, v in (('source', 'startup'), ('context_tokens', 20000), ('prompt_cache_likely_expired', False)):
    check(f'no warning with {k}={v}', 'systemMessage' not in start(**{**old, k: v}))

# a long conversation: once at each step, and only for the person
def says(tokens, session='long', **env):
    f = tmp / 'talk.jsonl'
    u = lambda k: json.dumps({'type': 'assistant', 'message': {'usage': {'input_tokens': 3, 'cache_creation_input_tokens': 1000, 'cache_read_input_tokens': k - 1003, 'output_tokens': 9, 'iterations': [{'input_tokens': 1}]}}}, separators=(',', ':'))
    f.write_text(u(5000) + '\n' + '{"type":"user","text":"' + 'x' * 300000 + '"}\n' + u(tokens) + '\n{"type":"user"}\n')
    r = subprocess.run(['perl', SAVER, 'prompt'], input=json.dumps({'session_id': session, 'prompt': 'go on', 'transcript_path': str(f)}), capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(data), **env})
    return json.loads(r.stdout or '{}')


check('a short conversation: nothing', says(90000) == {})
s = says(160000)
check('a long one: said once, to you only', '160k tokens' in s.get('systemMessage', '') and list(s) == ['systemMessage'] and says(170000) == {}, s)
check('... again at the next step', '310k' in says(310000).get('systemMessage', '') and says(320000) == {})
check('... and after /compact it starts over', says(40000) == {} and '155k' in says(155000).get('systemMessage', ''))
check('it can be turned off', says(700000, session='off', CLAUDE_PLUGIN_OPTION_RESUME_HINT='false') == {})

# ---- /yare-saver:fresh: a note for the next conversation ----
fresh_home = tmp / 'fresh'; (fresh_home / 'projects' / 'p').mkdir(parents=True)
(fresh_home / 'projects' / 'p' / 'abc-1.jsonl').write_text('{}\n')
fdata = tmp / 'fresh data'
def keep(text, folder='/work/a', sid='abc-1'):
    return subprocess.run(['perl', SAVER, 'keep', str(fdata), folder, sid], input=text, capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_CONFIG_DIR': str(fresh_home)}).stdout
def begin(source='clear', folder='/work/a', **more):
    env = {k: v for k, v in os.environ.items() if k != 'CLAUDE_PROJECT_DIR'}
    r = subprocess.run(['perl', SAVER, 'start'], input=json.dumps({'source': source, 'cwd': folder, 'session_id': 'new', **more}), capture_output=True, encoding='utf-8', env={**env, 'CLAUDE_PLUGIN_DATA': str(fdata)})
    return json.loads(r.stdout) if r.stdout else {}
NOTE = '**What the user wants:** never commit. The ticket is KR-1 for Zo\u00eb \u2713.\n' + 'It also has "quotes", $dollars, `ticks` and \\ backslashes.\n' * 5
said = keep(NOTE)
check('fresh: the note is saved and says what to do next', 'Saved' in said and '/clear' in said, said)
check('fresh: a note for another folder is not used', begin(folder='/work/b') == {})
check('fresh: resuming or compacting does not take it', begin('resume') == {} and begin('compact') == {})
got = begin(); text = got.get('hookSpecificOutput', {}).get('additionalContext', '')
check('fresh: the next conversation gets every character of it', NOTE.strip() in text, got)
check('fresh: it says where the whole conversation is', 'abc-1.jsonl' in text, text)
check('fresh: the user is told', 'note' in got.get('systemMessage', ''), got)
check('fresh: only once', begin() == {})
check('fresh: a note that is too short or too long is refused', 'Not saved' in keep('ok') and 'Not saved' in keep('x' * 9001) and begin() == {})
keep(NOTE); [os.utime(f, (time.time() - 3600,) * 2) for f in (fdata / 'notes').iterdir()]
check('fresh: a new terminal takes it only within half an hour', begin('startup') == {})
check('fresh: /clear takes it for a day', begin() != {})
keep(NOTE); check('fresh: a new terminal right after takes it', begin('startup') != {})
keep(NOTE, sid='../../etc/x'); check('fresh: an odd session id is ignored', 'jsonl' not in begin()['hookSpecificOutput']['additionalContext'])
check('fresh: no files left behind', list((fdata / 'notes').iterdir()) == [])
c = subprocess.run(['perl', SAVER, 'compact'], capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(fdata)}).stdout
check('compact: says what to keep', 'word for word' in c and len(c) < 1000, c)
c = subprocess.run(['perl', SAVER, 'compact'], capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_OPTION_COMPACT_NOTES': 'false'}).stdout
check('compact: can be turned off', c == '', c)

# usage: from Claude Code's own logs
logs = tmp / 'config/projects/p'
logs.mkdir(parents=True)
stamp = time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime())
def msg(i, tool, inp): return {'type': 'assistant', 'message': {'id': f'msg_{i}', 'content': [{'type': 'tool_use', 'id': f'toolu_{i}', 'name': tool, 'input': inp}], 'usage': {'input_tokens': 0, 'cache_creation_input_tokens': 1000, 'cache_read_input_tokens': 99000, 'output_tokens': 10}}, 'timestamp': stamp}
def res(i, content, when=stamp): return {'type': 'user', 'message': {'role': 'user', 'content': [{'tool_use_id': f'toolu_{i}', 'type': 'tool_result', 'content': content}]}, 'timestamp': when, 'toolUseResult': {'stdout': content}}
rowsl = [msg(1, 'Bash', {'command': 'npm  test "a b"'}), msg(1, 'Bash', {'command': 'npm test'}), res(1, 'x' * 40000), msg(2, 'mcp__linear__list', {'q': 1}), res(2, [{'type': 'text', 'text': 'y' * 12000}]), msg(3, 'Read', {'file_path': '/a'}), res(3, 'z' * 400)]
(logs / 's.jsonl').write_text('\n'.join(json.dumps(r, separators=(',', ':')) for r in rowsl) + '\n{broken\n')
def usage(*a, d='config'): return subprocess.run(['perl', SAVER, 'usage', *a], capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_CONFIG_DIR': str(tmp / d), 'CLAUDE_PLUGIN_DATA': str(data)}, cwd=repo)
u = usage()
check('usage counts sessions and requests once', '1 session and 3 requests' in u.stdout and '100k tokens on average' in u.stdout and u.stderr == '', u.stdout + u.stderr)
check('usage adds up what each tool returned, once', '| Bash | 10k | 76% | 1 |' in u.stdout and '| linear (MCP) | 3k | 23% | 1 |' in u.stdout, u.stdout)
check('usage names the biggest result', '10k tokens: Bash' in u.stdout and '/clear' in u.stdout, u.stdout)
def long_log(name, sizes):
    d = tmp / name / 'projects' / 'p'; d.mkdir(parents=True)
    (d / 's.jsonl').write_text(''.join(json.dumps({'type': 'assistant', 'message': {'id': f'msg_{name}{i}', 'content': [], 'usage': {'input_tokens': 0, 'cache_creation_input_tokens': 1000, 'cache_read_input_tokens': n - 1000, 'output_tokens': 500}}, 'timestamp': stamp}, separators=(',', ':')) + '\n' for i, n in enumerate(sizes)))
    return usage(d=name).stdout
u = long_log('long', [21000 + 2500 * i for i in range(130)])
check('usage: a long conversation gets the advice and a number', '/yare-saver:fresh' in u and 10 < int((re.search(r'about (\d+)% less', u) or [0, 0])[1]) < 60, u)
check('usage: a short one does not', '/yare-saver:fresh' not in long_log('short', [21000 + 2500 * i for i in range(40)]))
check('usage: nor one that starts out big', '/yare-saver:fresh' not in long_log('heavy', [120000 + 2500 * i for i in range(130)]))
check('usage with no logs', 'No Claude Code sessions' in usage(d='nothing').stdout)

# quality: nothing it leaves out is anything but noise
r = random.Random(7)
base = [f'    ✓ handles case {i} (3ms)' for i in range(60)] + ['PASS src/cart.test.js', 'ok  \tpkg/a\t0.31s', 'test a::b ... ok', 'tests/a.py .....  [ 40%]', '=== RUN   TestA', '--- PASS: TestA (0.00s)', '[INFO] Downloading from central: x', '> Task :compileJava UP-TO-DATE', '#7 CACHED', '[ 12%] Building CXX object a.o']
says = ['total = 41.7', '{ id: 3 }', 'undefined', 'x', 'null', 'OK', 'done', 'Error: bad state', '✕ adds two numbers', '× adds', 'not ok 3 - adds', '1 failing', 'test a::b ... FAILED', '--- FAIL: TestX (0.0s)', 'FAIL src/a.test.js', 'tests/a.py ..F. [ 10%]', '✓ adds (4200ms)', 'ok 4 - later # SKIP', '✓ src/a.test.ts (5 tests | 1 skipped)',
        '[ERROR] cannot find symbol', '[INFO] Tests run: 4, Failures: 1, Errors: 0, Skipped: 0, Time elapsed: 1 s', '#9 0.41 hello from RUN', 'ok but odd', '> Task :test FAILED', '(node:1) Warning: old']
lost = []
for _ in range(60):
    lines, put = [r.choice(base) for _ in range(150)], []
    for _i in range(10):
        put.append(' ' * r.choice([0, 0, 2, 4, 6]) + r.choice(says))
        lines.insert(r.randrange(len(lines)), put[-1])
    # the names of groups are listed on one line, so look for the words
    got = after('npm test', '\n'.join(lines))['updatedToolOutput']['stdout']
    lost += [p for p in put if p.strip() not in got]
check('a print, a failure or an unknown line always survives', not lost, lost[:5])
two = after('npm test', '\n'.join(['  cart'] + ['    ✓ adds'] * 200 + ['  user', '    ✕ logs in'] + ['    ✓ logs out'] * 200))['updatedToolOutput']['stdout']
check('a group with a failure keeps its name above it', '  user\n    ✕ logs in' in two and 'All passed in: cart' in two, two)

# several things in one command, the way Claude often does it
shown = '# Notes\n\n  ✓ keep this\n  ✓ and this\n  ---\n...\n    x: 1\n\n'
for c in ['cat NOTES.md && npm test 2>&1', 'git status --short; ls; npm test', 'sed -i s/a/b/ x.js && npm test 2>&1 | tail -300', 'cat NOTES.md\nCI=1 npm run build', 'npm test || true']:
    got = after(c, shown + long + 'after\n')
    got = got and got['updatedToolOutput']['stdout']
    check(f'the test part is shortened: {c!r}', got and got.startswith(shown.rstrip('\n')) and 'after' in got and 'warning: unused' in got and len(got) < 2000, got and got[:300])
for c in ['cat NOTES.md && npm test | grep -v x', 'out=$(npm test 2>&1); echo "$out"', 'npm test > log.txt; cat log.txt', 'echo "npm test"; cat NOTES.md', 'cat NOTES.md && pytest -v', 'ls && npm test | wc -l', 'git commit -m "x; npm test"; cat NOTES.md']:
    check(f'left alone: {c!r}', after(c, shown + long) is None)

# quality: a result counts only while nothing could have changed it
def used(command='npm run test:q', session='q'):
    """Is the known result used? Leaves everything as it was."""
    b = before(command, session=session)
    if b:
        before(command, session=session)      # the second try, so the next question starts fresh
    return b is not None


def prompt(text, session='q'):
    return raw('prompt', json.dumps({'session_id': session, 'prompt': text}))


def ran(session='q', ok=True):
    (repo / 'a.txt').write_text(f'{n}')          # a new state of the code, so this really runs
    before('npm run test:q', session=session)
    after('npm run test:q', 'fine\n', session=session) if ok else fail('npm run test:q', session=session)


fresh = lambda: [f.unlink() for f in data.glob('trust/*')]
for what in ['npm run build', 'docker compose up -d', 'node seed.js', 'rm -rf dist', 'psql -c "delete from x"', 'echo 1 > built/x', 'ls && ./gen.sh', 'find . -name x -delete', "sed -i '' s/a/b/ built/x", 'python3 -c "open(1)"']:
    fresh(); ran(); before(what, session='z')
    check(f'after this the tests run again: {what!r}', not used())
for what in ['ls -la', 'git status && git diff | head -50', 'cat a.txt 2>/dev/null', 'rg "a > b" src | wc -l', 'npm run lint', 'sed -n 1,20p a.txt', 'cd app && grep -rn x .']:
    fresh(); ran(); before(what, session='z')
    check(f'this changes nothing: {what!r}', used())
for tool in ['Edit', 'Write', 'mcp__db__migrate', 'NotebookEdit']:
    fresh(); ran()
    raw('before', json.dumps({'session_id': 'q', 'cwd': str(repo), 'tool_name': tool, 'tool_use_id': 'e', 'tool_input': {}}))
    check(f'after {tool} the tests run again', not used())
fresh(); ran(); time.sleep(1.1); prompt('ok, now run the tests again please')
check('when you ask for the tests, they run', not used())
fresh(); ran(); time.sleep(1.1); prompt('looks good, now write the readme')
check('when you talk about something else, a pass still counts', used())
fresh(); time.sleep(1.1); ran(ok=False)
check('a failure counts within the same turn', used())
ran(ok=False); time.sleep(1.1); prompt('I started the database')
check('... but not after you wrote something', not used())
check('nothing you write is kept', 'database' not in ''.join(f.read_text(errors='replace') for f in data.rglob('*') if f.is_file() and 'logs' not in f.parts))
other = tmp / 'OTHER~1'; other.mkdir(); subprocess.run(['git', 'init', '-q', other], check=True); (other / 'b.txt').write_text('1')
subprocess.run(['git', '-C', other, '-c', 'user.name=t', '-c', 'user.email=t@example.com', '-c', 'commit.gpgsign=false', 'commit', '-qm', 'x', '--allow-empty'], check=True)
there = f'cd {other.as_posix()} && npm run test:q'
before(there, session='q'); after(there, 'fine\n', session='q')
check('tests in another repository are known too', used(there))
(other / 'b.txt').write_text('22')
check('... and a change there counts', not used(there))
fresh()
for _ in range(3):
    ran(); before('npm run test:q', session='q'); before('npm run test:q', session='q')
ran()
check('it stops skipping where Claude keeps running them anyway', not used())
fresh()

# report, and rubbish
before('npm run test:z'); after('npm run test:z', 'fine'); before('npm run test:z'); before('npm run test:z')
before(log, tool='Read')
rep = subprocess.run(['perl', SAVER, 'report'], capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(data)}).stdout
rows = [r.split('\t') for r in (data / 'saved.tsv').read_text().splitlines()]
want = sum(int(r[2]) for r in rows if r[1] in ('short', 'skip', 'again', 'tidy')) - sum(int(r[2]) for r in rows if r[1] in ('undo', 'reread'))
check('the report adds up', f'about {want // 4:,} tokens' in rep and '1 full log was read after all' in rep and 'run anyway (taken off the total)' in rep and 'an extra step each time' in rep and 'waited for a turn' in rep, rep)
check('an empty report says so', 'nothing saved yet' in subprocess.run(['perl', SAVER, 'report', '30'], capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(tmp / 'none')}).stdout)
for junk in ['', '{', '[]', 'null', '"test"', '{"tool_name":"Bash","tool_input":"npm test"}', '{"tool_name":"Bash","tool_input":{"command":["npm test"]},"tool_response":[]}', '{"tool_name":"Read","tool_input":{"file_path":"/no/yarn.lock"}}']:
    check(f'rubbish is ignored: {junk!r}', raw('before', junk) is None and raw('after', junk) is None)
(tmp / 'file').write_text('')
check('a data folder it cannot write to is harmless', after('npm run build', long, CLAUDE_PLUGIN_DATA=str(tmp / 'file' / 'x')) is None)
t0 = time.time()
for _ in range(20):
    before('ls -la')
ms = (time.time() - t0) * 50
check('an ordinary command costs little time', ms < 60, f'{ms:.0f} ms')
t0 = time.time()
for _ in range(20):
    before('node x.js')
ms2 = (time.time() - t0) * 50
check('... and so does one that can change things', ms2 < 120, f'{ms2:.0f} ms')
print(f'{count - fails} of {count} checks passed; an ordinary command costs {ms:.0f} ms, one that can change things {ms2:.0f} ms' + (f'; {fails} FAILED' if fails else ''))
sys.exit(1 if fails else 0)

# Drives the yare-saver hook the way Claude Code does: JSON on stdin, JSON (or nothing) on stdout.
# Usage: python3 tests/saver_test.py
import json, os, pathlib, subprocess, sys, tempfile, time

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
    r = subprocess.run(['perl', SAVER, mode], input=text, capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(data), **env})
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
long = ''.join(f'  compiling module number {i} of the project\n' for i in range(400)) + 'warning: unused variable `x`\n' + 'more\n' * 30 + '\x1b[32mTests: 412 passed\x1b[0m\n'

# shorten
a = after('npm run build 2>&1', long)
s = a['updatedToolOutput']
check('a long passing build is shortened', a['hookEventName'] == 'PostToolUse' and len(s['stdout']) < 1500, len(s['stdout']))
check('it keeps the warning, the ending and no colour codes', 'warning: unused' in s['stdout'] and 'Tests: 412 passed' in s['stdout'] and '\x1b' not in s['stdout'])
check('it keeps the other fields Claude Code sent', s['noOutputExpected'] is False and s['stderr'] == '')
log = s['stdout'].split('All of it: ')[1].rstrip(']')
check('the full log is on disk, unchanged, and only for the user', open(log, encoding='utf-8').read() == long and (os.name == 'nt' or os.stat(log).st_mode & 0o77 == 0))
check('output on stderr is shortened too', 'updatedToolOutput' in (after('cargo build --release', '', long) or {}))
uni = after('npm ci', 'über ✓ 日本\n' * 900 + 'done ✓\n')['updatedToolOutput']['stdout']
check('other alphabets survive', uni.count('✓') > 5 and 'done ✓' in uni)
check('a progress bar counts as its last state', 'done' in after('npm install', ''.join(f'\rstep {i}' for i in range(900)) + '\rdone\n' + 'x\n' * 15 + 'y' * 200)['updatedToolOutput']['stdout'])
w = after('npm run build', ''.join(f'warning: thing{chr(97 + i % 26)}{chr(97 + i // 26)} is old\n' for i in range(300)) + 'end\n' * 25)['updatedToolOutput']['stdout']
check('many warnings are counted, not listed', 'and 275 more lines like these' in w, w[-300:])
for c in ['npm test | tail -5', 'npm run build; echo hi', 'npm run build || true', 'npm run dev', 'yarn deploy', 'make deploy', 'make help', 'next dev', 'vite', 'turbo dev', 'cat build.log', 'git log', 'npm run build -- --verbose', 'pytest -v',
          'cargo test --list', 'npm test > out.txt', 'npm run build && cat out.txt', 'npm run build &', 'echo $(npm test)', 'cat <<X\nnpm test\nX', 'npm run tests-and-deploy', 'terraform apply', 'psql -c "select 1 from test"']:
    check(f'left alone: {c!r}', after(c, long) is None)
check('short output is left alone', after('npm run build', 'ok\n' * 20) is None)
check('an interrupted run is left alone', after('npm run build', long, extra={'interrupted': True}) is None)
check('a background run is left alone', after('npm run build', long, extra={'backgroundTaskId': 'b1'}) is None)
check('shortening can be turned off', after('npm run build', long, CLAUDE_PLUGIN_OPTION_SHORTEN='false') is None)

# very long output: Claude Code sends the beginning and the name of a file
full = ''.join(f'  ok {i} a test with a rather long name number {i}\n' for i in range(1500)) + 'Tests: 1500 passed ✓\n'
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
git('add', '.')
git('commit', '-qm', 'b')
check('a new commit means a new run', run(T))
before('pytest -q', session='c')
(repo / 'a.txt').write_text('3')
after('pytest -q', 'ok', session='c')
check('a file that changed during the run: the pass does not count', run('pytest -q', session='c'))
before('cargo test', session='c')
check('a failed run is never remembered (no "after" call comes)', before('cargo test', session='c') is None)
for c in ['npm test -- --watch', 'jest -u', 'npm run lint -- --fix', 'npm run test:e2e', 'npm run build', 'npm install', 'prettier --write .', 'npm test && npm run deploy', 'npm test | tee x', 'pytest --cov', 'npm run test:integration', 'ls', 'make install']:
    check(f'always runs: {c!r}', run(c) and run(c))
for c in ['npm test', 'bun run typecheck', 'npx tsc -p . --noEmit', 'python3 -m pytest tests -q', 'go vet ./... && go test ./...', 'swift test --filter A', 'make check', 'ruff check .', 'bundle exec rspec', './gradlew test']:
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

s = raw('start', '{}')
check('the session starts with one short line', s['hookEventName'] == 'SessionStart' and '"| tail"' in s['additionalContext'] and len(s['additionalContext']) < 300, s)
check('... or none when everything is off', raw('start', '{}', CLAUDE_PLUGIN_OPTION_SHORTEN='false', CLAUDE_PLUGIN_OPTION_SKIP_REPEATS='false') is None)

# report, and rubbish
before(log, tool='Read')
rep = subprocess.run(['perl', SAVER, 'report'], capture_output=True, encoding='utf-8', env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(data)}).stdout
rows = [r.split('\t') for r in (data / 'saved.tsv').read_text().splitlines()]
want = sum(int(r[2]) for r in rows if r[1] in ('short', 'skip')) - len(long)
check('the report adds up', f'about {want // 4:,} tokens' in rep and '1 log was read in full' in rep, rep)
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
print(f'{count - fails} of {count} checks passed; an ordinary command costs {ms:.0f} ms' + (f'; {fails} FAILED' if fails else ''))
sys.exit(1 if fails else 0)

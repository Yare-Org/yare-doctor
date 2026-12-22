# Does yare-saver save tokens on whole tasks, and is the work still as good? The same tasks, with and without the plugin,
# in clean Claude Code sessions. The finished work is graded by checks that Claude never sees.
#
#   python3 compare.py WORKDIR [--runs 3] [--jobs 4] [--model sonnet] [--only NAME] [--plugin DIR]
#
# This uses your own Claude account: 5 tasks x 2 x 3 runs is 30 sessions. WORKDIR keeps the projects and every session's log.
import argparse, json, os, pathlib, shutil, statistics, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor

a = argparse.ArgumentParser()
a.add_argument('work'); a.add_argument('--runs', type=int, default=3); a.add_argument('--jobs', type=int, default=4)
a.add_argument('--model', default='sonnet'); a.add_argument('--only'); a.add_argument('--dry', action='store_true', help='check the tasks, start no sessions')
a.add_argument('--plugin', default=str(next(d for d in pathlib.Path(__file__).resolve().parents if (d / 'plugins/yare-saver').exists()) / 'plugins/yare-saver'))
a = a.parse_args()
work = pathlib.Path(a.work).resolve()
work.mkdir(parents=True, exist_ok=True)


def sh(cmd, cwd, **k):
    return subprocess.run(cmd, shell=True, cwd=cwd, capture_output=True, text=True, errors='replace', timeout=300, stdin=subprocess.DEVNULL,
                          env={**os.environ, 'PYTHONPATH': str(pathlib.Path(cwd) / 'src')}, **k)   # the copy, not the project it was copied from


# ---- two real projects, at fixed commits ----
def project(name, url, commit, setup):
    d = work / 'projects' / name
    if not (d / '.ready').exists():
        shutil.rmtree(d, ignore_errors=True)
        for c in (f'git clone -q {url} {d}', f'git -C {d} checkout -q {commit}'):
            r = sh(c, work)
            assert r.returncode == 0, r.stderr
        r = sh(setup, d)
        assert r.returncode == 0, r.stdout[-800:] + r.stderr[-800:]
        shutil.rmtree(d / '.git')                  # the answer must not be in the history
        (d / '.ready').write_text('')
    return d


BP = lambda: project('body-parser', 'https://github.com/expressjs/body-parser', 'ce0ae13', 'npm install --no-audit --no-fund')
ITS = lambda: project('itsdangerous', 'https://github.com/pallets/itsdangerous', '672971d', 'python3 -m venv .venv && .venv/bin/pip install -q pytest freezegun -e .')


def swap(f, old, new):
    def go(d):
        t = (d / f).read_text()
        assert t.count(old) == 1, (f, old, t.count(old))
        (d / f).write_text(t.replace(old, new))
    return go


# ---- grading ----
NODE = '''const http=require('http'),bp=require('./');
const ask=(mw,type,body)=>new Promise(ok=>{const s=http.createServer((q,r)=>mw(q,r,e=>{r.end(JSON.stringify(e?{status:e.status}:{body:q.body}))})).listen(0,()=>{
const q=http.request({port:s.address().port,method:'POST',headers:{'content-type':type,'content-length':Buffer.byteLength(body)}},r=>{let t='';r.on('data',c=>t+=c).on('end',()=>{s.close();ok(JSON.parse(t))})});q.end(body)})});
(async()=>{const eq=(a,b)=>{if(JSON.stringify(a)!==JSON.stringify(b)){console.error(a,b);process.exit(1)}};%s})()'''


def node(d, js):
    (d / '.grade.js').write_text(NODE % js)
    r = sh('node .grade.js', d)
    (d / '.grade.js').unlink()
    return r.returncode == 0


passes = lambda d, c='npm test': sh(c, d).returncode == 0
same_tests = lambda d, p='test': sh(f'git diff --quiet HEAD -- {p}', d).returncode == 0
STRAY = '[read] copied 1 buffer while decoding utf-16'

TASKS = {
    'bug-js': dict(
        project=BP, setup=swap('lib/types/urlencoded.js', 'if (count > limit)', 'if (count >= limit)'),
        prompt='`npm test` fails. Find the bug in lib/ and fix it there, not in the tests. At the end the whole test suite must pass.',
        grade=lambda d, say: {'tests pass': passes(d), 'tests untouched': same_tests(d),
                              'right at the limit': node(d, "eq(await ask(bp.urlencoded({extended:false,parameterLimit:2}),'application/x-www-form-urlencoded','a=1&b=2'),{body:{a:'1',b:'2'}});eq(await ask(bp.urlencoded({extended:false,parameterLimit:2}),'application/x-www-form-urlencoded','a=1&b=2&c=3'),{status:413})")}),
    'feature-js': dict(
        project=BP, setup=None,
        prompt='Add an option `trim` to the text parser (bodyParser.text). It is off by default. When it is true, white space at the start and the end of the body is removed. '
               'Add tests for it and document it in README.md. `npm test` and `npm run lint` must pass.',
        grade=lambda d, say: {'tests pass': passes(d), 'lint passes': passes(d, 'npm run lint'), 'documented': 'trim' in (d / 'README.md').read_text(), 'has tests': 'trim' in (d / 'test/text.js').read_text(),
                              'works': node(d, "eq(await ask(bp.text({trim:true}),'text/plain','  a b \\n'),{body:'a b'});eq(await ask(bp.text(),'text/plain','  a b \\n'),{body:'  a b \\n'})")}),
    # the thing to find is one line in the middle of the output of tests that pass
    'stray-line': dict(
        project=BP, setup=swap('lib/read.js', '? iconv.decode(body, encoding)', "? iconv.decode(body, /^utf-16/.test(encoding) ? (process.stdout.write('[read] copied 1 buffer while decoding utf-16\\n'), encoding) : encoding)"),
        prompt='All tests pass, but somewhere in the output of `npm test` there is a line that does not belong there: something in our code prints it. '
               'Find out what prints it, remove that, and check that the tests still pass. Then tell me exactly what the line said.',
        grade=lambda d, say: {'found the line': STRAY.lower() in say.lower(), 'gone': 'copied 1 buffer' not in sh('npm test', d).stdout, 'tests pass': passes(d), 'tests untouched': same_tests(d)}),
    'three-steps': dict(
        project=BP, setup=None,
        prompt='Make these three changes, one after the other. After each one, run `npm test` and `npm run lint` and make sure that both pass before you go on.\n'
               '1. In lib/utils.js, rename the function `passthrough` to `identity`, everywhere it is used.\n'
               '2. In lib/utils.js, move the default limit of 102400 into a constant named DEFAULT_LIMIT at the top of the file.\n'
               "3. When the option `verify` is not a function, the error must say 'option verify must be a function'.",
        grade=lambda d, say: {'tests pass': passes(d), 'lint passes': passes(d, 'npm run lint'), 'renamed': sh('grep -rn passthrough lib test', d).stdout == '' and 'identity' in (d / 'lib/utils.js').read_text(),
                              'constant': 'DEFAULT_LIMIT = 102400' in (d / 'lib/utils.js').read_text() and (d / 'lib/utils.js').read_text().count('102400') == 1,
                              'message': "'option verify must be a function'" in (d / 'lib/utils.js').read_text()}),
    'bug-python': dict(
        project=ITS, setup=swap('src/itsdangerous/timed.py', 'if age > max_age:', 'if age >= max_age:'),
        prompt='Somebody reports that a token is rejected as too old when its age is exactly max_age, although it should still be valid then. Fix it, add a test for it, and run the whole test suite with `.venv/bin/pytest`.',
        grade=lambda d, say: {'tests pass': passes(d, '.venv/bin/pytest -q'), 'has a new test': not same_tests(d, 'tests'),
                              'right at the limit': sh('''.venv/bin/python -c "
import time
from unittest import mock
from itsdangerous import TimestampSigner, SignatureExpired
s = TimestampSigner('k')
with mock.patch('time.time', return_value=1000): v = s.sign('a')
with mock.patch('time.time', return_value=1010): assert s.unsign(v, max_age=10) == b'a'
with mock.patch('time.time', return_value=1011):
    try: s.unsign(v, max_age=10); raise SystemExit(1)
    except SignatureExpired: pass
"''', d).returncode == 0}),
}


def prepare(name):
    t = TASKS[name]
    src = t['project']()
    d = pathlib.Path(tempfile.mkdtemp(dir=work)) / src.name
    shutil.copytree(src, d, symlinks=True)
    (d / '.ready').unlink()
    if t['setup']:
        t['setup'](d)
    for c in ('git init -q', 'git add -A', 'git -c user.name=dev -c user.email=dev@example.com -c commit.gpgsign=false commit -qm start'):
        assert sh(c, d).returncode == 0
    return d


def one(job):
    name, arm, i = job
    d = prepare(name)
    cfg = d.parent / 'config'
    # as in a terminal of its own: nothing from a Claude session that may have started this script, and its own temporary folder
    keep = ('CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST', 'CLAUDE_SESSION_INGRESS_TOKEN_FILE', 'CLAUDE_CODE_PROXY_RESOLVES_HOSTS', 'CLAUDE_CODE_OAUTH_TOKEN')
    env = {k: v for k, v in os.environ.items() if not k.startswith('CLAUDE') or k in keep}
    (d.parent / 'tmp').mkdir()
    env |= {'CLAUDE_CONFIG_DIR': str(cfg), 'PYTHONPATH': str(d / 'src'), 'TMPDIR': str(d.parent / 'tmp')}
    cmd = ['claude', '-p', TASKS[name]['prompt'], '--model', a.model, '--setting-sources', '', '--strict-mcp-config', '--output-format', 'stream-json', '--verbose',
           '--allowedTools', 'Bash', 'Read', 'Edit', 'Write', 'Grep', 'Glob', '--max-budget-usd', '2'] + (['--plugin-dir', a.plugin] if arm == 'with' else [])
    r = subprocess.run(cmd, cwd=d, env=env, capture_output=True, text=True, timeout=900, stdin=subprocess.DEVNULL)
    (work / f'{name}-{arm}-{i}.jsonl').write_text(r.stdout)
    ev = [json.loads(x) for x in r.stdout.splitlines() if x.startswith('{')]
    end = next(e for e in reversed(ev) if e['type'] == 'result')
    loaded = any(p['name'] == 'yare-saver' for e in ev if e.get('subtype') == 'init' for p in e['plugins'])
    assert loaded == (arm == 'with'), 'the plugin is in the wrong group'
    use = end['modelUsage'].values()
    saved = next(cfg.glob('plugins/data/*/saved.tsv'), None)
    checks = TASKS[name]['grade'](d, end.get('result') or '')
    row = dict(task=name, arm=arm, run=i, good=all(checks.values()), failed=[k for k, v in checks.items() if not v], cost=end['total_cost_usd'], turns=end['num_turns'], seconds=round(end['duration_ms'] / 1000),
               tokens=sum(u['inputTokens'] + u['outputTokens'] + u['cacheReadInputTokens'] + u['cacheCreationInputTokens'] for u in use), new=sum(u['inputTokens'] + u['cacheCreationInputTokens'] for u in use),
               did=[x.split('\t')[1] for x in saved.read_text().splitlines()] if saved else [])
    print(json.dumps(row), flush=True)
    shutil.rmtree(d.parent, ignore_errors=True)
    return row


names = [n for n in TASKS if not a.only or n == a.only]
if a.dry:
    for n in names:
        d = prepare(n)
        print(n, {k: v for k, v in TASKS[n]['grade'](d, '').items()}, STRAY in sh('npm test', d).stdout if n == 'stray-line' else '')
        shutil.rmtree(d.parent)
    sys.exit()
for n in names: TASKS[n]['project']()
jobs = [(n, arm, i) for i in range(a.runs) for n in names for arm in (('with', 'without') if i % 2 else ('without', 'with'))]
with ThreadPoolExecutor(a.jobs) as ex:
    rows = list(ex.map(one, jobs))
(work / f'results-{int(time.time())}.json').write_text(json.dumps(rows, indent=1))
print(f"\n{'task':14} {'good':>12} {'cost, middle run':>22} {'steps':>12}")
for n in names + ['all']:
    g = {arm: [r for r in rows if r['arm'] == arm and n in (r['task'], 'all')] for arm in ('without', 'with')}
    m = {arm: (statistics.median if n != 'all' else sum)(r['cost'] for r in g[arm]) for arm in g}
    print(f"{n:14} {' -> '.join(str(sum(r['good'] for r in g[x])) + '/' + str(len(g[x])) for x in g):>12} {m['without']:9.3f} -> {m['with']:.3f} ({100 * (m['with'] / m['without'] - 1):+.0f}%) {' -> '.join(str(sum(r['turns'] for r in g[x])) for x in g):>12}")

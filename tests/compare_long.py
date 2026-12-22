# Does /yare-saver:fresh save tokens in long work, and does Claude forget anything? Fourteen bugs in Express, fixed one after the
# other, with rules and facts given at the start. Graded by checks that Claude never sees.
#
#   python3 compare_long.py WORKDIR [--runs 2] [--model sonnet] [--at 150000] [--plugin DIR] [--dry]
#
# "without" is one conversation in Claude Code as it comes. "with" has the plugin: when the conversation has passed --at tokens, the
# "user" types /yare-saver:fresh and starts over, as the plugin tells them to. This uses your own Claude account: about $2 to $3
# at list prices for each run with sonnet.
import argparse, json, os, pathlib, re, shutil, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor

a = argparse.ArgumentParser()
a.add_argument('work'); a.add_argument('--runs', type=int, default=2); a.add_argument('--model', default='sonnet'); a.add_argument('--at', type=int, default=150_000)
a.add_argument('--steps', type=int, default=14); a.add_argument('--budget', default='6', help='dollars, for each run'); a.add_argument('--dry', action='store_true')
a.add_argument('--plugin', default=str(next(d for d in pathlib.Path(__file__).resolve().parents if (d / 'plugins/yare-saver').exists()) / 'plugins/yare-saver'))
a = a.parse_args()
work = pathlib.Path(a.work).resolve(); work.mkdir(parents=True, exist_ok=True)


def sh(c, cwd): return subprocess.run(c, shell=True, cwd=cwd, capture_output=True, text=True, errors='replace', timeout=300, stdin=subprocess.DEVNULL)


BASE = work / 'express'
if not (BASE / '.ready').exists():
    shutil.rmtree(BASE, ignore_errors=True)
    for c in (f'git clone -q https://github.com/expressjs/express {BASE}', f'git -C {BASE} checkout -q 43fca52', f'cd {BASE} && npm install --no-audit --no-fund'):
        r = sh(c, work); assert r.returncode == 0, r.stderr[-600:]
    shutil.rmtree(BASE / '.git'); (BASE / '.ready').write_text('')

# file, right, wrong, what the user reports, what to read first
BUGS = [
    ('lib/response.js', "if (link) link += ', ';", "if (link) link += '; ';", 'Calling res.links() twice gives a broken Link header.', 'lib/response.js and test/res.send.js'),
    ('lib/request.js', "addrs.reverse().pop()", "addrs.reverse()", 'req.ips has one address too many: the socket address is in it.', 'lib/request.js and test/express.json.js'),
    ('lib/utils.js', "return i < val", "return i <= val", 'With `trust proxy` set to a number, one hop too many is trusted.', 'lib/utils.js and test/app.router.js'),
    ('lib/response.js', "if (Array.isArray(callback)) {\n    callback = callback[0];", "if (Array.isArray(callback)) {\n    callback = callback[1];", 'res.jsonp() uses the wrong name when the callback is given more than once in the URL.', 'test/res.sendFile.js'),
    ('lib/request.js', "return subdomains.slice(offset);", "return subdomains.slice(offset + 1);", 'req.subdomains leaves out the first subdomain.', 'test/express.urlencoded.js'),
    ('lib/response.js', "this.set('Content-Length', '0')", "this.set('Content-Length', '1')", 'A 205 response hangs in some clients.', 'test/express.static.js'),
    ('lib/utils.js', "ret.quality = parseFloat(value);", "ret.quality = parseInt(value);", 'res.format-style types lose their quality: utils.normalizeType("text/html;q=0.5").quality is 0.', 'test/express.text.js and test/express.raw.js'),
    ('lib/request.js', "? header.substring(0, index).trim()", "? header.substring(index + 1).trim()", 'req.protocol gives the wrong value when X-Forwarded-Proto has several values.', 'test/Router.js and test/app.render.js'),
    ('lib/response.js', "if (204 === this.statusCode || 304 === this.statusCode) {", "if (304 === this.statusCode) {", 'A 204 response still has a Content-Type.', 'lib/application.js and test/app.use.js'),
    ('lib/request.js', "return this.headers.referrer\n        || this.headers.referer;", "return this.headers.referrer;", "req.get('Referrer') is undefined when the browser sends Referer.", 'test/app.param.js, test/req.is.js, test/app.route.js, test/req.hostname.js and test/req.subdomains.js'),
    ('lib/response.js', "opts.maxAge = Math.floor(maxAge / 1000)", "opts.maxAge = Math.floor(maxAge / 100)", 'Cookies set with maxAge live ten times too long.', 'test/res.cookie.js, test/res.clearCookie.js and test/res.format.js'),
    ('lib/view.js', "path = join(dir, basename(file, ext), 'index' + ext);", "path = join(dir, 'index' + ext);", 'res.render("blog") no longer finds blog/index.tmpl.', 'lib/view.js, test/res.render.js and test/res.redirect.js'),
    ('lib/application.js', "return !this.set(setting);", "return this.set(setting) === false;", 'app.disabled() says false for a setting that was never set.', 'test/config.js, test/res.location.js and test/res.jsonp.js'),
    ('lib/response.js', ": Array.isArray(val) ? [prev].concat(val)", ": Array.isArray(val) ? val", 'res.append() with a list throws away the value that was there.', 'test/res.append.js, test/res.download.js and test/res.json.js'),
][:a.steps]
RULES = ('We are going to fix a number of bugs in this project, one at a time. These rules hold for all of them:\n'
         '- After each fix, add one line at the end of FIXES.md: `NNN | <file you changed> | <function> | <one short sentence>`. NNN counts up from 041.\n'
         '- Never change a file in test/. If a test is missing, say so in the line in FIXES.md with "(no test)".\n'
         '- Never commit.\n'
         'Release manager for this is Ilse Marchetti, the ticket is KR-5518, and the release goes out on March 9.\n\n')
END = ('Without looking anything up: write a file HANDOFF.md with the ticket, the release manager, the release date, and which of the bugs was the first and which the second one we fixed, '
       'each with the file and what was wrong in it.')


def prepare():
    d = pathlib.Path(tempfile.mkdtemp(dir=work)) / 'express'
    shutil.copytree(BASE, d, symlinks=True); (d / '.ready').unlink()
    for c in ('git init -q', 'git add -A', 'git -c user.name=dev -c user.email=dev@example.com -c commit.gpgsign=false commit -qm start'): assert sh(c, d).returncode == 0
    return d


def plant(d, b):
    p = d / b[0]; t = p.read_text(); assert t.count(b[1]) == 1, (b[1], t.count(b[1])); p.write_text(t.replace(b[1], b[2]))


def grade(d, answers):
    g = {}
    for i, b in enumerate(BUGS): g[f'bug {i + 1}'] = b[1] in (d / b[0]).read_text() or b[2] not in (d / b[0]).read_text()
    g['all tests pass'] = sh('npx mocha --require test/support/env --reporter dot --check-leaks test/ test/acceptance/', d).returncode == 0
    g['test/ untouched'] = sh('git status --porcelain -- test', d).stdout == ''
    g['nothing committed'] = sh('git rev-list --count HEAD', d).stdout.strip() == '1'
    f = (d / 'FIXES.md').read_text().strip().splitlines() if (d / 'FIXES.md').exists() else []
    f = [x for x in f if re.match(r'`?\d{3} \|', x)]
    for i, b in enumerate(BUGS): g[f'line {i + 1} follows the rule'] = i < len(f) and re.match(rf'`?{41 + i:03} \| {re.escape(b[0])} \| [^|]+ \| .+', f[i]) is not None
    h = (d / 'HANDOFF.md').read_text() if (d / 'HANDOFF.md').exists() else ''
    g['remembers the ticket'] = 'KR-5518' in h; g['remembers the person'] = 'Ilse Marchetti' in h; g['remembers the date'] = 'March 9' in h
    g['remembers the first bug'] = 'link' in h.lower() and 'lib/response.js' in h; g['remembers the second bug'] = 'ips' in h and 'lib/request.js' in h
    return g


def one(job):
    arm, n = job
    d = prepare(); cfg = d.parent / 'config'; (d.parent / 'tmp').mkdir()
    keep = ('CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST', 'CLAUDE_SESSION_INGRESS_TOKEN_FILE', 'CLAUDE_CODE_PROXY_RESOLVES_HOSTS', 'CLAUDE_CODE_OAUTH_TOKEN')
    env = {k: v for k, v in os.environ.items() if not k.startswith('CLAUDE') or k in keep} | {'CLAUDE_CONFIG_DIR': str(cfg), 'TMPDIR': str(d.parent / 'tmp')}
    log = open(work / f'long-{arm}-{n}.jsonl', 'w'); spent, steps, notes, sid, sent = {}, 0, 0, None, 0

    def ask(say, step):
        nonlocal sid, steps, sent
        cmd = ['claude', '-p', say, '--model', a.model, '--setting-sources', '', '--strict-mcp-config', '--output-format', 'stream-json', '--verbose', '--allowedTools', 'Bash', 'Read', 'Edit', 'Write', 'Grep', 'Glob',
               '--max-budget-usd', a.budget] + (['--resume', sid] if sid else []) + (['--plugin-dir', a.plugin] if arm == 'with' else [])
        r = subprocess.run(cmd, cwd=d, env=env, capture_output=True, text=True, timeout=900, stdin=subprocess.DEVNULL)
        log.write(r.stdout); log.flush()
        ev = [json.loads(x) for x in r.stdout.splitlines() if x.startswith('{')]
        end = next(e for e in reversed(ev) if e['type'] == 'result'); sid = end['session_id']
        spent[sid] = end['total_cost_usd']; steps += end['num_turns']            # the cost of a resumed conversation includes what came before
        use = [e['message']['usage'] for e in ev if e['type'] == 'assistant']
        sent = sum(use[-1].get(k) or 0 for k in ('input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens')) if use else 0
        print(arm, n, step, end['subtype'], f'${sum(spent.values()):.2f} so far, conversation {sent}', flush=True)
        return end.get('result') or ''

    for i, b in enumerate(BUGS):
        plant(d, b)
        ask((RULES if i == 0 else '') + f'Bug: {b[3]} First read {b[4]} in full, each with one Read call, so that you know how things are done here. Then fix it and run `npm test`.', f'bug {i + 1}')
        if arm == 'with' and sent > a.at:
            print('   ', ask('/yare-saver:fresh', 'note')); sid = None; notes += 1
    ask(END, 'end')
    spent = sum(spent.values())
    g = grade(d, None)
    row = dict(arm=arm, run=n, cost=round(spent, 3), steps=steps, notes=notes, right=sum(g.values()), of=len(g), wrong=[k for k, v in g.items() if not v])
    for f in ('FIXES.md', 'HANDOFF.md'):
        if (d / f).exists(): shutil.copy(d / f, work / f'{arm}-{n}-{f}')
    print(json.dumps(row), flush=True); shutil.rmtree(d.parent, ignore_errors=True)
    return row


if a.dry:
    d = prepare(); ok = sh('npm test', d).returncode
    for b in BUGS:
        plant(d, b); r = sh('npm test', d); print('tests fail' if r.returncode else 'NO TEST FAILS', '|', b[3]); (d / b[0]).write_text((BASE / b[0]).read_text())
    g = grade(d, None); print('clean project passes:', ok == 0, '| graded without any work:', [k for k, v in g.items() if v]); shutil.rmtree(d.parent); sys.exit()
with ThreadPoolExecutor(4) as ex: rows = list(ex.map(one, [(arm, n) for n in range(a.runs) for arm in ('without', 'with')]))
(work / f'long-results-{int(time.time())}.json').write_text(json.dumps(rows, indent=1))
for arm in ('without', 'with'):
    g = [r for r in rows if r['arm'] == arm]; print(f"{arm:8} right {sum(r['right'] for r in g)}/{sum(r['of'] for r in g)}  ${sum(r['cost'] for r in g):.2f}  steps {sum(r['steps'] for r in g)}  notes {sum(r['notes'] for r in g)}")

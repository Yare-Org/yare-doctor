# Generated detection test: every agent x every way of launching it, plus things that merely mention an agent.
# Usage: python3 scripts/doctor-tests/matrix.py scripts/yare-doctor.sh
import subprocess, json, sys, tempfile, os
script = sys.argv[1] if len(sys.argv) > 1 else 'scripts/yare-doctor.sh'
tmp = tempfile.mkdtemp()
# agent -> (binary names, npm/pypi package path fragment used in node_modules or site-packages, extra real shapes)
A = {
 'claude':      ('claude',       '@anthropic-ai/claude-code/cli.js'),
 'codex':       ('codex',        '@openai/codex/bin/codex.js'),
 'gemini':      ('gemini',       '@google/gemini-cli/dist/index.js'),
 'opencode':    ('opencode',     'opencode-ai/bin/opencode'),
 'aider':       ('aider',        None),
 'cursor-agent':('cursor-agent', None),
 'amp':         ('amp',          '@sourcegraph/amp/dist/main.js'),
 'goose':       ('goose',        None),
 'crush':       ('crush',        '@charmland/crush/bin/crush'),
 'droid':       ('droid',        None),
 'qwen':        ('qwen',         '@qwen-code/qwen-code/cli.js'),
 'kiro-cli':    ('kiro-cli',     None),
 'copilot':     ('copilot',      '@github/copilot/index.js'),
 'auggie':      ('auggie',       '@augmentcode/auggie/augment.mjs'),
 'cline':       ('cline',        None),
 'plandex':     ('plandex',      None),
 'openhands':   ('openhands',    None),
 'kimi':        ('kimi',         None),
 'kilo':        ('kilo',         '@kilocode/cli/bin/kilo'),
 'grok':        ('grok',         None),
 'junie':       ('junie',        None),
 'jules':       ('jules',        None),
 'antigravity': ('agy',          None),
 # npm package names and program names below were read from the published packages
 'pi':          ('pi',           '@earendil-works/pi-coding-agent/dist/bundle/cli.js'),
 'oh-my-pi':    ('omp',          '@oh-my-pi/pi-coding-agent/dist/cli.js'),
 'mistral-vibe':('vibe',         None),
 'qoder':       ('qodercli',     '@qoder-ai/qodercli/bundle/qodercli.js'),
 'codebuddy':   ('codebuddy',    '@tencent-ai/codebuddy-code/bin/codebuddy'),
 'iflow':       ('iflow',        '@iflow-ai/iflow-cli/bundle/entry.js'),
 'letta':       ('letta',        '@letta-ai/letta-code/dist/letta.js'),
 'mimo':        ('mimo',         '@mimo-ai/cli/mimo.js'),
 'codewhale':   ('codewhale',    'codewhale/bin/codewhale.js'),
 'reasonix':    ('reasonix',     'reasonix/bin/reasonix.js'),
 'vtcode':      ('vtcode',       'vtcode/bin/vtcode'),
 'freebuff':    ('freebuff',     'freebuff/index.js'),
 'nanocoder':   ('nanocoder',    '@nanocollective/nanocoder/dist/cli.js'),
 'kode':        ('kode',         '@shareai-lab/kode/cli.js'),
 'command-code':('commandcode',  'command-code/dist/index.mjs'),
 'autohand':    ('autohand',     'autohand-cli/dist/index.js'),
 'deepagents':  ('deepagents',   'deepagents-cli/dist/cli.js'),
 'neovate':     ('neovate',      '@neovate/code/dist/cli.mjs'),
 'dirac':       ('dirac',        'dirac-cli/dist/cli.mjs'),
 'tura':        ('tura',         'tura-ai/npm/tura.mjs'),
 'qodo':        ('qodo',         '@qodo/command/bin/qodo.js'),
 'gsd':         ('gsd',          'gsd-pi/dist/loader.js'),
 'octofriend':  ('octofriend',   'octofriend/bin/octo.sh'),
 'gptme':       ('gptme',        None),
 'ra-aid':      ('ra-aid',       None),
 'fast-agent':  ('fast-agent',   None),
 'mini-swe-agent':('mini-swe-agent', None),
 'strix':       ('strix',        None),
 'trae':        ('trae-cli',     None),
}
NPX = {ag: ('/'.join(p.split('/')[:2]) if p.startswith('@') else p.split('/')[0]) for ag, (b, p) in A.items() if p}
cases = []  # (expected, command)
H = '/Users/me'
for ag,(b,pkg) in A.items():
    for form in ['%s', '/opt/homebrew/bin/%s', '/usr/local/bin/%s', H+'/.local/bin/%s', H+'/.npm-global/bin/%s', H+'/.bun/bin/%s', '/opt/homebrew/bin/%s --resume', '%s -p "fix the failing test"', '%s --dangerously-skip-permissions']:
        if ag in ('goose',): form = form.replace('%s','%s session') if '--' not in form else None
        if form is None: continue
        cases.append((ag, form % b))
    for interp in ['node', '/opt/homebrew/bin/node', '/usr/local/bin/node --max-old-space-size=8192', 'bun']:
        if pkg: cases.append((ag, '%s %s/.nvm/versions/node/v22.1.0/lib/node_modules/%s' % (interp, H, pkg)))
        cases.append((ag, '%s /opt/homebrew/bin/%s' % (interp, b) if ag != 'goose' else '%s /opt/homebrew/bin/goose session' % interp))
    for py in ['python3', H+'/venv/bin/python', '/opt/homebrew/bin/python3.12']:
        cases.append((ag, '%s %s/venv/bin/%s' % (py, H, b) if ag != 'goose' else '%s %s/venv/bin/goose session' % (py, H)))
    # runners (npx/bunx/uvx), with the package name as published
    PK={'claude':'@anthropic-ai/claude-code','codex':'@openai/codex','gemini':'@google/gemini-cli','opencode':'opencode-ai','amp':'@sourcegraph/amp','crush':'@charmland/crush','qwen':'@qwen-code/qwen-code','copilot':'@github/copilot','auggie':'@augmentcode/auggie','kilo':'@kilocode/cli'}
    sub = ' session' if ag == 'goose' else ''
    cases.append((ag, 'uvx %s%s' % (b, sub)))
    cases.append((ag, 'npx -y %s%s' % (PK.get(ag, NPX.get(ag, b)), sub)))
    cases.append((ag, 'bunx %s@latest%s' % (PK.get(ag, NPX.get(ag, b)), sub)))
# names that other programs use too: they count only with proof
NM = H + '/.nvm/versions/node/v22.1.0/lib/node_modules/'
for ag, c in [
 ('forge', 'forge'), ('forge', 'forge -p "fix it"'), ('forge', 'node ' + NM + 'forgecode/forge.js'), ('forge', 'npx -y forgecode@latest'),
 ('every-code', 'node ' + NM + '@just-every/code/bin/coder.js'), ('every-code', 'node /opt/homebrew/bin/coder'),
 ('command-code', 'node /opt/homebrew/bin/cmd'), ('snow-ai', 'node /opt/homebrew/bin/snow'), ('gitlab-duo', 'node /opt/homebrew/bin/duo'),
 ('blackbox', 'node ' + NM + '@blackbox_ai/blackbox-cli/dist/index.js'), ('nova', 'node ' + NM + '@compass-ai/nova/scripts/bin-wrapper.mjs'),
 ('qoder', 'node /opt/homebrew/bin/qoder'), ('mini-swe-agent', 'python3 ' + H + '/venv/bin/mini'), ('open-interpreter', H + '/venv/bin/python ' + H + '/venv/bin/interpreter'),
 ('amazon-q', 'q chat'), ('amazon-q', H + '/.local/bin/qchat chat'), ('warp-oz', 'oz agent run --prompt x'), ('rovo-dev', 'acli rovodev run'),
 ('cody', 'cody chat -m hi'), ('amp', 'node ' + NM + '@ampcode/cli/bin/amp.exe'), ('pi', 'pi --mode rpc'), ('pi', 'node ' + NM + 'pi-acp/dist/index.js'),
 ('claude', 'node ' + NM + '@agentclientprotocol/claude-agent-acp/dist/index.js'), ('claude', '/opt/homebrew/bin/claude-agent-acp'), ('codex', 'codex-acp'),
 ('cursor-agent', H + '/.local/bin/agent --use-system-ca ' + H + '/.local/share/cursor-agent/versions/2026.05.20-2b5dd59/index.js'),
 ('openclaw', 'openclaw tui'), ('openclaw', 'node ' + NM + 'openclaw/openclaw.mjs agent --message hi'), ('nanobot', 'python3 ' + H + '/.local/bin/nanobot agent'),
 ('zeroclaw', 'zeroclaw agent'), ('picoclaw', 'picoclaw agent -m hi')]: cases.append((ag, c))
# negatives: things that mention an agent but are not a session
neg = []
for _ag,(b,pkg) in A.items():
    neg += [
     '%s --version' % b, '%s --help' % b, '%s -h' % b, '%s login' % b, '%s logout' % b, '%s update' % b, '%s mcp list' % b,
     'tail -f /var/log/%s.log' % b, 'vim %s.md' % b, 'grep -r %s /Users/me/src' % b, 'cat /Users/me/.%s/config.toml' % b,
     'less /Users/me/notes/%s.txt' % b, 'man %s' % b, 'git clone https://github.com/example/%s.git' % b,
     'brew upgrade %s' % b, 'brew install %s' % b, 'npm install -g %s' % (pkg.split('/bin')[0].split('/cli')[0].split('/dist')[0].split('/index')[0].split('/augment')[0] if pkg else b),
     'pip install %s' % b, 'open -a %s' % b, 'ssh devbox %s' % b, 'which %s' % b, 'cd /Users/me/code/%s && ls' % b,
     'node /Users/me/app/server.js --name %s' % b, 'python3 /Users/me/tools/report.py --agent %s' % b,
     '/bin/zsh -c echo %s' % b, 'rg %s' % b, 'code /Users/me/projects/%s' % b, 'ps aux | grep %s' % b, 'kill $(pgrep %s)' % b,
     'sh -c "%s --version"' % b, 'docker run --rm example/%s' % b,
     '/Users/me/projects/%s/node_modules/.bin/vite' % b, '/Users/me/projects/%s-demo/server' % b, '/Applications/%s.app/Contents/MacOS/%s' % (b.title(), b.title()),
     '/Applications/%s.app/Contents/Frameworks/%s Helper.app/Contents/MacOS/%s Helper --type=renderer' % (b.title(), b.title(), b.title()),
     'tmux new -s %s' % b, 'tmux attach -t %s' % b, 'xcodebuild -scheme %s build' % b,
    ]
neg += ['forge build', 'forge test -vvv', 'forge script x', 'coder ssh dev', 'coder server', 'snow sql -q x', 'python3 /opt/homebrew/bin/snow sql', 'cmd.exe /c dir', 'cmd /c dir',
 'duo', 'nova list', 'python3 /usr/bin/nova list', 'blackbox', 'blackbox_exporter --config.file=x', 'mini', 'interpreter', 'code .', 'agent', 'ssh-agent -l', 'gpg-agent --daemon', 'mc',
 'python3 pi.py', 'python3 ' + H + '/src/vibe.py', 'node ' + H + '/src/strix.js', 'node ' + H + '/projects/pi/server.js', 'node ' + H + '/projects/openclaw/server.js', 'node ' + H + '/code/reasonix/index.js',
 'python3 ' + H + '/interpreter/main.py', 'q', 'q --help', 'q login', 'oz', 'oz whoami', 'acli jira workitem list', 'acli', 'cody auth', 'openclaw', 'openclaw gateway', 'openclaw-gateway', 'openclaw status',
 'nanobot gateway', 'zeroclaw daemon', 'picoclaw gateway', 'letta server', 'node ' + H + '/nanoclaw/dist/index.js']
for c in neg: cases.append(('-', c))
# put each case on its own age so results can be matched back
lines = []
for i,(_exp,c) in enumerate(cases):
    secs = 5000 + i * 7          # distinct, spread so no two get the same age
    et = '%02d:%02d:%02d' % (secs//3600, (secs%3600)//60, secs%60)
    lines.append('%d 1 S 0.0 1000 %s 00:00.10 %s' % (20000+i, et, c))
open(os.path.join(tmp,'procs.txt'),'w').write('\n'.join(lines)+'\n')
out = subprocess.run(['bash', script, '--from', os.path.join(tmp,'procs.txt'), '--json'], capture_output=True, text=True).stdout
d = json.loads(out)
got = {s['age_seconds']: s['label'].split('#')[0] for s in d['sessions']}
bad = 0; tot = 0; fp = fn = wrong = 0
for i,(exp,c) in enumerate(cases):
    secs = 5000 + i * 7
    g = got.get(secs, '-'); tot += 1
    if g != exp:
        bad += 1
        kind = 'FALSE-POSITIVE' if exp == '-' else ('MISSED' if g == '-' else 'WRONG-AGENT')
        if exp == '-': fp += 1
        elif g == '-': fn += 1
        else: wrong += 1
        print('%-15s expected %-12s got %-12s  %s' % (kind, exp, g, c))
print('\n%d cases, %d wrong (%d false positives, %d missed, %d wrong agent)' % (tot, bad, fp, fn, wrong))

sys.exit(1 if bad else 0)

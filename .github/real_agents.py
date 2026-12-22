import os, pty, subprocess, sys, threading, time, json, signal, tempfile, glob
from concurrent.futures import ThreadPoolExecutor
NPM = '''claude|@anthropic-ai/claude-code|claude
codex|@openai/codex|codex
gemini|@google/gemini-cli|gemini
opencode|opencode-ai|opencode
amp|@ampcode/cli|amp
crush|@charmland/crush|crush
qwen|@qwen-code/qwen-code|qwen
copilot|@github/copilot|copilot
auggie|@augmentcode/auggie|auggie
kilo|@kilocode/cli|kilo
continue|@continuedev/cli|cn
cline|cline|cline
droid|droid|droid
grok|@xai-official/grok|grok
junie|@jetbrains/junie|junie
jules|@google/jules|jules
kimi|@moonshot-ai/kimi-code|kimi
pi|@earendil-works/pi-coding-agent|pi
oh-my-pi|@oh-my-pi/pi-coding-agent|omp
qoder|@qoder-ai/qodercli|qodercli
codebuddy|@tencent-ai/codebuddy-code|codebuddy
iflow|@iflow-ai/iflow-cli|iflow
letta|@letta-ai/letta-code|letta
forge|forgecode|forge
mimo|@mimo-ai/cli|mimo
codewhale|codewhale|codewhale
reasonix|reasonix|reasonix
vtcode|vtcode|vtcode
freebuff|freebuff|freebuff
nanocoder|@nanocollective/nanocoder|nanocoder
kode|@shareai-lab/kode|kode
command-code|command-code|cmd
autohand|autohand-cli|autohand
deepagents|deepagents-cli|deepagents
neovate|@neovate/code|neovate
dirac|dirac-cli|dirac
tura|tura-ai|tura
qodo|@qodo/command|qodo
gsd|gsd-pi|gsd
octofriend|octofriend|octofriend
every-code|@just-every/code|coder
snow-ai|snow-ai|snow
gitlab-duo|@gitlab/duo-cli|duo
nova|@compass-ai/nova|nova
blackbox|@blackbox_ai/blackbox-cli|blackbox
openclaw|openclaw|openclaw tui
claude|@agentclientprotocol/claude-agent-acp|claude-agent-acp
codex|@zed-industries/codex-acp|codex-acp'''
PY = '''mistral-vibe|mistral-vibe|vibe
gptme|gptme|gptme
aider|aider-chat|aider
deepagents|deepagents-code|dcode
ra-aid|ra-aid|ra-aid --chat
fast-agent|fast-agent-mcp|fast-agent go
mini-swe-agent|mini-swe-agent|mini
strix|strix-agent|strix
openhands|openhands|openhands
nanobot|nanobot-ai|nanobot agent
hermes|hermes-agent|hermes'''
part = int(sys.argv[1]); home = tempfile.mkdtemp()
todo = [('npm', *l.split('|')) for l in NPM.split('\n')] + [('py', *l.split('|')) for l in PY.split('\n')]
todo = [x for i, x in enumerate(todo) if i % 4 == part]
if part == 0 and sys.platform == 'darwin': todo.append(('brew', 'antigravity', 'antigravity-cli', 'agy'))
subprocess.run([sys.executable, '-m', 'pip', 'install', '-q', '--break-system-packages', '--user', 'uv'], check=False)
uv = subprocess.run([sys.executable, '-c', 'import uv; print(uv.find_uv_bin())'], capture_output=True, text=True).stdout.strip()
env = {k: v for k, v in os.environ.items() if not k.startswith(('GITHUB_', 'ACTIONS_', 'RUNNER_'))} | {'TERM': 'xterm-256color'}
env.pop('CI', None)
def install(x):
    kind, label, pkg, cmd = x; d = f'{home}/{label}-{pkg.replace("/", "_")}'
    try:
        if kind == 'brew': subprocess.run(['brew', 'install', '--cask', pkg], capture_output=True, timeout=240); return '/opt/homebrew/bin/agy' if os.path.exists('/opt/homebrew/bin/agy') else None
        if kind == 'npm': r = subprocess.run(['npm', 'install', '-g', '--silent', '--prefix', d, pkg], capture_output=True, text=True, timeout=240, env=env)
        else: r = subprocess.run([uv, 'tool', 'install', '-q', '--python', '3.12', pkg], capture_output=True, text=True, timeout=240, env=env | {'UV_TOOL_DIR': d + '/tools', 'UV_TOOL_BIN_DIR': d + '/bin'})
    except subprocess.TimeoutExpired: return None
    return f'{d}/bin/{cmd.split()[0]}' if os.path.exists(f'{d}/bin/{cmd.split()[0]}') else None
with ThreadPoolExecutor(5) as ex: bins = list(ex.map(install, todo))
def ps():
    o = {}
    for l in subprocess.run(['ps', '-axo', 'pid=,ppid=,command='], capture_output=True, text=True).stdout.splitlines():
        p = l.split(None, 2)
        if len(p) == 3: o[int(p[0])] = (int(p[1]), p[2])
    return o
res = []
for (kind, label, pkg, cmd), b in zip(todo, bins):
    if not b: res.append((label, pkg, 'not installed', '')); continue
    work = tempfile.mkdtemp(); pid, fd = pty.fork()
    if pid == 0:
        os.chdir(work); e = env | {'PATH': os.path.dirname(b) + ':' + env['PATH']}
        os.execvpe(b, [b] + cmd.split()[1:], e)
    def drain(fd=fd):
        try:
            while os.read(fd, 65536): pass
        except OSError: pass
    threading.Thread(target=drain, daemon=True).start()
    got = None; shape = ''
    for _ in range(5):
        time.sleep(1.5)
        if os.waitpid(pid, os.WNOHANG)[0]: got = 'exited by itself'; break
        t = ps(); kids = [p for p in t if p == pid or t[p][0] == pid]; shape = ' // '.join(t[p][1][:170] for p in kids) or shape
        d = json.loads(subprocess.run(['/bin/bash', 'yare-doctor.sh', 'json'], capture_output=True, text=True).stdout)
        seen = [s['label'].split('#')[0] for s in d['sessions']]; svc = [s['agent'] for s in d.get('services', [])]
        if os.waitpid(pid, os.WNOHANG)[0]: got = 'exited by itself'; break
        got = 'SEEN' if seen == [label] else f'MISSED seen={seen} services={svc}'
        if got == 'SEEN': break
    res.append((label, pkg, got, shape))
    t = ps(); kill = {pid}
    for _ in range(6): kill |= {p for p in t if t[p][0] in kill}
    for p in kill:
        try: os.kill(p, signal.SIGKILL)
        except OSError: pass
    time.sleep(.3)
for r in res: print('%-14s %-42s %s\n      %s' % r, flush=True)
bad = [r for r in res if r[2].startswith('MISSED')]
print('RESULT seen %d, missed %d, other %d' % (sum(r[2] == 'SEEN' for r in res), len(bad), sum(not r[2].startswith(('SEEN', 'MISSED')) for r in res)))
sys.exit(1 if bad else 0)

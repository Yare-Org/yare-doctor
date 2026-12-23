#!/usr/bin/env python3
"""Does "let builds take turns" help? You and three agents build on one computer, with and without the plugin's hook.

Usage: compare_turns.py [ROUNDS [SECONDS]]      default: 4 rounds of 60 seconds each way, about 13 minutes

Three agents build two real projects again and again (ripgrep with cargo, esbuild with go), 3 seconds apart. You build ripgrep
from scratch, 8 seconds apart. Every build starts from nothing. No Claude in it: the agents call the hook the way Claude Code
does, so this costs no tokens. Your builds never call the hook; it has to notice them by itself. Needs git, cargo, go and perl,
and nothing else running."""
import json, os, pathlib, shutil, statistics, subprocess, sys, tempfile, threading, time

SAVER = next(p for p in (pathlib.Path(__file__).resolve().parents[i] / 'plugins/yare-saver/scripts/saver.pl' for i in (1, 2)) if p.exists())
rounds, secs = (int(a) for a in (sys.argv[1:] + ['4', '60'][len(sys.argv) - 1:])[:2])
work = pathlib.Path(tempfile.mkdtemp(prefix='turns-'))
quiet = {'stdout': subprocess.DEVNULL, 'stderr': subprocess.DEVNULL}
for name, url, fetch in (('ripgrep', 'https://github.com/BurntSushi/ripgrep', ['cargo', 'fetch']), ('esbuild', 'https://github.com/evanw/esbuild', ['go', 'mod', 'download'])):
    subprocess.run(['git', 'clone', '-q', '--depth', '1', url, work / name], check=True)
    subprocess.run(fetch, cwd=work / name, check=True, **quiet)


def build(kind, who):
    out = work / f'out-{who}'
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir()
    cmd, where, env = (['cargo', 'build', '--offline'], 'ripgrep', {'CARGO_TARGET_DIR': str(out)}) if kind == 'cargo' else (['go', 'build', '-o', str(out / 'b'), './cmd/esbuild'], 'esbuild', {'GOCACHE': str(out)})
    return subprocess.run(cmd, cwd=work / where, env={**os.environ, **env}, **quiet).returncode


def trial(plugin, block):
    data, start = work / f'data-{plugin}-{block}', time.time()
    you, agents, failed = [], [], []

    def hook(mode, who, i, kind):
        subprocess.run(['perl', str(SAVER), mode], text=True, env={**os.environ, 'CLAUDE_PLUGIN_DATA': str(data)}, input=json.dumps({
            'session_id': who, 'cwd': str(work / 'ripgrep'), 'tool_name': 'Bash', 'tool_use_id': f'{who}{i}', 'tool_response': {'stdout': '', 'stderr': '', 'interrupted': False},
            'tool_input': {'command': 'cargo build' if kind == 'cargo' else 'go build ./cmd/esbuild'}}))

    def one(who, kind, first, pause, log, asks):
        time.sleep(first)
        i = 0
        while time.time() - start < secs:
            asked, i = time.time(), i + 1
            if asks: hook('before', who, i, kind)
            failed.append(build(kind, who) != 0)
            if asks: hook('after', who, i, kind)
            log.append(time.time() - asked)
            time.sleep(pause)

    who = [('a', 'go', .5, 3, agents, plugin), ('b', 'cargo', 1.5, 3, agents, plugin), ('c', 'go', 2.5, 3, agents, plugin), ('you', 'cargo', 4, 8, you, False)]
    threads = [threading.Thread(target=one, args=w) for w in who]
    for t in threads: t.start()
    for t in threads: t.join()
    return {'plugin': plugin, 'you': you, 'agents': agents, 'took': time.time() - start, 'failed': sum(failed)}


results = []
for b in range(rounds):
    for plugin in ((True, False) if b % 2 == 0 else (False, True)):
        r = trial(plugin, b)
        results.append(r)
        print(f"round {b + 1} {'with   ' if plugin else 'without'} you {' '.join(f'{x:.0f}' for x in r['you'])} | agents {' '.join(f'{x:.0f}' for x in r['agents'])} | all done after {r['took']:.0f}s | failed {r['failed']}", flush=True)
for plugin in (False, True):
    mine = [r for r in results if r['plugin'] == plugin]
    y, a = [sum((r[k] for r in mine), []) for k in ('you', 'agents')]
    print(f"{'with   ' if plugin else 'without'}: your build {statistics.mean(y):.1f}s ({len(y)} builds), an agent's {statistics.mean(a):.1f}s ({len(a)} builds), a round {statistics.mean(r['took'] for r in mine):.0f}s")
shutil.rmtree(work)

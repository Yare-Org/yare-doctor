import os, pty, shutil, subprocess, sys, threading, time, json, signal
pids = []
for a in ('claude', 'codex', 'agy'):
    w = shutil.which(a)
    print(a, w, os.path.realpath(w) if w else '', flush=True)
    if not w: continue
    pid, fd = pty.fork()
    if pid == 0:
        os.environ['TERM'] = 'xterm-256color'; os.execvp(a, [a])
    pids.append((a, pid))
    def drain(fd=fd):
        try:
            while os.read(fd, 4096): pass
        except OSError: pass
    threading.Thread(target=drain, daemon=True).start()
time.sleep(12)
subprocess.run("ps -axo pid,ppid,command | grep -iE 'claude|codex|agy|antigravity' | grep -v grep | cut -c1-200", shell=True)
subprocess.run(['/bin/bash', 'yare-doctor.sh', 'plain', '--no-color'])
subprocess.run(['/bin/bash', 'yare-doctor.sh', 'tree', '--no-color'])
d = json.loads(subprocess.run(['/bin/bash', 'yare-doctor.sh', 'json'], capture_output=True, text=True).stdout)
seen = sorted(s['label'].split('#')[0] for s in d['sessions'])
print('SEEN', seen, 'STARTED', [a for a, _ in pids], flush=True)
for _, p in pids:
    try: os.kill(p, signal.SIGKILL)
    except OSError: pass
want = sorted({'agy': 'antigravity'}.get(a, a) for a, _ in pids)
sys.exit(0 if seen == want else 1)

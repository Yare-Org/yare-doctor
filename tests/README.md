# yare-doctor detection tests

Run from the repo root. Both need only python3 and the script; neither touches your processes (they replay made-up process lists with `--from`).

| Test | What it checks |
|---|---|
| `python3 tests/matrix.py yare-doctor.sh` | About 1,350 generated command lines: 23 agents launched 20+ ways (bare, full path, node, bun, python, venv, uvx, npx, bunx), and 40 things per agent that only mention it (`--version`, `login`, `tail -f x.log`, `npm install -g`, `node server.js --name claude`...) that must not count |
| `python3 tests/tabs_pty.py yare-doctor.sh` | The tabbed screen in a real pseudo-terminal: tab keys, clicks, wheel, scroll, refresh, resize, Ctrl-C, a too-small terminal, and that the terminal is always restored |
| `python3 tests/forest.py 1 200 yare-doctor.sh` | Random process trees (agents inside agents, orphans, shuffled pids) compared with an independent calculation of which processes belong to which session |
| `bash tests/live_e2e.sh yare-doctor.sh` | Real processes started under agent names: checks the live-only paths (folders, git branches, stale git lock, listening ports, same-folder collision, `--redact`). Stops everything it starts |
| `python3 tests/saver_test.py` | The yare-saver plugin, driven the way Claude Code drives it (needs `perl` and `git`) |
| `python3 tests/compare_long.py FOLDER` | 14 bugs in one long conversation, with and without `/yare-saver:fresh`. Uses your own Claude account, about $7 at list prices |
| `python3 tests/compare_turns.py` | Your build next to three agents, with and without the plugin. About 13 minutes, no tokens. Needs `cargo` and `go` |
| `python3 tests/compare.py FOLDER` | Whole coding tasks in Claude Code, with and without the plugin, graded by checks Claude never sees. Uses your own Claude account: 30 sessions |

`bash yare-doctor.sh --selftest` runs the fixed cases (real process lists recorded from 16 agents, hosts, formats, fuzzing, privacy).

## Recording a real launch

`launch_in_pty.py` starts an agent for a few seconds in a pseudo-terminal with a throwaway HOME and saves the real `ps` list; `tree_only.py` keeps just that agent's process tree so `--from` can replay it. This is how the shapes in `--selftest` for Cline, Jules, Grok, Junie, OpenHands, Aider, Kimi, Goose and others were recorded. Some agents' install scripts write outside the folder you install into (Junie and Grok wrote to `~/.local` and `~/.grok`): check the home folder afterwards.

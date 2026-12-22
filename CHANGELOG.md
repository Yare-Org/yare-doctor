# Changelog

Versions follow [semver](https://semver.org). The 0.x line means the output format and options can still change.

## yare-saver 0.3.0 (2026-12-22)

- **New: `/yare-saver:fresh`.** Claude writes a short note, you type `/clear`, and the new conversation carries on from it. In our test (14 bugs in one long conversation, two runs each way) that took 40% fewer tokens and cost 15% less, and 72 of 72 checks passed both ways. Run it yourself with `tests/compare_long.py`.
- `/yare-saver:usage` works out from your own logs how much that would have saved you.
- When Claude Code compacts a conversation, the plugin asks it to keep your rules, names, numbers and decisions word for word.

## yare-saver 0.2.0 (2026-12-22)

The Claude Code plugin has its own version. `/plugin update yare-saver` gets this one.

- **It leaves out only what it knows:** passing tests and progress lines. Every other line stays, including prints and failures in a run that ended without an error code. Before, it kept what looked like a warning and dropped the rest.
- **It drops an old test result in more cases:** after an edit, a build, a script, an MCP call, or when you ask for the tests. Before, tests could be held back after a build into a folder git ignores.
- It works on several things in one command, such as `cat package.json && npm test`, and with `| tail`.
- It no longer gives Claude any instructions, and turns itself off where Claude keeps going around it.
- It tells you once when a conversation passes 150,000, 300,000 or 600,000 tokens.
- `/yare-saver:saved` takes off what Claude ran or read after all.
- `tests/compare.py` compares whole tasks with and without the plugin. Ours: 15 of 15 right both ways, 3% cheaper in total, about a quarter cheaper in the 3 where it had something to do.

## 0.4.0 (2026-12-22)

Did your agents get in each other's way this week? And: Linux, Windows, and a Claude Code plugin.

**New**

- `yare-doctor week` (and `history DAYS`): how often builds and tests of different sessions ran at the same time, from the logs Claude Code and Codex already keep. `week share` prints a link that shows as a picture; it holds six counts and nothing is uploaded.
- `today` (who was building when), `edits` (files two agents changed within an hour), `worktrees` (which agent worktrees are merged and can go), `ping` (tells you when Claude Code or Codex finishes), `port 3000`, `ports`, `mcp` and `disk`.
- **Linux and WSL, and Windows in Git Bash**, from the same file.
- **More than 70 agents** instead of 25: Antigravity (its command line tool and the app), Pi, Mistral Vibe, Rovo Dev, Amazon Q, Qoder, CodeBuddy, Letta Code, Forge, Command Code, gptme and many more, plus the adapters editors use to run Claude Code, Codex and Pi. Personal agents such as OpenClaw count when you have a chat open; their gateway is listed as a background service. The names are in one table at the top of the script, so adding one is a one-line change.
- A program that speaks the Agent Client Protocol is pointed out when the doctor does not know it.
- **yare-saver**, a Claude Code plugin that shortens long output, does not repeat test runs on unchanged code (even across sessions), and shows where your tokens go: `/plugin marketplace add Yare-Org/yare-doctor`, then `/plugin install yare-saver@yare`.

**Changed**

- The screen has five tabs instead of eight (Now, Agents, Processes, Week, Clean up) and says everything once. The plain report follows the same order.
- `watch` answers first: did your builds collide, for how long and when. Ctrl-C keeps the result, and a 60 second watch no longer runs over.
- CPU is a share of the whole machine everywhere.

**Fixed**

- On a Mac, agents written in Python (Aider, Hermes and others) were missed when they ran on python.org's or Homebrew's Python, which sits inside an app bundle.
- The warning that two sessions are building in the same folder could never appear, and the number of builds per session was always 0.
- Many everyday builds and tests were not recognised, such as `npm test`, `pnpm build`, `bun test`, `uv run pytest`, `docker build` and `dotnet test`.
- `watch` could count your own builds as the agents'.
- With `NO_COLOR`, most of the screen was drawn in reverse.

## 0.3.1 (2026-11-14)

- Sharing a card works again. The site moved to meetyare.dev, and the old address now redirects; 0.3.0 didn't follow the redirect, so pressing `s` said the upload failed. The upload now goes to meetyare.dev and follows the site's redirects, over https only.
- Links in the output point at meetyare.dev.

## 0.3.0 (2026-11-11)

Short share links for the card.

- `yare-doctor card` no longer prints a long link with the numbers in it. Press `s` to share: the numbers on the card are uploaded and you get a short link like `https://meetyare.vercel.app/c/k3T9xQ2a`, copied to the clipboard. Press `o` to share and open it in your browser. Any other key, or 60 seconds, finishes without sending anything.
- **This is the first and only network call in yare-doctor**, and it only happens on that key press. What is sent: health score and grade, agent sessions, memory held by agents, leftover processes, findings, chip, memory size and the yare-doctor version. No names, paths, commands or anything that identifies your Mac. When the output is piped, nothing is uploaded.
- Old long links from 0.2.x keep working.

## 0.2.2 (2026-11-11)

- Under `yare-doctor card`, press `o` to open the share page in your browser or `c` to copy the link. Terminal.app only opens links on cmd+double-click, so this works the same in every terminal. Nothing happens unless you press one of those keys; any other key, or 60 seconds, just finishes. When the output is piped there is no prompt.

## 0.2.1 (2026-11-11)

- The share link under `yare-doctor card` is a clickable hyperlink in the terminal: cmd+click opens it (iTerm2, Ghostty, WezTerm, kitty, VS Code, Warp; other terminals show the plain link). When piped, it is the plain link as before.

## 0.2.0 (2026-11-11)

A score you can share.

- `yare-doctor card` prints a link under the card. Paste it on X, Reddit, Slack or anywhere that shows link previews and it appears as a picture of your card: the health score and grade, agent sessions, memory held by agents, leftover processes and your chip and memory size.
- The link holds those counts only: no names, folder names, paths or commands. The script still sends nothing and opens nothing; it prints the link and you decide whether to post it.
- The selftest checks the link (248 checks).

## 0.1.2 (2026-11-10)

Leftover detection, from what people reported in public issues about agents that leave processes behind.

- A process with no parent whose command holds `.claude/shell-snapshots/` (the shell wrapper Claude Code starts for a Bash call) now counts as a possible leftover. So does a parentless test run (`pytest`, `jest`, `vitest`, `mocha`) alive over 30 minutes.
- Whatever a leftover started counts with it, so a busy child of a shell that outlived its session is listed too.
- The leftover list has a new CPU USED column, so a leftover that has used days of CPU time stands out from an idle one.
- Memory by program and repeated helpers say that the count is exact and the memory is an upper bound, because pages shared between copies are counted for each copy.

## 0.1.1 (2026-11-10)

A redesigned tabbed screen (what plain `yare-doctor` opens in a terminal). Nothing else changed: detection, the plain report and the JSON output are as in 0.1.0.

- The title and the tab bar can no longer scroll off the screen: every row is placed by its row number and line wrapping is off, so a long line is cut at the edge instead of pushing the bar away. The terminal size is re-read every second. The bar fits 80 columns.
- The Overview reads top to bottom: a one-line summary, this Mac's gauges, your agents (top 4), then the top findings. Sessions, Processes, Activity, Findings, Agents and Help are shorter, one idea per row.
- Colour: an icon and colour per gauge row, a colour per tab (the active tab is a block of its own colour), a gradient title and coloured section bars.

## 0.1.0 (2026-11-08)

First public release.

**Detection**
- Recognises 25 coding agents (Claude Code, Codex, Gemini, OpenCode, Aider, Cursor, Amp, Goose, Crush, Droid, Qwen, Kiro, Copilot, Hermes, Auggie, Cline, Plandex, OpenHands, Kimi, Devin, Kilo, Continue, Grok, Junie, Jules), including ones started through node, python, bun, uv, npx or an app bundle (the Claude desktop app's Code tab, Junie), and npm installs that ship `claude.exe`-style binaries.
- Only the program an interpreter runs counts, never its arguments (`node server.js --name claude` is not a session). Desktop apps, `--version`, `login`, `mcp` and background daemons (`codex app-server --managed-daemon`, `opencode serve --service`, `cline --cline-hub-daemon`) are not counted as sessions.
- Found on the first run on another Mac: the Claude in Chrome bridge (`claude --chrome-native-host`, started by the browser extension) is a service, not a session, and no longer makes the whole browser a "host app". The CPU row now shows the CPU actually in use, with the load average beside it: a high load with a quiet CPU (after a restart, while Spotlight indexes) is a note, not "busy".
- An agent running as a background service (a Hermes gateway, `codex app-server --managed-daemon`, a Cline hub daemon) is listed as a service, not counted as a session.
- Processes that look like a coding agent the doctor does not know (they start MCP servers, or run with agent-style flags) are listed; `YARE_DOCTOR_AGENTS=name` adds one by program name.
- Sessions are numbered oldest first, so labels stay put. The host is found from the app, tmux or ssh (19 terminals and editors tested).
- All 25 agents were launched for real on one Apple Silicon Mac (Hermes and the Claude desktop app were seen live) and their actual process lists are in `--selftest`.

**What it shows**
- Per session: folder, git branch (read from `.git/HEAD`, no git run), MCP servers, network bytes, program version, what it is running now.
- Findings: sessions building in the same folder, stale git locks, a session waiting for a password or login, a spawn storm, two versions of one agent running, an overloaded Mac, VM memory, forgotten sessions, idle and repeated helpers, held ports.
- A health score and grade. CPU is measured over a second, not read from `ps`.

**Views and outputs**
- Tables: every column header is aligned over its column with two-space gaps (sessions, host apps, CPU, memory, watch); the folder and process-name columns use the spare terminal width; a self-test checks that the sessions table lines up at 80, 100 and 110 columns.
- **A tabbed screen.** Plain `yare-doctor` in a terminal opens clickable tabs: Overview (verdict, dashboard, top findings), Sessions, Processes (CPU and memory), Activity (builds, ports, leftovers), Findings, Tree, Agents (what is installed), Help. Left/Right, Tab or a click switches tabs; Up/Down or the wheel scrolls; `r` refreshes, `a` auto-refreshes, `q` quits, and the terminal is always restored. `yare-doctor plain`, piping, `--json` and the other views print plain text as before.
- One command does most of it: plain `yare-doctor` shows sessions, what each started, CPU and memory, builds, findings and which agents are installed. Plain words work like options (`yare-doctor watch 60`, `tree`, `why 1234`, `cleanup`, `share`, `json`); `help` is short and `help all` lists every option.
- `--sessions`, `--tree`, `--why PID`, `--installed`, `--cleanup` (prints kill commands, never runs them), `--card`, `--awards`, `--zoo`, `--vibe`, `--slow`, `--compare`, `--rules`, `--live`, `--watch`.
- `--json`, `--prom`, `--md`, `--html`, `--ascii`, `--light`, `--share`, `--redact`, `--oneline`, `--check` with budget limits and `--notify`, `--snippet launchd|cron|tmux|zsh|statusline`, `--completions bash|zsh`.

**Trust**
- `--selftest` (246 checks), `--checksum`, `--capture` (masks private words) and `--from FILE` to replay a process list on another machine. `tests/` has a generated test of about 1,300 command lines, a random process-tree test, a live end-to-end test and a recorder for real launches. CI runs them on macOS 15 (Apple silicon and Intel).
- Tested on one Mac so far. If it misses an agent on yours, send `bash yare-doctor.sh --capture` output in an issue.

Read-only: no network, no files written, nothing stopped (the optional `--notify` shows a macOS notification). One bash script that works with the bash that ships with macOS (3.2).

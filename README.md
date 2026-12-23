# yare-doctor

**Did your coding agents get in each other's way this week?** One read-only script that answers that, and shows what every agent on your computer is running, using and leaving behind.

```sh
brew install yare-org/tap/yare-doctor
yare-doctor week
```

```text
  Yes, they got in each other's way. 19 of 22 builds and tests overlapped.
  36 min with two or more at once. The worst: 3 at once, Mon 21 Dec at 19:06.

  What they ran most  4 sessions
  Command                      Runs   Typical     Total  Overlapped
  npm test                        8    8m 50s    56 min  7
  npm run build                   5    3m 20s    30 min  3
  cargo test                      4    6m 40s    27 min  4
```

(Sample data.) It reads the logs Claude Code and Codex already keep, so there is an answer the first time you run it.

Works on macOS, Linux and WSL, and on Windows in Git Bash. It is one bash file: **read it before you run it.**

## Without Homebrew

```sh
curl -fsSLO https://github.com/Yare-Org/yare-doctor/releases/latest/download/yare-doctor.sh
curl -fsSLO https://github.com/Yare-Org/yare-doctor/releases/latest/download/yare-doctor.sh.sha256
shasum -a 256 -c yare-doctor.sh.sha256     # must print: yare-doctor.sh: OK (on Linux: sha256sum -c)
bash yare-doctor.sh
```

## What you can ask it

| Command | The answer |
|---|---|
| `yare-doctor` | A screen with five tabs: Now, Agents, Processes, Week, Clean up. `?` for help, `q` to quit |
| `yare-doctor plain` | The same as one text report. You also get this when you pipe it |
| **Do they get in the way?** | |
| `yare-doctor week` | Did your agents build at the same time this week? |
| `yare-doctor today` | Who was building when, one lane per agent |
| `yare-doctor edits` | Did two agents change the same file within an hour? |
| `yare-doctor watch` | Do their builds collide with *yours*? Watches for 60 seconds |
| **What is going on?** | |
| `yare-doctor ping` | Tells you when Claude Code or Codex finishes its turn |
| `yare-doctor tree` | Everything each agent started |
| `yare-doctor port 3000` | What holds this port, and which agent started it |
| `yare-doctor why 1234` | Who started this process |
| `yare-doctor mcp` | MCP servers per session, and which are copies |
| **Clean up** | |
| `yare-doctor cleanup` | What could be closed, with the commands. It never runs them |
| `yare-doctor worktrees` | Which agent worktrees are merged and can go |
| `yare-doctor disk` | Space taken by chats, logs and caches |
| **Share** | |
| `yare-doctor week share` | A post with a link that shows your week as a picture |
| `yare-doctor card` | Your computer's score as a small card |

`yare-doctor help all` lists every option, including `json`, `check` for scripts, and `redact` to hide folder names.

It knows more than 70 agents, including Claude Code, Codex, Antigravity, Gemini CLI, OpenCode, Cursor's agent, Copilot, Amp, Aider, Pi, Droid, Goose and Kiro (`yare-doctor --rules` lists them all). It also points out programs that behave like a coding agent but are not on the list. If yours is missing, run `YARE_DOCTOR_AGENTS=name yare-doctor`, and please send the output of `yare-doctor capture` in an issue.

## Claude Code plugin: fewer tokens, and your build goes first

In Claude Code:

```text
/plugin marketplace add Yare-Org/yare-doctor
/plugin install yare-saver@yare
```

When a conversation gets long and expensive, it lets Claude carry on from a short note: 40% fewer tokens for the same work in our test. It also leaves passing tests and progress lines out of what Claude reads, and nothing else. When the computer is full, Claude's next build waits for yours: with three agents building, ours took 20 seconds instead of 37. When the same tests just ran and nothing changed, they don't run again, even from another session. `/yare-saver:usage` shows where your tokens went, and `/yare-saver:saved` what the plugin saved. [How it works, what we measured, and what it leaves alone](plugins/yare-saver/README.md).

## What it does not do

- **It changes nothing.** It writes no files and stops no process. Where something could be closed or deleted, it prints the command for you.
- **It sends nothing**, with one exception you have to press a key for: under `yare-doctor card`, `s` or `o` uploads the numbers on the card (score, grade, sessions, agent memory, leftovers, findings, chip, memory size, version) to meetyare.dev for a short link. `week share` uploads nothing: its link holds six counts.
- **It shows names on your screen.** Programs, folders and ports are in the report, so look before you post a screenshot, or add `redact`.

## Limits, stated plainly

- **Overlap is not lost time.** `week` shows how often builds ran at the same time. If the same command ran both alone and next to another build, it also shows both typical times, but your code changed between those runs, so treat it as a hint.
- **`week` sees Claude Code and Codex only**, because those keep logs it can read. Commands an agent started in the background are counted separately, and anything over half an hour is left out: that was usually waiting for your OK.
- **Finding agents is by program name and parentage**, so it can miss one or name one wrongly. We started about 50 of the 70 for real to check. The rest, such as Amazon Q and Rovo Dev, are matched by the program names in their docs.
- **"Looks forgotten", "idle helper" and "leftover" are guesses** with fixed thresholds. `yare-doctor --rules` prints every one of them.
- CPU is measured between two moments, not read from `ps`, and is a share of the whole machine.
- Every release is tested on real macOS (Apple silicon and Intel), Linux and Windows machines, but those have no agents running. If it is wrong on yours, `yare-doctor capture > capture.txt` (a process list with arguments masked) makes a useful issue.

## About

Made by the team building **Yare**, a Mac app that gives each agent its turn so your own builds go first. It is an early prototype and not released, and we have not measured a speed-up. If you run two or more agents, [the waitlist is here](https://meetyare.dev/?utm_source=github&utm_medium=readme&utm_campaign=doctor), and we would like to hear what your week looked like: [open an issue](https://github.com/Yare-Org/yare-doctor/issues).

MIT licensed. Changes are in [CHANGELOG.md](CHANGELOG.md).

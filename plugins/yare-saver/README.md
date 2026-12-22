# Yare Saver

A Claude Code plugin that saves tokens and compute. Nothing to set up after you install it:

```
/plugin install yare-saver --marketplace Yare-Org/yare-doctor
```

On a version of Claude Code before 2.1.275, run `/plugin marketplace add Yare-Org/yare-doctor` and then `/plugin install yare-saver@yare`.

## Why it saves anything

Claude has no memory between requests, so Claude Code sends the whole conversation again each time. Whatever a command prints is therefore paid for once when it arrives, and again (at a lower, cached price) with every request after that. Less text in the conversation is the saving. Tests that don't run are the other one: that is time and CPU on your computer.

## What it does by itself

- **Shortens long output.** When a build, test or install passes, Claude reads the warnings and the ending instead of every line. The full log stays on your disk for 7 days, and Claude knows where it is. Output of a run that failed is never touched.
- **Does not repeat test runs.** If the same tests, lint or type check passed in the last 30 minutes, or failed in the last 10, and no file changed since, Claude gets that result instead of running them again.
- **Shares a run between sessions.** If another session is running the same tests on the same code right now, it waits up to a minute for that result instead of starting a second run.
- **Tidies other output.** JSON without its indentation, repeated lines folded, no progress bars or colour codes, lines over 2,000 characters cut (and kept on disk).
- **Guards big files.** Claude is asked to search lockfiles, minified files, source maps, and logs or data files over 100 KB instead of reading them whole.
- **Warns before an expensive resume.** When you resume a conversation of over 100,000 tokens that is no longer cached, you see what the next message costs. Only you see it, so it adds no tokens.

Claude can always ask twice to run or read something anyway. To make this work, the plugin adds two lines to each session (about 60 tokens).

How much it saves depends on your work. For example, `npm test` in expressjs/body-parser prints 396 lines, and Claude reads 22 (94% fewer characters). Most other output barely changes. `/yare-saver:saved` shows your own number.

## Commands

| Command | What it does |
|---|---|
| `/yare-saver:usage` | Where your tokens went in the last 7 days: which tools, the biggest results, and what would help most. It reads the logs Claude Code keeps on your computer. |
| `/yare-saver:saved` | How many tokens and test runs the plugin saved in the last 7 days. |
| `/yare-saver:doctor` | What your coding agents are doing to this computer, with [yare-doctor](https://github.com/Yare-Org/yare-doctor). |

Add a number to the first two for another number of days.

## Good to know

- **Private.** It makes no network calls. Logs and results stay in the plugin's own folder.
- **Careful.** It never approves a command and never changes one. A command with a pipe, `;` or `||` is left alone, because then nobody can tell that it passed. Repeats are only skipped inside a git repository.
- **It cannot see everything.** Tests that depend on something outside the repository, such as a database, can change without a file changing. Commands with `e2e`, `integration` or `staging` in them always run. You can turn each part off in the plugin's settings.
- **Token counts are estimates**, at 4 characters for a token.
- Needs `perl`, which macOS and Git for Windows have, and nearly every Linux. Without it the plugin does nothing.

Made by [Yare](https://meetyare.dev/?ref=plugin), an early prototype Mac tool for running several coding agents on one machine.

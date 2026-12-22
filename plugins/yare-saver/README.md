# Yare Saver

A Claude Code plugin that saves tokens and compute. Nothing to set up after you install it:

```
/plugin install yare-saver --marketplace Yare-Org/yare-doctor
```

On a version of Claude Code before 2.1.275, run `/plugin marketplace add Yare-Org/yare-doctor` and then `/plugin install yare-saver@yare`.

## Why it saves anything

Claude has no memory between requests, so Claude Code sends the whole conversation again each time. Whatever a command prints is therefore paid for once when it arrives, and again (at a lower, cached price) with every request after that. Less text in the conversation is the saving. Tests that don't run are the other one: that is time and CPU on your computer.

## What it does by itself

- **Leaves the noise out of build and test output.** Passing tests and progress lines go. Every other line stays, in order. The full log is on your disk for 7 days, and Claude knows where.
- **Does not repeat test runs.** If the same tests, lint or type check passed in the last 30 minutes, or failed in the last 10, and nothing happened since that could change that, Claude gets that result instead of running them again.
- **Shares a run between sessions.** If another session is running the same tests on the same code right now, it waits up to a minute for that result instead of starting a second run.
- **Tidies other output.** JSON without its indentation, repeated lines folded, no progress bars or colour codes, lines over 2,000 characters cut (and kept on disk). The text of a file is never touched.
- **Guards big files.** Claude is asked to search lockfiles, minified files, source maps, and logs or data files over 100 KB instead of reading them whole.
- **Tells you when a conversation is expensive.** Once at 150,000, 300,000 and 600,000 tokens, and before you resume a big one that is no longer cached. Only you see it, so it adds no tokens.

It gives Claude no instructions. Installing it adds one line to each session: what `/yare-saver:doctor` is for.

## Does Claude still do the job as well?

That comes first. Where saving tokens and seeing everything are at odds, Claude sees everything:

- **It only leaves out lines it knows.** There is a [list of patterns](scripts/saver.pl) for passing tests and progress, and a line that is not on it stays: a failure, a warning, a print you added, a tool nobody here has heard of. Tests that passed but were slow or partly skipped stay too. To check, we hid 12,000 such lines at random places in the output of mocha, vitest, cargo, pytest, pip and node: none was lost.
- **Output of a command that failed is never touched.**
- **In doubt, the tests run.** An old result is dropped after any edit, any command that does more than look (a build, a script, starting a service), any call to an MCP server, and when you ask for the tests yourself. A failure is dropped as soon as you write anything.
- **Claude can always go around it** by asking twice, and when it does so often, the plugin turns that part off for that project for a week.

We also gave Claude five coding tasks on two real projects, three times with the plugin and three times without. Checks that Claude never saw graded the work: **15 of 15 right with the plugin, 15 of 15 without.** That is a small test. It rules out a big difference, not a small one. Run it yourself with [compare.py](https://github.com/Yare-Org/yare-doctor/blob/main/tests/compare.py); it uses your own Claude account.

## How much does it save?

It depends on your work, and it is often little:

- **A long test run:** `npm test` in expressjs/body-parser prints 396 lines, and Claude reads 25 (90% fewer characters).
- **Whole tasks:** in the 15 tasks above it had something to do in 3, and those cost about a quarter less. In the other 12, Claude had already cut the output itself (`npm test | tail -30`). All 15 together cost 3% less, which can be chance.
- It does most in projects with long test output, and when several sessions work on the same code.

`/yare-saver:saved` shows your own number, and takes off what Claude read or ran after all.

## Commands

| Command | What it does |
|---|---|
| `/yare-saver:usage` | Where your tokens went in the last 7 days: which tools, the biggest results, and what would help most. It reads the logs Claude Code keeps on your computer. |
| `/yare-saver:saved` | How many tokens and test runs the plugin saved in the last 7 days. |
| `/yare-saver:doctor` | What your coding agents are doing to this computer, with [yare-doctor](https://github.com/Yare-Org/yare-doctor). |

Add a number to the first two for another number of days.

## Good to know

- **Private.** It makes no network calls. Logs and results stay in the plugin's own folder. Of what you write to Claude it keeps only the time.
- **Careful.** It never approves a command and never changes one. Repeats are only skipped inside a git repository.
- **It cannot see everything.** Something you do outside Claude, such as changing a database by hand, can change a test without a file changing. Commands with `e2e`, `integration` or `staging` in them always run. You can turn each part off in the plugin's settings.
- **Token counts are estimates**, at 4 characters for a token.
- Needs `perl`, which macOS and Git for Windows have, and nearly every Linux. Without it the plugin does nothing.

Made by [Yare](https://meetyare.dev/?ref=plugin), an early prototype Mac tool for running several coding agents on one machine.

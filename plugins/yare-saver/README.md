# Yare Saver

A Claude Code plugin that saves tokens and compute. In our tests, Claude fixed the same 14 bugs with **40% fewer tokens** and 15% lower cost, and the work was as good. And with three agents building, **your own build took 20 seconds instead of 37**.

```
/plugin install yare-saver --marketplace Yare-Org/yare-doctor
```

On a version of Claude Code before 2.1.275, run `/plugin marketplace add Yare-Org/yare-doctor` and then `/plugin install yare-saver@yare`.

## Long conversations: `/yare-saver:fresh`

Claude has no memory between requests, so Claude Code sends the whole conversation again with every step. The longer it gets, the more each step costs.

1. The plugin tells you when yours passes 150,000 tokens.
2. Type `/yare-saver:fresh`. Claude writes a short note: what you want, your rules, names and numbers in your own words, what is done, what was decided, what is open.
3. Type `/clear` and carry on. The new conversation starts from the note, and knows where the old one is if it has to look something up.

Changing to a new topic? Just `/clear`. `/compact` also makes a conversation shorter, but it keeps much more, and in our test it cost more than it saved.

`/yare-saver:usage` works out from your own logs how much this would have saved you.

## What it does by itself

- **Leaves the noise out of build and test output.** Passing tests and progress lines go. Every other line stays, in order. The full log is on your disk for 7 days, and Claude knows where.
- **Does not repeat test runs.** If the same tests, lint or type check passed in the last 30 minutes, or failed in the last 10, and nothing happened since that could change that, Claude gets that result instead of running them again.
- **Shares a run between sessions.** If another session is running the same tests on the same code right now, it waits up to a minute for that result instead of starting a second run.
- **Lets builds take turns.** When the processor is full or memory is short, Claude's next build or test run waits until yours, or another session's, is done. For at most two minutes, and never when there is room for both. [What that does](#your-build-first).
- **Tidies other output.** JSON without its indentation, repeated lines folded, no progress bars or colour codes, lines over 2,000 characters cut (and kept on disk). The text of a file is never touched.
- **Guards big files.** Claude is asked to search lockfiles, minified files, source maps, and logs or data files over 100 KB instead of reading them whole.
- **Tells you when a conversation is expensive.** Once at 150,000, 300,000 and 600,000 tokens, and before you resume a big one that is no longer cached. Only you see it, so it adds no tokens.
- **Keeps what matters when Claude Code compacts.** It asks for your rules, names, numbers and decisions word for word.

Installing it adds one line to each session: what `/yare-saver:doctor` is for.

## Does Claude still do the job as well?

That comes first. Where saving tokens and seeing everything are at odds, Claude sees everything:

- **It only leaves out lines it knows.** There is a [list of patterns](scripts/saver.pl) for passing tests and progress, and a line that is not on it stays: a failure, a warning, a print you added, a tool nobody here has heard of. Tests that passed but were slow or partly skipped stay too. To check, we hid 12,000 such lines at random places in the output of mocha, vitest, cargo, pytest, pip and node: none was lost.
- **Output of a command that failed is never touched.**
- **In doubt, the tests run.** An old result is dropped after any edit, any command that does more than look (a build, a script, starting a service), any call to an MCP server, and when you ask for the tests yourself. A failure is dropped as soon as you write anything.
- **Claude can always go around it** by asking twice, and when it does so often, the plugin turns that part off for that project for a week.

We also tested whole tasks, graded by checks that Claude never saw:

- **One long job:** 14 bugs in Express, one after the other, with rules, names and dates given only at the start. Two runs each way: **72 of 72 checks passed with the plugin, 72 of 72 without.**
- **Short tasks:** five tasks on two projects, three times each way: **15 of 15 right with it, 15 of 15 without.**

These are small tests with one model (Sonnet). They rule out a big difference, not a small one. Run them on your own Claude account: [compare_long.py](https://github.com/Yare-Org/yare-doctor/blob/main/tests/compare_long.py) and [compare.py](https://github.com/Yare-Org/yare-doctor/blob/main/tests/compare.py).

## How much does it save?

| | Tokens sent | Cost at list prices |
|---|---|---|
| 14 bugs, one long conversation | 15.9M | $3.67 |
| The same with `/yare-saver:fresh`, once at 150,000 tokens | 9.6M (40% less) | $3.12 (15% less) |

Cost falls less than tokens, because tokens that are sent again are cheap. It grows with the length of your conversations: after the note, the rest of the job cost about a third less. Conversations that stay short save little: the five short tasks cost 3% less, which can be chance.

A long test run gets much shorter too: `npm test` in expressjs/body-parser prints 396 lines, and Claude reads 25.

`/yare-saver:saved` shows what the automatic part saved you, and takes off what Claude read or ran after all.

## Your build first

Three agents build, and so do you. We timed it on two real projects (ripgrep and esbuild, every build from scratch), four rounds each way:

| | Without | With |
|---|---|---|
| Your build | 37.4 s | **19.5 s** |
| An agent's build, with its wait | 39.5 s | 36.8 s |
| Builds the agents finished | 24 | 24 |

Your build doesn't ask the plugin anything: it sees it in the list of running programs, and holds back Claude's next one. A build that already runs is never paused.

- That was a Linux machine with 4 cores that had nothing else to do. On a computer with more room, less waits and less is gained. We haven't timed it on a Mac yet.
- When several agents start at the same moment and nobody else is waiting, most of them get their answer sooner, but the last one can be done a little later (9% in our test).
- Only Claude Code sessions with this plugin wait. Codex and other agents don't, but their builds are noticed like yours. On Windows it only sees other Claude Code sessions.
- Builds that Claude runs in the background don't wait.

Try it on your computer: [compare_turns.py](https://github.com/Yare-Org/yare-doctor/blob/main/tests/compare_turns.py). It uses no tokens. This is one small part of what [Yare](https://meetyare.dev/?ref=plugin) is being built to do for all your agents.

## Commands

| Command | What it does |
|---|---|
| `/yare-saver:fresh` | Writes a short note, so that you can `/clear` and carry on for less. |
| `/yare-saver:usage` | Where your tokens went in the last 7 days: which tools, the biggest results, and what would help most. It reads the logs Claude Code keeps on your computer. |
| `/yare-saver:saved` | How many tokens and test runs the plugin saved in the last 7 days, and how often builds took turns. |
| `/yare-saver:doctor` | What your coding agents are doing to this computer, with [yare-doctor](https://github.com/Yare-Org/yare-doctor). |

Add a number to `usage` or `saved` for another number of days.

## Good to know

- **Private.** It makes no network calls. Logs and results stay in the plugin's own folder. It looks at the list of running programs to see whether you are building, and keeps none of it. Of what you write to Claude it keeps only the time, and the note you ask for until the next conversation has read it.
- **Careful.** It never approves a command and never changes one. Repeats are only skipped inside a git repository.
- **It cannot see everything.** Something you do outside Claude, such as changing a database by hand, can change a test without a file changing. Commands with `e2e`, `integration` or `staging` in them always run. You can turn each part off in the plugin's settings.
- **Token counts are estimates**, at 4 characters for a token.
- Needs `perl`, which macOS and Git for Windows have, and nearly every Linux. Without it the plugin does nothing.

Made by [Yare](https://meetyare.dev/?ref=plugin), an early prototype Mac tool for running several coding agents on one machine.

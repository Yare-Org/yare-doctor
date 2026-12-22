# Yare Saver

A Claude Code plugin that saves tokens and compute. Nothing to set up.

- **Shortens long output.** When a build, test or install passes, Claude reads the warnings and the ending instead of every line. The full log stays on your disk for 7 days, and Claude knows where it is. Output of a run that failed is never touched.
- **Skips repeated tests.** If the same tests, lint or type check passed in the last 30 minutes and no file changed since, Claude gets that result instead of running them again. It works across sessions in the same folder. Claude can always ask twice to run them anyway.
- **Guards generated files.** Claude is asked to search lockfiles, minified files and source maps instead of reading them whole.

To make that work, it adds one line to each session (about 60 tokens) that asks Claude to run builds and tests as plain commands, without `| tail`.

## Commands

| Command | What it does |
|---|---|
| `/yare-saver:saved` | How many tokens and test runs it saved in the last 7 days. Add a number for more days. |
| `/yare-saver:doctor` | What your coding agents are doing to this computer, with [yare-doctor](https://github.com/Yare-Org/yare-doctor). |

## Good to know

- **Private.** It makes no network calls. Logs and results stay in the plugin's own folder.
- **Careful.** It never approves a command and never changes one. A command with a pipe, `;` or `||` is left alone, because then nobody can tell that it passed. Repeats are only skipped inside a git repository.
- **It cannot see everything.** Tests that depend on something outside the repository, such as a database, can change without a file changing. Commands with `e2e`, `integration` or `staging` in them always run. You can turn each part off in the plugin's settings.
- **Token counts are estimates**, at 4 characters for a token.
- Needs `perl`, which macOS and Git for Windows have, and nearly every Linux. Without it the plugin does nothing.

Made by [Yare](https://meetyare.dev/?ref=plugin), an early prototype Mac tool for running several coding agents on one machine.

---
name: saved
description: Shows how many tokens and test runs Yare Saver saved
disable-model-invocation: true
argument-hint: "[days]"
allowed-tools: Bash(perl *)
---

This is the report, already up to date:

!`perl "${CLAUDE_PLUGIN_ROOT}/scripts/saver.pl" report $ARGUMENTS`

Show the report to the user as it is. Add nothing to it, and do not run any commands.

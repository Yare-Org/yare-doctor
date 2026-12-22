---
name: fresh
description: Writes a short note of this conversation, so that you can type /clear and carry on for a fraction of the tokens
disable-model-invocation: true
allowed-tools: Bash(perl *)
---

This conversation has become long, and all of it goes along with every step. Write a note from which a new conversation can carry on as well as this one would. The new one knows nothing except the note.

Save it with exactly one command, and do nothing else first:

```
perl "${CLAUDE_PLUGIN_ROOT}/scripts/saver.pl" keep "${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PROJECT_DIR}" "${CLAUDE_SESSION_ID}" <<'END_OF_NOTE'
(the note)
END_OF_NOTE
```

What goes into the note, each under its own heading, and left out if there is nothing:

- **What the user wants:** the goal, and every rule, limit and preference that still holds, in the user's own words. Every name, number, ID, date and link they gave.
- **Done:** in order, one line for each thing: the file, what was wrong or wanted, what changed.
- **Decided:** each decision and its reason. What was tried and did not work.
- **State:** the branch, what is not committed, how to run the tests and their last result, anything still running.
- **Next:** what is open, and what the user asked for last if it is not finished.

Write facts, not a story. Leave out what you know from your own instructions and not from the user: the new conversation has those too. Do not copy the text of files or logs: name the file. Do not guess: leave out what you are not sure of, or say that you are not sure. At most 8,000 characters.

Then tell the user what the command says to tell them, and nothing else. $ARGUMENTS

---
name: doctor
description: See what coding agents are doing to this computer. Use when the machine is slow, or when agents, builds or ports get in each other's way.
allowed-tools: Bash(bash *yare-doctor.sh *)
---

Run the read-only script that comes with this plugin, with the one command that fits the question:

`bash "${CLAUDE_PLUGIN_ROOT}/scripts/yare-doctor.sh" COMMAND --no-color`

| Question | COMMAND |
|---|---|
| Why is this machine slow? What is running? | `plain` |
| Did agents build at the same time this week? | `week` |
| Did two agents change the same file? | `edits` |
| What holds port 3000? | `port 3000` |
| What was left behind, and what can be closed? | `cleanup` |
| Which old worktrees can go? | `worktrees` |

Answer in a few sentences with the numbers that matter. It prints commands that close programs or remove worktrees: show them, and run one only if the user says so.

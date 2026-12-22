#!/bin/bash
# yare-doctor: read-only check of what your coding agents are doing to this computer. macOS, Linux (and WSL), Windows (Git Bash).
# It only asks questions. macOS: ps, sysctl, memory_pressure, pmset, df, sw_vers, vm_stat, ioreg, tmutil (status only) and lsof
# (listing, never connecting). Linux: ps, df and files under /proc and /sys. Windows: one PowerShell query. `week`, `history`,
# `today`, `edits`, `ping` and `disk` also read the logs and folders the agents keep in your home folder; `worktrees` asks git. No network (except `curl` to upload a card's numbers
# when you press s under `yare-doctor card`), no files written, nothing killed or changed. Early prototype helper from the Yare
# project. It reports; it does not claim a speed-up. Works with the bash that ships with macOS (3.2).
#
# What it does that Activity Monitor does not: it follows the parent chain of every process, so it can say which agent
# session started what, how much of the machine each session is holding, who is using the CPU, and what was left behind.
VERSION="0.4.0"; RELEASED="2026-12-22"
set -u
# macOS, Linux (including WSL) or Windows (in Git Bash). MACH is the word the report uses for the computer.
WSL=0
case "$(uname -s)" in
  Darwin) OS=mac; MACH=Mac ;;
  Linux) OS=linux; MACH=machine; case "$(uname -r)" in *[Mm]icrosoft*) WSL=1 ;; esac ;;
  MINGW*|MSYS*|CYGWIN*) OS=win; MACH=PC ;;
  *) OS=other; MACH=computer ;;
esac
# cron and launchd start scripts with almost no environment: make sure HOME and the system tool folders exist
if [ -z "${HOME:-}" ]; then HOME=$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2>/dev/null | awk '{ print $2 }'); HOME=${HOME:-/var/root}; export HOME; fi
PATH="${PATH:-/usr/bin:/bin}:/usr/sbin:/sbin:/usr/bin:/bin"; export PATH

usage() {
  local b="" d="" x=""
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then b=$'\033[1m'; d=$'\033[2m'; x=$'\033[0m'; fi
  cat <<EOF
${b}yare-doctor $VERSION${x}  what are your coding agents doing to this ${MACH}?

  ${b}yare-doctor${x}             the screen: now, agents, processes, week, clean up (? for help)
  ${b}yare-doctor plain${x}       the same as one text report

${b}Do they get in the way?${x}
  ${b}yare-doctor week${x}        did your agents build at the same time this week?
  ${b}yare-doctor today${x}       who was building when, one lane per agent
  ${b}yare-doctor edits${x}       did two agents change the same file?
  ${b}yare-doctor watch${x}       do their builds collide with yours? (60 seconds)

${b}What is going on?${x}
  ${b}yare-doctor ping${x}        tells you when an agent finishes
  ${b}yare-doctor tree${x}        everything each agent started
  ${b}yare-doctor port 3000${x}   what holds this port, and which agent started it
  ${b}yare-doctor why 1234${x}    who started this process

${b}Clean up${x}
  ${b}yare-doctor cleanup${x}     what could be closed, with the commands
  ${b}yare-doctor worktrees${x}   which agent worktrees can go
  ${b}yare-doctor disk${x}        space taken by chats, logs and caches

${b}Share${x}
  ${b}yare-doctor card${x}        your ${MACH}'s score as a small card
  ${b}yare-doctor share${x}       a line of counts to paste (add ${b}redact${x} to hide names)

${d}Every option: yare-doctor help all
Read-only: writes nothing, stops nothing, sends nothing unless you share a card.${x}
EOF
}

usage_all() {
  local b="" d="" x=""
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then b=$'\033[1m'; d=$'\033[2m'; x=$'\033[0m'; fi
  cat <<EOF
${b}yare-doctor $VERSION${x}  ${d}what are your coding agents doing to this ${MACH}? Read-only.${x}

${b}USAGE${x}   bash yare-doctor.sh [option]

${b}LOOK${x}
  ${b}(no option)${x}      one snapshot now. Run it while your agents are working.
  ${b}--watch [SECS]${x}   sample every 5 s (default 60): how often an agent's build ran at the same time as one
                    of yours, and how long agents squeezed a busy ${MACH}.
  ${b}--week${x}           did your agents' builds and tests run at the same time in the last 7 days? Read from the logs Claude Code
                    and Codex keep in your home folder. ${b}--history DAYS${x} for another period. Works with --json and --share.
  ${b}--today${x}          who was building when since midnight, one lane per agent.   ${b}--edits [DAYS]${x}  files that two agents changed within an hour.
  ${b}--worktrees${x}      which agent worktrees are merged and can go, and which still hold work. Asks git, changes nothing.
  ${b}--ping${x}           a bell and a notification when Claude Code or Codex finishes its turn.   ${b}--processes${x}  CPU, memory and ports.
  ${b}--port N${x}         what is holding this port, and which agent started it.   ${b}--ports${x}  every port agents hold open.
  ${b}--mcp${x}            MCP servers inside agent sessions, counted by name.   ${b}--disk${x}  space taken by agents' own files.
  ${b}--live${x}           the dashboard, refreshed every 3 seconds (q quits, space pauses).
  ${b}--sessions${x}       just the sessions table, no other sections.   ${b}--installed${x}  which coding agents are installed on this ${MACH} (nothing is run).
  ${b}--tree [NAME]${x}    every process each session started, as a tree (NAME like claude#2 shows one session).
  ${b}--why PID${x}        who started this process? Its chain up to the agent session, and whether it is an agent itself.
  ${b}--cleanup${x}        what could be closed, with the exact kill commands. It only prints them; it never runs them.

${b}SUMMARIES${x}
  ${b}--card${x}           a small boxed summary with a health score. Press s to share it: uploads only its numbers, gives a short link.
  ${b}--awards${x}         superlatives for your sessions (the heavyweight, the marathoner, the sleeper ...).
  ${b}--vibe${x}           how the ${MACH} feels, in one line.   ${b}--zoo${x}  every session as the animal it behaves like.
  ${b}--slow${x}           why the ${MACH} may feel slow right now, and how much of it the agents are to blame for.
  ${b}--compare A B${x}    what changed between two --json runs (before and after you closed something).
  ${b}--oneline${x}        one short status line, for a tmux or shell prompt status bar (fast).

${b}AUTOMATION${x}
  ${b}--check${x}          quiet; exit code 0 = nothing to do, 1 = worth a look, 2 = act on it. For scripts and cron.
  ${b}--notify${x}         with --check: also show a macOS notification when there is something to look at (the one thing it does besides printing).
  ${b}--limit-mem MB${x}   with --check (exit code 2) or --oneline (red mark): when agent sessions hold more than this much memory.
  ${b}--limit-cpu PCT${x}  ... when agents and their apps use more than PCT of one core.   ${b}--limit-sessions N${x}  ... more than N sessions.
  ${b}--prom${x}           Prometheus text format, for node_exporter's textfile collector.
  ${b}--json${x}           machine-readable output instead of the report.
  ${b}--completions SH${x} shell completions: bash or zsh (eval "\$(bash yare-doctor.sh --completions bash)").

${b}SHARE${x}
  ${b}--share${x}          add one line of counts (no paths, user names or commands) to paste in a reply.
  ${b}--redact${x}         hide folder names, branch names, helper names and leftover commands so the whole report can be pasted.
  ${b}--html${x}           the report as one self-contained web page (yare-doctor.sh --html > report.html), light and dark.
  ${b}--snippet${x} KIND   config to paste so the doctor runs on its own: launchd, systemd, cron, tmux, zsh or statusline. It prints; it installs nothing.
  ${b}--md${x}             plain text inside a code fence, ready for an issue, chat or post.   ${b}--ascii${x}  no special characters.
  ${b}--light${x}          darker colours for a light terminal background (or set YARE_DOCTOR_THEME=light).

${b}TRUST${x}
  ${b}--capture${x}        the process list with arguments trimmed, for a bug report. ${b}--from FILE${x} replays it on any machine.
  ${b}--rules${x}          every rule and threshold the tool uses: what counts as an agent, what makes a finding.
  ${b}--selftest${x}       does every part work on this ${MACH}? Detection fixtures and live checks, PASS or FAIL for each.
  ${b}--checksum${x}       this file's sha256, to compare with the one in the GitHub release notes.
  ${b}--no-color${x}       plain text (also automatic when piped, or when NO_COLOR is set).  ${b}--version${x}

${d}It never changes anything: nothing written, nothing stopped, no network (unless you press s to share a card). Read it first.${x}
EOF
}

KILL="kill"; if [ "$OS" = win ]; then KILL="powershell Stop-Process -Id"; fi; WINB=; HIST_DAYS=7; PORT_NO=
MODE=snapshot; PLAIN=0; FORCE_TABS=0; HTML=0; SNIP=; NOTIFY=0; WATCH_SECS=60; SHARE=0; JSON=0; INTERVAL=5; REDACT=0; WHY_PID=; COLOR=auto; TREE_LABEL=; COMPL_SHELL=; WANT_TREE=0; MD=0; ASCII=0; THEME=${YARE_DOCTOR_THEME:-dark}; FROM_FILE=; FIXTURE=0; CMP_A=; CMP_B=; LIMIT_MEM=0; LIMIT_CPU=0; LIMIT_SESS=0
while [ $# -gt 0 ]; do
  # plain words work like the options: yare-doctor watch 60, tree, why 1234, share redact, json ...
  case $1 in
    help) if [ "${2:-}" = all ]; then usage_all; else usage; fi; exit 0 ;;
    ui) set -- --tabs "${@:2}" ;;
    watch|live|tree|why|cleanup|share|redact|json|sessions|installed|check|card|awards|zoo|vibe|slow|compare|rules|selftest|version|license|capture|html|snippet|completions|prom|oneline|checksum|notify|plain|tabs|disk|ports|mcp|week|history|port|today|edits|worktrees|ping|processes) set -- "--$1" "${@:2}" ;;
  esac
  case $1 in
    --help-all|--all) usage_all; exit 0 ;;
    --plain) PLAIN=1 ;;
    --tabs) FORCE_TABS=1 ;;
    --watch) MODE=watch; if [[ ${2:-} =~ ^[0-9]+$ ]]; then WATCH_SECS=$2; shift; fi ;;
    --share) SHARE=1 ;;
    --json) JSON=1 ;;
    --selftest) MODE=selftest ;;
    --live) MODE=live ;;
    --oneline) MODE=oneline ;;
    --check) MODE=check ;;
    --card) MODE=card ;;
    --installed) MODE=installed ;;
    --notify) NOTIFY=1 ;;
    --html) HTML=1; COLOR=0; ASCII=0 ;;
    --snippet) MODE=snippet; SNIP=${2:-}; if [ $# -ge 2 ]; then shift; fi ;;
    --week) MODE=history; HIST_DAYS=7 ;;
    --history) MODE=history; if [[ ${2:-} =~ ^[0-9]{1,3}$ ]] && (( 10#$2 > 0 )); then HIST_DAYS=$((10#$2)); shift; else HIST_DAYS=30; fi ;;
    --today) MODE=today ;;
    --edits) MODE=edits; if [[ ${2:-} =~ ^[0-9]{1,3}$ ]] && (( 10#$2 > 0 )); then HIST_DAYS=$((10#$2)); shift; else HIST_DAYS=1; fi ;;
    --worktrees) MODE=worktrees ;;
    --ping) MODE=ping ;;
    --processes) MODE=processes ;;
    --disk) MODE=disk ;;
    --ports) MODE=ports ;;
    --port) MODE=port; if [[ ${2:-} =~ ^[0-9]{1,5}$ ]]; then PORT_NO=$((10#$2)); shift; else echo "port needs a number, for example: yare-doctor port 3000" >&2; exit 2; fi ;;
    --mcp) MODE=mcp ;;
    --sessions) MODE=sessions ;;
    --zoo) MODE=zoo ;;
    --slow) MODE=slow ;;
    --compare) MODE=compare; CMP_A=${2:-}; CMP_B=${3:-}; if [ ! -r "$CMP_A" ] || [ ! -r "$CMP_B" ]; then echo "--compare needs two files made by --json: --compare BEFORE.json AFTER.json" >&2; exit 2; fi; shift 2 ;;
    --capture) MODE=capture ;;
    --from) FROM_FILE=${2:-}; if [ -z "$FROM_FILE" ] || [ ! -r "$FROM_FILE" ]; then echo "--from needs a file made by --capture" >&2; exit 2; fi; FIXTURE=1; shift ;;
    --md|--markdown) MD=1; COLOR=0 ;;
    --ascii) ASCII=1 ;;
    --light) THEME=light ;;
    --awards) MODE=awards ;;
    --vibe) MODE=vibe ;;
    --cleanup) MODE=cleanup ;;
    --rules) MODE=rules ;;
    --prom) MODE=prom ;;
    --tree) MODE=tree; if [[ ${2:-} =~ ^[a-z][a-z0-9-]*#[0-9]+$ ]]; then TREE_LABEL=$2; shift; fi ;;
    --completions) MODE=completions; COMPL_SHELL=${2:-}; if [ $# -ge 2 ]; then shift; fi ;;
    --limit-mem) LIMIT_MEM=${2:-0}; shift ;;
    --limit-cpu) LIMIT_CPU=${2:-0}; shift ;;
    --limit-sessions) LIMIT_SESS=${2:-0}; shift ;;
    --redact) REDACT=1 ;;
    --checksum) MODE=checksum ;;
    --no-color|--no-colour) COLOR=0 ;;
    --color|--colour) COLOR=1 ;;
    --why) MODE=why; if [[ ${2:-} =~ ^[0-9]+$ ]]; then WHY_PID=$2; shift; else echo "--why needs a process id, for example: --why 1234" >&2; exit 2; fi ;;
    --version) echo "yare-doctor $VERSION"; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done
if (( JSON )); then case $MODE in today|edits|worktrees|ping|processes) echo "json does not work with $MODE" >&2; exit 2 ;; esac; fi
# plain `yare-doctor` in a terminal opens the tabbed screen; piped, with another view option, or with `plain`, it prints the report
if [ "$MODE" = snapshot ] && (( ! JSON && ! MD && ! HTML && ! SHARE )) && [ -t 0 ] && [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then
  if (( FORCE_TABS )); then MODE="tabs"
  elif (( ! PLAIN )) && [ -z "$FROM_FILE" ] && [ -z "${YARE_DOCTOR_PLAIN:-}" ]; then MODE="tabs"; fi
fi
if (( WATCH_SECS < 10 )); then WATCH_SECS=10; fi
if (( WATCH_SECS > 3600 )); then WATCH_SECS=3600; fi

if [ "$OS" = mac ]; then
  CPUS=$(sysctl -n hw.ncpu 2>/dev/null || echo "?")
  MEM_GB=$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 ))
else
  CPUS=$(nproc 2>/dev/null || echo "${NUMBER_OF_PROCESSORS:-?}")
  MEM_GB=$(awk '$1 == "MemTotal:" { printf "%.0f", $2 / 1048576 }' /proc/meminfo 2>/dev/null); MEM_GB=${MEM_GB:-0}   # rounded: Linux keeps a little for itself
  HZ=$(getconf CLK_TCK 2>/dev/null || echo 100)
fi
CORES=$CPUS; [[ $CORES =~ ^[0-9]+$ ]] || CORES=1
TAB=$'\t'

# One pass over the process list. Every process is placed in the tree of the agent that started it (its topmost agent
# ancestor), so one agent session = the agent plus everything below it. Prints tab-separated lines:
#   TOT allcpu allmemMB agentcpu agentmemMB nprocs unionCpu         whole machine vs. everything inside agent sessions
#   AGENT name count cpu% memMB                            agent processes by name
#   SESS label rootpid age procs cpu% memMB cpuminutes idlecount idleMB builds forgotten stopped nestedagents host lastSpawnSecs spawnsLastMinute lastSpawnText   one line per agent session
#   RUN pid owner cpu% age name        a process inside a session at 70%+ CPU for 10+ minutes (possible runaway)
#   STUCK pid owner state name         suspended (stopped) or zombie process inside a session
#   MEM pid owner memMB name           processes holding 300 MB or more, with the owner
#   HOSTAPP name pid cpu% memMB procs sessions sessionCpu%   the app (and all its windows and helpers) that sessions run in
#   BLIST pid owner cpu% ageSecs age name   every build or test process, with the agent session that started it (- = yours)
#   GRP name count memMB cpu% inSessions   a program running 2+ times and 200+ MB in total (all processes, grouped by name)
#   DETACH pid cpu% name starter       a busy process with no agent or app above it (its starter already exited)
#   HUNG pid owner age name            a compiler or linker running 15+ minutes at almost no CPU
#   TOP pid owner cpu% memMB name                          processes using CPU, with the agent session that owns them
#   BUILD agent|own count cpu%                             builds and tests, by whether an agent started them
#   DUP signature count memMB sessions                     the same helper started 3+ times inside agent sessions
#   LEFT pid cpu% memMB elapsed command cputime            helpers with no parent that look left over from ended sessions, and what they started
#   MAP pid owner                                          processes owned by a session or left over (to match ports)
#   WAIT pid owner age name                                a process in a session that is probably waiting for a person to answer
#   MCPS label count memMB                                 MCP servers a session started
#   NOW label pid cpu% age name                            the busiest process a session is running right now
#   UNK name pid age                                       a process that looks like a coding agent we do not recognise
#   SVC agent pid age memMB                                an agent running as a background service (hermes gateway, a daemon): listed, not a session
real_procs() { ps -axww -o pid=,ppid=,stat=,pcpu=,rss=,etime=,time=,command= 2>/dev/null; }
procs() { if [ -n "$FROM_FILE" ]; then cat "$FROM_FILE"; else real_procs; fi; }
# How a build or test is recognised from its command line. Shared by the live scan and by the history.
BUILDLIB='
  function base(s,   n, a) { n = split(s, a, "/"); return a[n] }
  function stripext(s) { sub(/\.(js|mjs|cjs|ts|py|rb|jar|exe)$/, "", s); return s }
  function isinterp(b) { return b ~ /^(node|nodejs|bun|deno|python|python2|python3|python[0-9]+\.[0-9]+|ruby|uv|uvx|npx|bunx|pnpm|pnpx|yarn|tsx|ts-node|java|perl)$/ }
  # the executable of a command line: the first word, or the file inside an app bundle (bundle names can contain spaces)
  function exe0(low,   i, r, t) {
    i = index(low, ".app/contents/")
    if (i && substr(low, i + 14, 6) != "macos/") { r = substr(low, i + 14); split(r, t, " "); return t[1] }
    split(low, t, " "); return t[1]
  }
  function progname(low,   t, n, i, b) {
    n = split(low, t, " "); b = base(exe0(low))
    if (!isinterp(b)) return b
    for (i = 2; i <= n; i++) {
      if (t[i] == "-m" && (i + 1) <= n) return stripext(base(t[i + 1]))
      if (substr(t[i], 1, 1) != "-") return stripext(base(t[i]))
    }
    return b
  }
  # 1 = a build or test, 2 = something that runs one (npm test): counted only when what it runs is not recognised itself
  function isbuild(low,   b, watch, w, rest) {
    b = progname(low)
    watch = (low ~ / (dev|serve|start|--watch|--watchall|-w|--serve|--hot)( |$)/)
    split(low, w, " "); rest = substr(low, length(w[1]) + 2); w[1] = base(w[1])
    if (w[1] == "node" && base(w[2]) ~ /^(npm|npm-cli\.js|pnpm|pnpm\.cjs|yarn|yarn\.js)$/) { rest = substr(rest, length(w[2]) + 2); w[1] = "npm" }
    if (w[1] ~ /^(npm|pnpm|yarn|bun|deno)$/ && rest ~ /^((run|run-script|task) )?(test|build|typecheck|type-check|lint|check)([:.][a-z0-9:._-]*)?( |$)/) return watch ? 0 : 2
    if (w[1] ~ /^(uv|poetry|pipenv)$/ && rest ~ /^run [a-z]/) return isbuild(substr(rest, 5)) ? 2 : 0
    if (w[1] == "xcrun") return isbuild(rest) ? 2 : 0
    if (w[1] == "docker") return (rest ~ /^((buildx|compose) )?build( |$)/) ? 1 : 0
    if (w[1] == "swift" || w[1] == "dotnet" || w[1] == "zig" || w[1] == "bazel" || w[1] == "bazelisk" || w[1] == "mix") return (rest ~ /^(build|test|publish|compile)( |$)/ && !watch) ? 1 : 0
    if (b ~ /^(ctest|rspec|phpunit|eslint|mypy|javac|kotlinc|gotestsum|tox|nox)$/) return watch ? 0 : 1
    if (b ~ /^(clang|clang\+\+|cc1|swiftc|swift-frontend|swift-build|rustc|xcodebuild|make|ninja|ld|gcc|g\+\+|cmake)$/) return 1
    if (b ~ /^(tsc|webpack|esbuild|vite|rollup|parcel|turbo|next)$/) { if (b == "next" || b == "vite") return (low ~ / build( |$)/) ? 1 : 0; return watch ? 0 : 1 }
    if (b == "cargo") return (low ~ / (build|test|check|clippy|bench|doc|install)( |$)/) ? 1 : 0
    if (b == "gradle" || b == "gradlew" || b == "mvn") return watch ? 0 : 1
    if (b ~ /^(xctest|swift-test|swiftpm-testing-helper|pytest|py\.test|jest|vitest|mocha|playwright|cypress)$/) return watch ? 0 : 1
    if (b == "go") return (low ~ / (build|test|vet|install)( |$)/) ? 1 : 0
    return 0
  }
'
# ---- the coding agents this script knows ----
# To add one: put "program=name" in AGENT_BINS, and the npm package it ships in (if any) in AGENT_PKGS.
#   AGENT_BINS   the program itself is called this, whatever starts it
#   AGENT_BINJS  the name also belongs to something else (coder, snow, Windows' own cmd), so it counts only as a file in a
#                bin folder that node (n) or python (p) runs
#   AGENT_PKGS   a package folder in the path of the script that node or bun runs
#   AGENT_ONLY   counts only with one of these subcommands, because the program does other things too
AGENT_BINS="claude=claude codex=codex gemini=gemini opencode=opencode aider=aider cursor-agent=cursor-agent amp=amp goose=goose crush=crush droid=droid qwen=qwen kiro-cli=kiro-cli copilot=copilot hermes=hermes auggie=auggie cline=cline plandex=plandex openhands=openhands kimi=kimi devin=devin kilo=kilo cn=continue grok=grok junie=junie jules=jules agy=antigravity"
AGENT_BINS="$AGENT_BINS pi=pi omp=oh-my-pi vibe=mistral-vibe rovodev=rovo-dev atlassian_cli_rovodev=rovo-dev acli=rovo-dev q=amazon-q qchat=amazon-q oz=warp-oz qodercli=qoder codebuddy=codebuddy iflow=iflow letta=letta forge=forge mimo=mimo codewhale=codewhale reasonix=reasonix vtcode=vtcode freebuff=freebuff codebuff=codebuff nanocoder=nanocoder kode=kode commandcode=command-code autohand=autohand deepagents=deepagents dcode=deepagents neovate=neovate dirac=dirac tura=tura qodo=qodo gsd=gsd octofriend=octofriend trae-cli=trae cody=cody gptme=gptme ra-aid=ra-aid fast-agent=fast-agent mini-swe-agent=mini-swe-agent strix=strix"
AGENT_BINS="$AGENT_BINS openclaw=openclaw nanobot=nanobot zeroclaw=zeroclaw picoclaw=picoclaw"
AGENT_ALIAS="claude-code=claude claude-agent-acp=claude claude-code-acp=claude codex-cli=codex codex-acp=codex gemini-cli=gemini qwen-code=qwen kiro=kiro-cli kilocode=kilo antigravity-cli=antigravity kimi-cli=kimi kimi-code=kimi pi-acp=pi qchat-cli=amazon-q cbc=codebuddy codebuddy-code=codebuddy codew=codewhale deepseek-tui=codewhale kode-acp=kode cmdc=command-code command-code=command-code autohand-code=autohand deepagents-cli=deepagents deepagents-code=deepagents gsd-cli=gsd gptme-acp=gptme openhands-acp=openhands fast-agent-acp=fast-agent openclaw-tui=openclaw-tui openclaw-agent=openclaw-tui openclaw-gateway=openclaw-gateway clawdbot=openclaw moltbot=openclaw"
AGENT_BINJS="coder=every-code:n cmd=command-code:n duo=gitlab-duo:n snow=snow-ai:n nova=nova:n blackbox=blackbox:n qoder=qoder:n kd=kode:n kwa=kode:n octo=octofriend:n mini=mini-swe-agent:p interpreter=open-interpreter:p"
AGENT_PKGS="@oh-my-pi/pi-coding-agent=oh-my-pi @earendil-works/pi-coding-agent=pi @mariozechner/pi-coding-agent=pi pi-acp=pi @ampcode/cli=amp @moonshot-ai/kimi-code=kimi @factory/cli=droid @xai-official/grok=grok @vibe-kit/grok-cli=grok @jetbrains/junie=junie @jetbrains/junie-cli=junie @google/jules=jules @letta-ai/letta-code=letta @nanocollective/nanocoder=nanocoder forgecode=forge @antinomyhq/forge=forge @just-every/code=every-code command-code=command-code @shareai-lab/kode=kode @blackbox_ai/blackbox-cli=blackbox deepagents-cli=deepagents @neovate/code=neovate snow-ai=snow-ai @gitlab/duo-cli=gitlab-duo dirac-cli=dirac @compass-ai/nova=nova @tencent-ai/codebuddy-code=codebuddy @iflow-ai/iflow-cli=iflow @qoder-ai/qodercli=qoder codebuff=codebuff freebuff=freebuff @mimo-ai/cli=mimo reasonix=reasonix codewhale=codewhale tura-ai=tura vtcode=vtcode @qodo/command=qodo autohand-cli=autohand gsd-pi=gsd @opengsd/gsd-pi=gsd octofriend=octofriend @sourcegraph/cody=cody openclaw=openclaw @agentclientprotocol/claude-agent-acp=claude @zed-industries/claude-agent-acp=claude @zed-industries/claude-code-acp=claude @zed-industries/codex-acp=codex cline=cline"
AGENT_ONLY="goose=session,run,web,acp amazon-q=chat warp-oz=agent rovo-dev=run,serve,acp,rovodev openclaw=tui,agent,chat,terminal,acp nanobot=agent zeroclaw=agent picoclaw=agent cody=chat"
# every name above once, for the lists people see
agent_labels() { printf '%s\n' $AGENT_BINS $AGENT_BINJS | sed 's/^[^=]*=//; s/:.*//' | awk '!s[$0]++'; }
SAMPLE_GAP=0.7; INSTANT=1
if [ -n "$FROM_FILE" ]; then INSTANT=0; fi   # a saved list has no second sample: use the CPU figures in it
now() { if [ -n "${EPOCHREALTIME:-}" ]; then echo "${EPOCHREALTIME/,/.}"; return; fi; perl -MTime::HiRes=time -e 'printf "%.3f", time' 2>/dev/null || date +%s; }
# CPU is measured, not read from ps: ps %cpu on macOS is an average that lags (a process that just got busy still shows
# a few percent). Two snapshots of every process's cumulative CPU time, SAMPLE_GAP seconds apart, give the real current load.
first_snapshot() { ps -axo pid=,time= 2>/dev/null; }
scan() {
  local first="" t0="" t1="" dt=0 second="" self=$$
  if [ "$OS" = win ]; then self=$(cat "/proc/$$/winpid" 2>/dev/null || echo 0); fi
  if [ -n "$FROM_FILE" ]; then self=0; fi   # in a saved list, the process with our number is somebody else
  if (( INSTANT )); then first=$(first_snapshot); if [ -n "$first" ]; then t0=$(now); sleep "$SAMPLE_GAP"; fi; fi
  t1=$(now); second=$(procs)
  if (( INSTANT )) && [ -n "$first" ]; then dt=$(awk -v a="$t0" -v b="$t1" -v g="$SAMPLE_GAP" 'BEGIN { d = b - a; if (d < 0.3) d = g; printf "%.3f", d }')
  elif (( INSTANT )); then dt=$(echo "$second" | awk '$1 == "@dt" { print $2; exit }'); fi   # Windows takes both readings itself
  { if [ -n "$first" ]; then printf '%s\n' "$first" | awk '{ print "T0 " $1 " " $2 }'; fi; printf '%s\n' "$second"; } | awk -v EXTRA="$(printf ',%s,' "${YARE_DOCTOR_AGENTS:-}" | tr 'A-Z ' 'a-z,' | tr -cd 'a-z0-9._,-' | tr -s ',')" -v dt="${dt:-0}" -v SELF="$self" -v OS="$OS" -v TREE="${WANT_TREE:-0}" -v ABIN="$AGENT_BINS $AGENT_ALIAS" -v ABINJS="$AGENT_BINJS" -v APKG="$AGENT_PKGS" -v AONLY="$AGENT_ONLY" "$BUILDLIB"'
  function pairs(s, arr,   m, x, i, j) { m = split(s, x, " "); for (i = 1; i <= m; i++) { j = index(x[i], "="); arr[substr(x[i], 1, j - 1)] = substr(x[i], j + 1) } }
  BEGIN { OLDER = "^(claude|codex|gemini|opencode|aider|cursor-agent|amp|goose|crush|droid|qwen|kiro-cli|copilot|hermes|auggie|cline|plandex|openhands|kimi|devin|kilo|grok|junie|jules|antigravity)$"; pairs(ABIN, ABN); pairs(ABINJS, ABJ); pairs(APKG, APK); pairs(AONLY, AON) }
  function etsecs(t,   d, x, p, n) {
    d = 0
    if (index(t, "-")) { split(t, x, "-"); d = x[1]; t = x[2] }
    n = split(t, p, ":")
    if (n == 3) return d*86400 + p[1]*3600 + p[2]*60 + p[3]
    if (n == 2) return d*86400 + p[1]*60 + p[2]
    return d*86400 + p[1]
  }
  function cpusecs(t,   p, n) {
    n = split(t, p, ":")
    if (n == 3) return p[1]*3600 + p[2]*60 + p[3]
    if (n == 2) return p[1]*60 + p[2]
    return p[1] + 0
  }
  function ago(v) { if (v < 0) return "-"; if (v < 5) return "now"; if (v < 60) return sprintf("%ds ago", v); if (v < 3600) return sprintf("%dm ago", v / 60); return sprintf("%dh ago", v / 3600) }
  function human(s,   d, h, m) {
    d = int(s / 86400); h = int((s % 86400) / 3600); m = int((s % 3600) / 60)
    if (d > 0) return d "d " h "h"
    if (h > 0) return h "h " m "m"
    return m "m"
  }
  # ---- which processes are coding agents ----
  # An agent is recognised by its program name, or, for tools that run on an interpreter (node, python, bun, uv ...), by the
  # script it runs. Desktop apps (their Contents/MacOS binary) are hosts, not agents. Subcommands that are not a working
  # session (--version, login, mcp, update ...) are ignored. See --rules for the full list.
  function canon(b) {
    if (EXTRA != "" && index(EXTRA, "," b ",")) return b
    return (b in ABN) ? ABN[b] : ""
  }
  function pkgagent(low,   p) {
    if (low ~ /@anthropic-ai\/claude-(code|agent-sdk)|\/claude-code\//) return "claude"
    if (low ~ /@openai\/codex|\/codex\/bin\//) return "codex"
    if (low ~ /@google\/gemini-cli/) return "gemini"
    if (low ~ /@github\/copilot/) return "copilot"
    if (low ~ /@sourcegraph\/amp/) return "amp"
    if (low ~ /@qwen-code\/qwen-code/) return "qwen"
    if (low ~ /@augmentcode\/auggie/) return "auggie"
    if (low ~ /opencode-ai/) return "opencode"
    if (low ~ /@charmland\/crush/) return "crush"
    if (low ~ /@continuedev\/cli|node_modules\/\.bin\/cn( |$)|\/\.continue\//) return "continue"
    if (low ~ /@kilocode\/cli/) return "kilo"
    if (low ~ /\.hermes\/hermes-agent|hermes_cli/) return "hermes"
    # a scoped package can sit anywhere; a plain name must be in node_modules (or be the package npx was given), because a
    # project folder can have the same name
    for (p in APK) if (low == p || index(low, "/node_modules/" p "/") || (substr(p, 1, 1) == "@" && index("/" low "/", "/" p "/"))) return APK[p]
    return ""
  }
  # agents started by their full install path (argv[0] is a version folder or an install directory, not the word "claude")
  function exeagent(e) {
    if (e ~ /\/claude\/versions\/[0-9]/) return "claude"
    if (e ~ /\/cursor-agent\/versions\//) return "cursor-agent"
    if (e ~ /\/\.opencode\/bin\//) return "opencode"
    if (e ~ /\/antigravity-cli\/[^\/]+\/antigravity$/) return "antigravity"   # what Homebrew installs
    if (e ~ /\/octofriend-[^\/]+\/octo$/) return "octofriend"
    if (e ~ /\/\.hermes\/hermes-agent\//) return "hermes"
    return ""
  }
  function daemonargs(low) { return (low ~ / --managed-daemon( |$)| --service( |$)| app-server daemon | daemon pid-update-loop|--daemonize| --chrome-native-host( |$)|chrome-extension:\/\/|moz-extension:\/\//) }
  # An agent started as a background service (a gateway, a daemon, a cron runner) waits for messages or jobs: it is not a working
  # session. agentname() returns "" for it and leaves the agent name in SVCNAME so the report can list it as a service.
  function svcmark(a) { SVCNAME = a; return "" }
  function servicecmd(w) { return (w ~ /^(gateway|daemon|cron|supervisor|relay|hub-daemon)$/) }
  function nonsession(w) { return (w ~ /^(--version|-v|-version|version|--help|-h|help|login|logout|update|upgrade|doctor|config|completion|install|uninstall|setup-token|migrate-installer|auth|plugin|plugins|mcp)$/) }
  # The program an interpreter runs: the script after the interpreter own flags (node --import x script.js), the module after -m
  # (python -m aider), or the package after a runner flags and subcommands (npx -y pkg, uv tool run x, bun run x). Anything after
  # that is the program own arguments (node server.js --name claude is not a Claude session). Returns its word number, or 0.
  function interptarget(t, n, b,   i, w, runner, hops) {
    runner = (b ~ /^(npx|bunx|pnpx|uvx|uv|pnpm|yarn|bun|deno)$/)
    for (i = 2; i <= n && hops < 6; i++) {
      w = t[i]
      if (w == "-m" && !runner) return (i < n) ? i + 1 : 0
      if (w ~ /^(-e|--eval|-c|--print)$/ || (w == "-p" && !runner)) return 0
      if (substr(w, 1, 1) == "-") {
        if (index(w, "=") == 0 && w ~ /^(-r|--require|--import|--loader|--experimental-loader|--conditions|-C|-W|-X|--from|--with|--with-requirements|-p|--package|--python|--registry|--cwd|--prefix|-w|--workspace|--env-file)$/) i++
        continue
      }
      if (runner && w ~ /^(run|exec|x|dlx|tool)$/) { hops++; continue }
      return i
    }
    return 0
  }
  function agentname(low,   t, n, b, a, i, k, w, tok, rest, bp) {
    # Some agents run from a bundle of their own (an .app with the same name as the program) inside a versioned folder:
    #   .../Application Support/Claude/claude-code/2.1.317/<hash>/claude.app/Contents/MacOS/claude   (the Claude desktop app runs this)
    #   ~/.local/share/junie/versions/3110.7/Applications/junie.app/Contents/MacOS/junie
    # These are the agent itself, not a desktop app. (The paths can contain spaces, so the line is not split on spaces here.)
    i = index(low, ".app/contents/macos/")
    if (i && (low ~ /\/versions\// || low ~ /\/claude-code\/[0-9]/)) {
      rest = substr(low, i + 20); split(rest, t, " "); tok = t[1]
      n = split(substr(low, 1, i - 1), bp, "/")
      if (canon(tok) != "" && bp[n] == tok) {
        rest = substr(rest, length(tok) + 2); split(rest, t, " ")
        if (daemonargs(low)) return svcmark(canon(tok))
        if (nonsession(t[1])) return ""
        return canon(tok)
      }
    }
    if (index(low, ".app/contents/macos/")) return ""
    n = split(low, t, " "); b = base(exe0(low)); a = ""
    if (isinterp(b)) {
      k = interptarget(t, n, b)
      if (k == 0) {   # inline code (python -c) that loads the Hermes agent: its gateway and cron runners are services
        if (low ~ /\.hermes\/hermes-agent/) { if (low ~ / (gateway|cron)( |$)|--external-supervisor|--run-module hermes_cli\.stderr_timestamp/) return svcmark("hermes"); return "hermes" }
        return ""
      }
      tok = t[k]; sub(/@[^\/@]*$/, "", tok)
      if (t[k - 1] == "-m") sub(/\..*/, "", tok)
      a = canon(stripext(base(tok)))
      # a script of your own can share a short name (python pi.py), so with an ending it has to be a file in a bin folder
      if (a != "" && a !~ OLDER && stripext(base(tok)) != base(tok) && tok !~ /\/bin\//) a = ""
      if (a == "") a = pkgagent(tok)
      if (a == "" && tok ~ /\/bin\/[^\/]+$/ && (stripext(base(tok)) in ABJ)) {
        split(ABJ[stripext(base(tok))], bp, ":")
        if ((bp[2] == "p") == (b ~ /^(python|uv)/)) a = bp[1]
      }
    } else { a = canon(stripext(b)); k = 1; if (a == "") a = exeagent(exe0(low)) }
    # what the Antigravity app talks to: agy --hub now, language_server in older versions (Windsurf has one of those too)
    if (a == "" && b ~ /^language_server/ && low ~ / --app_data_dir[ =]antigravity/) a = "antigravity"
    if (a == "" && b == "agent" && low ~ /\/cursor-agent\/versions\//) a = "cursor-agent"   # the newer name of the Cursor CLI
    if (a == "" && low ~ /^snow cli - /) a = "snow-ai"   # it renames itself
    if (a == "" && low ~ /^nanobot-(agent|gateway)( |$)/) return (low ~ /^nanobot-agent/) ? "nanobot" : svcmark("nanobot")
    if (a == "" && low ~ /\/nanoclaw\/dist\/index\.js/) return svcmark("nanoclaw")
    if (a == "") return ""
    if (a == "openclaw-gateway") return svcmark("openclaw")
    if (a == "openclaw-tui") return "openclaw"
    if (daemonargs(low)) return svcmark(a)
    w = t[k + 1]
    if (nonsession(w)) return ""
    if (servicecmd(w)) return svcmark(a)
    if (a == "antigravity" && w ~ /^(changelog|models|agents|agentview|usage|conversations)$/) return ""
    if (a == "antigravity" && w ~ /^(server|remote-control)$/) return svcmark(a)
    if (a == "letta" && w == "server") return svcmark(a)
    if (a == "forge" && w != "" && substr(w, 1, 1) != "-" && b == "forge") return ""   # Foundry has a forge too: it always gets a subcommand
    if (b == "acli" && w != "rovodev") return ""
    if (a in AON && b !~ /^atlassian_cli/ && index("," AON[a] ",", "," w ",") == 0) return ""
    if (a == "hermes" && low !~ /hermes-agent|\.hermes\/|hermes_cli/) return ""
    return a
  }
  # the program a command line runs: the script for an interpreter (node .../tsc, python -m pytest), otherwise the file name
  # the name people know a program by: "jest" for node .../jest/bin/jest.js, "next" for node .../next/dist/bin/index.js, "npm test"
  function niceprog(cmd, low,   b, t, n, i, j, p, m) {
    b = base(exe0(low)); if (!isinterp(b) && b != "npm") return appname(cmd)
    if (b ~ /^(npm|pnpm|yarn|bun|deno|uv|npx|bunx|uvx|pnpx)$/) return short(cmd)
    b = progname(low); if (b !~ /^(index|cli|main|server|start|run|app|bin|__main__)$/) return b
    n = split(low, t, " ")
    for (i = 2; i <= n; i++) if (stripext(base(t[i])) == b) { m = split(t[i], p, "/"); for (j = m - 1; j > 0; j--) if (p[j] != "" && p[j] !~ /^(dist|build|src|bin|lib|out|cjs|esm|node_modules|\\.bin)$/) return p[j]; break }
    return b
  }
  function mcpname(low,   t, n, i, j, p, m, x) { # the package an MCP server comes from, out of its command line
    n = split(low, t, " ")
    for (i = 1; i <= n; i++) {
      if (t[i] !~ /mcp|modelcontextprotocol/ || t[i] ~ /^-/) continue
      m = split(t[i], p, "/")
      for (j = m; j > 0; j--) { x = stripext(p[j]); sub(/@[^@]*$/, "", x); if (x ~ /mcp/) return x; if (p[j] ~ /modelcontextprotocol/ && j < m) { x = p[j + 1]; sub(/@.*/, "", x); return x } }
    }
    return progname(low)
  }
  function short(c,   i, t, k, n, r) {
    i = index(c, ".app/Contents/MacOS/"); if (i) return appname(c)
    n = split(c, t, " "); r = base(t[1])
    for (k = 2; k <= n && k <= 3; k++) r = r " " ((t[k] ~ /\//) ? base(t[k]) : substr(t[k], 1, 26))
    return substr(r, 1, 58)
  }
  function appname(cmd,   i, s, t) {
    i = index(cmd, ".app/Contents/MacOS/")
    if (i) { s = substr(cmd, i + 20); sub(/ -.*/, "", s); return substr(s, 1, 44) }
    split(cmd, t, " "); return substr(base(t[1]), 1, 44)
  }
  # the program a process is: the bundle name for the main binary of an app, otherwise the file name
  function exelabel(cmd,   i, s, t) {
    i = index(cmd, ".app/Contents/MacOS/")
    if (i) { s = substr(cmd, 1, i - 1); sub(/.*\//, "", s); return s }
    split(cmd, t, " "); return base(t[1])
  }
  function hostcanon(nm,   l) {
    l = tolower(nm)
    if (l ~ /^iterm/) return "iTerm"
    if (l == "terminal") return "Terminal"
    if (l == "ghostty" || l == "warp" || l == "alacritty" || l == "kitty" || l == "wezterm" || l == "hyper" || l == "tabby" || l == "rio" || l == "zed" || l == "cursor" || l == "windsurf" || l == "xcode" || l == "conductor" || l == "antigravity") return toupper(substr(nm, 1, 1)) substr(nm, 2)
    if (l ~ /^(visual studio code|vscodium|vs code)/ || l == "code" || l ~ /^code - /) return "VS Code"
    if (l ~ /^codex/) return "Codex"
    if (l ~ /^claude/) return "Claude"
    if (l ~ /^t3 code/) return "T3 Code"
    if (l ~ /^(intellij|idea|pycharm|webstorm|clion|goland|rider|phpstorm|rubymine|datagrip|android studio|studio|fleet|appcode|rustrover|aqua|dataspell|writerside)/) return "JetBrains"
    return nm
  }
  # Terminals and editors that are not a macOS bundle: the program name says which app it is
  function apphost(l) {
    if (l ~ /^(gnome-terminal-server|gnome-terminal-|ptyxis|ptyxis-agent|kgx|konsole|xterm|foot|footserver|tilix|terminator|xfce4-terminal|st|urxvt|alacritty|kitty|ghostty|wezterm-gui|rio|warp|warp-terminal|mintty)$/) { sub(/^gnome-terminal.*/, "Terminal", l); sub(/^ptyxis.*/, "Ptyxis", l); sub(/-(gui|terminal)$/, "", l); return toupper(substr(l, 1, 1)) substr(l, 2) }
    if (l == "windowsterminal") return "Terminal"
    if (l ~ /^(code|code-insiders|codium|cursor|windsurf|zed|zed-editor|conductor|antigravity)$/) return hostcanon(l == "codium" ? "vscodium" : (l == "code-insiders") ? "code" : (l == "zed-editor") ? "zed" : l)
    if (l ~ /^(idea|idea64|pycharm|pycharm64|webstorm|webstorm64|clion|clion64|goland|goland64|rider|rider64|phpstorm|phpstorm64|rubymine|rubymine64|rustrover|rustrover64|studio|studio64)$/) return "JetBrains"
    return ""
  }
  function hostof(pid,   q, s, e, l) {
    q = P[pid]
    for (s = 0; s < 40 && q != "" && q > 1; s++) {
      if (!(q in n)) break
      e = exelabel(CMD[q]); l = tolower(e); sub(/:$/, "", l)
      if (l ~ /^(tmux|screen|zellij)$/) return l
      if (l == "sshd" || l == "sshd-session") return "ssh"
      if (index(CMD[q], ".app/Contents/MacOS/") && l !~ /helper|renderer|gpu|plugin/) return hostcanon(e)
      if (OS != "mac" && apphost(l) != "") return apphost(l)
      q = P[q]
    }
    if (P[pid] == 1) return "background"
    return "-"
  }
  function sig(low,   t, b, k) {
    split(low, t, " "); b = base(t[1])
    if (b ~ /^(node|python|python3|bun|deno|npx|uvx|uv|ruby|java)$/) {
      for (k = 2; (k in t) && k < 8; k++) if (substr(t[k], 1, 1) != "-") return b " " substr(base(t[k]), 1, 30)
    }
    return b
  }
  $1 == "T0" { t0[$2] = cpusecs($3); next }
  $1 ~ /^@[a-z]+$/ { printf "SYS\t%s\t%s\n", substr($1, 2), substr($0, length($1) + 2); next }
  NF < 8 { next }
  {
    cmd = ""
    for (i = 8; i <= NF; i++) cmd = cmd (i > 8 ? " " : "") $i
    # python.org and Homebrew run Python from an app bundle; it is still plain Python, not a desktop app
    i = index(cmd, "/Python.app/Contents/MacOS/Python"); if (i && !index(substr(cmd, 1, i), " ")) cmd = substr(cmd, 1, i) "python" substr(cmd, i + 33)
    low = tolower(cmd)
    split(low, ft, " "); fb = base(ft[1])
    pid = $1; P[pid] = $2; ST[pid] = $3; PC[pid] = $4 + 0; R[pid] = $5;
    tsec = cpusecs($7)
    if (dt > 0) {
      if (pid in t0) cc = (tsec - t0[pid]) / dt * 100
      else { a0 = etsecs($6); el = (a0 > 0 && a0 < dt) ? a0 : dt; cc = tsec / el * 100 }
      if (cc < 0) cc = 0
    } else cc = $4 + 0
    C[pid] = cc; E[pid] = $6; T[pid] = $7; CMD[pid] = cmd; LOW[pid] = low
    n[pid] = 1
    if (low ~ /--type=(renderer|gpu-process|utility|zygote|crashpad-handler|broker|ppapi)/ || (index(cmd, ".app/Contents/MacOS/") && exelabel(cmd) ~ /[Hh]elper/)) HELP[pid] = 1
  }
  END {
    # this script and the tools it runs are not part of the picture: drop every process below our own shell
    for (pid in n) { q = pid; for (s = 0; s < 40 && q != "" && q > 1; s++) { if (q == SELF) { drop[pid] = 1; break } q = P[q] } }
    for (pid in drop) delete n[pid]
    for (pid in n) {
      if (pid in HELP) continue
      SVCNAME = ""; a = agentname(LOW[pid])
      if (a != "") { AG[pid] = a; ac[a]++; acpu[a] += C[pid]; amem[a] += R[pid] / 1024 }
      else if (SVCNAME != "") SV[pid] = SVCNAME
    }
    for (pid in SV) { q = pid; for (s = 0; s < 40 && (P[q] in SV); s++) q = P[q]; svmem[q] += R[pid] / 1024 }
    for (pid in SV) if (!(P[pid] in SV) && etsecs(E[pid]) >= 120) printf "SVC\t%s\t%s\t%s\t%d\n", SV[pid], pid, human(etsecs(E[pid])), svmem[pid]
    for (a in ac) printf "AGENT\t%s\t%d\t%.1f\t%d\n", a, ac[a], acpu[a], amem[a]

    # topmost agent above (or at) each process = the session it belongs to
    nroots = 0
    for (pid in n) {
      root = ""; q = pid
      for (s = 0; s < 40 && q != "" && q > 1; s++) { if (q in AG) root = q; q = P[q] }
      ROOT[pid] = root
      if (root == pid) roots[++nroots] = pid + 0
    }
    for (pid in n) if ((pid in AG) && ROOT[pid] != "" && ROOT[pid] != pid && P[pid] != ROOT[pid]) nest[ROOT[pid]]++
    # oldest session first, so labels stay put when process ids wrap around or new sessions start
    for (i = 1; i <= nroots; i++) rage[roots[i]] = etsecs(E[roots[i]])
    for (i = 2; i <= nroots; i++) { v = roots[i]; j = i - 1; while (j > 0 && (rage[roots[j]] < rage[v] || (rage[roots[j]] == rage[v] && roots[j] > v))) { roots[j + 1] = roots[j]; j-- } roots[j + 1] = v }
    for (i = 1; i <= nroots; i++) { r = roots[i]; cnt[AG[r]]++; LABEL[r] = AG[r] "#" cnt[AG[r]] }

    for (pid in n) {
      r = ROOT[pid]
      if (r == "" || pid == r || (pid in HELP) || C[pid] < 3) continue
      split(LOW[pid], nt, " "); if (base(nt[1]) ~ /^(sh|bash|zsh|fish|dash|-bash|-zsh|sleep|env|caffeinate|login)$/) continue
      if (!(r in nowc) || C[pid] > nowc[r]) { nowc[r] = C[pid]; nowp[r] = pid }
    }
    for (r in nowp) printf "NOW\t%s\t%s\t%.1f\t%s\t%s\n", LABEL[r], nowp[r], nowc[r], human(etsecs(E[nowp[r]])), appname(CMD[nowp[r]])
    # waiting for a person: a password, keychain or login prompt an agent cannot answer
    for (pid in n) {
      r = ROOT[pid]
      if (r == "" || pid == r || (pid in HELP) || C[pid] >= 1) continue
      pw = progname(LOW[pid]); wage = etsecs(E[pid])
      if ((pw ~ /^(sudo|security|pinentry|pinentry-mac|git-credential-osxkeychain|git-credential-manager|ssh-askpass|passwd|su)$/ && wage > 60) || (LOW[pid] ~ /(gh auth login|npm login|npm adduser|aws sso login|gcloud auth login|vercel login|firebase login|op signin)/ && wage > 60) || (pw == "osascript" && wage > 180))
        printf "WAIT\t%s\t%s\t%s\t%s\n", pid, LABEL[r], human(wage), appname(CMD[pid])
    }
    # MCP servers: tool servers an agent starts for itself (one chain, such as npm exec -> node, counts once)
    for (pid in n) {
      r = ROOT[pid]; low = LOW[pid]
      if (r == "" || pid == r || (pid in HELP)) continue
      if (low ~ /(^|[ \/@._-])mcp([ \/@._-]|$)|modelcontextprotocol|playwright-mcp/ && agentname(low) == "" && progname(low) !~ /^-?(sh|bash|zsh|fish|dash|env|npm|npx)$/) MCPP[pid] = 1
    }
    if (TREE + 0) for (pid in MCPP) printf "MCPX\t%s\t%s\t%s\t%d\t%s\n", pid, P[pid], LABEL[ROOT[pid]], R[pid] / 1024, mcpname(LOW[pid])
    # agents we do not recognise: a process outside every session that starts MCP servers (found by walking up from the server past
    # shells and npm), or that runs with an agent-style flag. They are listed so they can be added (YARE_DOCTOR_AGENTS) or reported.
    for (pid in n) {
      if (ROOT[pid] != "" || (pid in HELP) || (pid in SV)) continue
      low = LOW[pid]
      if (low ~ /--output-format[ =]stream-json|--dangerously-skip-permissions|--mcp-config|--allowedtools|--(experimental-)?acp( |$)|^[^ ]+ acp( |$)|^[^ ]+-acp( |$)/) { SVCNAME = ""; if (agentname(low) == "" && SVCNAME == "") UNK[pid] = 1; continue }
      if (!(low ~ /(^|[ \/@._-])mcp([ \/@._-]|$)|modelcontextprotocol|playwright-mcp/)) continue
      q = P[pid]
      for (s = 0; s < 12 && (q in n); s++) {
        lq = LOW[q]; b = progname(lq)
        if (index(CMD[q], ".app/Contents/MacOS/") || b ~ /^(login|sshd|sshd-session|tmux|screen|su|sudo|launchd)$/) { q = ""; break }
        if (b ~ /^-?(sh|bash|zsh|fish|dash|env|npm|npx)$/ || lq ~ /(^|[ \/@._-])mcp([ \/@._-]|$)|modelcontextprotocol|playwright-mcp/) { q = P[q]; continue }
        break
      }
      if (q != "" && (q in n) && ROOT[q] == "" && !(q in HELP) && !(q in SV)) { SVCNAME = ""; if (agentname(LOW[q]) == "" && SVCNAME == "") UNK[q] = 1 }
    }
    for (pid in UNK) if (!(P[pid] in UNK)) printf "UNK\t%s\t%s\t%s\n", progname(LOW[pid]), pid, human(etsecs(E[pid]))
    for (pid in MCPP) { r = ROOT[pid]; mcpm[r] += R[pid] / 1024; if (!(P[pid] in MCPP)) mcpn[r]++ }
    for (r in mcpn) printf "MCPS\t%s\t%d\t%d\n", LABEL[r], mcpn[r], mcpm[r]
    # the app each session runs in = the topmost ancestor below launchd; its whole tree counts as the host app of the session
    for (pid in n) { q = pid; for (s = 0; s < 40 && P[q] > 1 && (P[q] in n); s++) q = P[q]; TOPANC[pid] = q }
    for (i = 1; i <= nroots; i++) { r = roots[i]; if (TOPANC[r] != r && (index(CMD[TOPANC[r]], ".app/Contents/MacOS/") || hostof(r) !~ /^(-|background)$/)) { appset[TOPANC[r]] = 1; appsess[TOPANC[r]]++; appscpu[TOPANC[r]] += 0; appname_of[TOPANC[r]] = hostof(r) } }
    allcpu = 0; allmem = 0; agcpu = 0; agmem = 0; np = 0; ucpu = 0
    for (pid in n) {
      np++; allcpu += C[pid]; allmem += R[pid] / 1024
      if (ROOT[pid] != "" || (TOPANC[pid] in appset)) ucpu += C[pid]
      if (TOPANC[pid] in appset) { acpu[TOPANC[pid]] += C[pid]; amem[TOPANC[pid]] += R[pid] / 1024; anp[TOPANC[pid]]++ }
      if (ROOT[pid] != "" && pid != ROOT[pid] && !(pid in HELP)) { ag0 = etsecs(E[pid]); if (!(ROOT[pid] in yng) || ag0 < yng[ROOT[pid]]) yng[ROOT[pid]] = ag0; if (ag0 <= 60) rec[ROOT[pid]]++ }
      r = ROOT[pid]
      if (r == "") continue
      sp[r]++; scpu[r] += C[pid]; smem[r] += R[pid] / 1024; stime[r] += cpusecs(T[pid])
      agcpu += C[pid]; agmem += R[pid] / 1024
      age = etsecs(E[pid])
      if (pid != r && !(pid in HELP) && age > 1800 && C[pid] < 1 && cpusecs(T[pid]) / age < 0.005) { idn[r]++; idm[r] += R[pid] / 1024 }
      if (pid != r && !(pid in HELP) && substr(ST[pid], 1, 1) ~ /[TZ]/) { stp[r]++; stuck = stuck sprintf("STUCK\t%s\t%s\t%s\t%s\n", pid, LABEL[r], substr(ST[pid], 1, 1), appname(CMD[pid])) }
      if (pid != r && !(pid in HELP) && C[pid] >= 70 && PC[pid] >= 20 && age > 600) runaway = runaway sprintf("RUN\t%s\t%s\t%.1f\t%s\t%s\n", pid, LABEL[r], C[pid], human(age), appname(CMD[pid]))
    }
    printf "%s%s", stuck, runaway
    printf "TOT\t%.1f\t%d\t%.1f\t%d\t%d\t%.1f\n", allcpu, allmem, agcpu, agmem, np, ucpu
    for (i = 1; i <= nroots; i++) { r = roots[i]; if (TOPANC[r] in appset) scs[TOPANC[r]] += scpu[r] }
    for (a in appset) printf "HOSTAPP\t%s\t%s\t%.1f\t%d\t%d\t%d\t%.1f\n", ((appname_of[a] != "-") ? appname_of[a] : appname(CMD[a])), a, acpu[a], amem[a], anp[a], appsess[a], scs[a]
    # builds first: the session lines below say how many each one has
    for (pid in n) if (!(pid in HELP) && (bk = isbuild(LOW[pid]))) BLD[pid] = bk
    for (pid in BLD) { q = P[pid]; for (hop = 0; hop < 40 && (q in n); hop++) { if ((q in BLD) && BLD[q] == 2) BLD[q] = 0; q = P[q] } }
    for (pid in BLD) if (BLD[pid] && ROOT[pid] != "") sb[ROOT[pid]]++
    for (i = 1; i <= nroots; i++) {
      r = roots[i]
      forgot = (etsecs(E[r]) > 43200 && scpu[r] < 0.5 && hostof(r) !~ /^(-|background)$/) ? 1 : 0
      printf "SESS\t%s\t%s\t%s\t%d\t%.1f\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%s\t%d\t%d\t%s\t%d\n", LABEL[r], r, human(etsecs(E[r])), sp[r], scpu[r], smem[r], stime[r] / 60, idn[r] + 0, idm[r] + 0, sb[r] + 0, forgot, stp[r] + 0, nest[r] + 0, hostof(r), (r in yng ? yng[r] : -1), rec[r] + 0, ago(r in yng ? yng[r] : -1), etsecs(E[r])
    }

    for (pid in n) {
      owner = (ROOT[pid] != "") ? LABEL[ROOT[pid]] : "-"
      if (C[pid] >= 1.0) printf "TOP\t%s\t%s\t%.1f\t%d\t%s\n", pid, owner, C[pid], R[pid] / 1024, appname(CMD[pid])
      if (R[pid] / 1024 >= 300) printf "MEM\t%s\t%s\t%d\t%s\t%.1f\n", pid, owner, R[pid] / 1024, appname(CMD[pid]), C[pid]
    }

    for (pid in n) {
      if (!(pid in BLD) || !BLD[pid]) continue
      ow = (ROOT[pid] != "") ? "agent" : "own"
      bc[ow]++; bcpu[ow] += C[pid]
      bage = etsecs(E[pid]); bown = (ROOT[pid] != "") ? LABEL[ROOT[pid]] : "-"; split(LOW[pid], bt, " ")
      printf "BLIST\t%s\t%s\t%.1f\t%d\t%s\t%s\n", pid, bown, C[pid], bage, human(bage), niceprog(CMD[pid], LOW[pid])
      if (bage > 900 && C[pid] < 0.5 && base(bt[1]) ~ /^(clang|clang\+\+|cc1|swiftc|swift-frontend|rustc|tsc|ld|esbuild)$/) printf "HUNG\t%s\t%s\t%s\t%s\n", pid, bown, human(bage), appname(CMD[pid])
    }
    printf "BUILD\tagent\t%d\t%.1f\n", bc["agent"], bcpu["agent"]
    printf "BUILD\town\t%d\t%.1f\n", bc["own"], bcpu["own"]

    for (pid in n) {
      low = LOW[pid]
      if (pid in HELP) continue
      if (P[pid] == 1 && !(pid in AG) && ST[pid] !~ /V/ && low !~ (OS == "mac" ? "^/(system|usr|library)/" : "^/usr/(lib/systemd|libexec|sbin)/") && ((low ~ /(mcp|claude|codex|opencode|gemini|aider)/ && low ~ /(node|python|bun|deno|uvx|npx|mcp)/ && low !~ /\.app\/contents\/macos\//) || low ~ /(--remote-debugging|--headless|playwright|puppeteer|chromedriver|geckodriver|chrome-for-testing|tsserver|typescript-language-server|sourcekit-lsp|pyright|rust-analyzer|gopls|esbuild --service|next dev|next-server|storybook|webpack serve|vite)/ || low ~ /\.claude\/shell-snapshots\/|(^|[ \/])(pytest|py\.test|jest|vitest|mocha)( |$)/)) {
        if (etsecs(E[pid]) > 1800) { LEFTF[pid] = 1; printf "LEFT\t%s\t%s\t%d\t%s\t%s\t%s\n", pid, C[pid], R[pid] / 1024, E[pid], substr(CMD[pid], 1, 70), T[pid] }
      }
    }
    # whatever a leftover started is left over with it (a shell wrapper that outlived its session keeps its child running)
    for (pid in n) {
      if ((pid in HELP) || (pid in LEFTF) || (pid in AG)) continue
      q = P[pid]
      for (hop = 0; hop < 10 && q in n && !(q in LEFTF); hop++) q = P[q]
      if (q in LEFTF) { LEFTK[pid] = 1; printf "LEFT\t%s\t%s\t%d\t%s\t%s\t%s\n", pid, C[pid], R[pid] / 1024, E[pid], substr(CMD[pid], 1, 70), T[pid] }
    }

    for (pid in n) {
      if (pid in HELP) continue
      if ((ROOT[pid] != "" && ROOT[pid] != pid) || (pid in LEFTF)) {
        s = sig(LOW[pid]); if (s ~ /^(bash|sh|zsh|fish|-bash|-zsh)$/) continue
        dc[s]++; dm[s] += R[pid] / 1024
        k = s SUBSEP ((pid in LEFTF) ? "left" : ROOT[pid]); if (!(k in dseen)) { dseen[k] = 1; ds[s]++ }
      }
    }
    for (s in dc) if (dc[s] >= 3) printf "DUP\t%s\t%d\t%d\t%d\n", s, dc[s], dm[s], ds[s]

    for (pid in n) {
      gk = appname(CMD[pid]); gc[gk]++; gm[gk] += R[pid] / 1024; gu[gk] += C[pid]; if (ROOT[pid] != "") ga[gk]++
    }
    # busy processes with no agent above them whose top-level starter is not an app or a system program: background work
    # that was started by something that has already exited (for example a dev server an agent left running)
    for (pid in n) if (ROOT[pid] == "" && C[pid] >= 25) {
      t = TOPANC[pid]; if (ST[t] ~ /V/ || LOW[t] ~ /^\[|^\/usr\/lib\/|^[a-z]:\/windows\// || (OS != "mac" && apphost(tolower(exelabel(CMD[t]))) != "")) continue
      if (LOW[t] !~ /\.app\/|^\/system\/|^\/usr\/(libexec|sbin)|^\/sbin|^\/library\//) printf "DETACH\t%s\t%.1f\t%s\t%s\n", pid, C[pid], appname(CMD[pid]), appname(CMD[t])
    }
    for (gk in gc) if (gc[gk] >= 2 && gm[gk] >= 200) printf "GRP\t%s\t%d\t%d\t%.1f\t%d\n", gk, gc[gk], gm[gk], gu[gk], ga[gk] + 0
    if (TREE + 0) for (pid in n) if (ROOT[pid] != "") printf "PROC\t%s\t%s\t%s\t%.1f\t%d\t%s\t%s\n", pid, P[pid], LABEL[ROOT[pid]], C[pid], R[pid] / 1024, human(etsecs(E[pid])), short(CMD[pid])
    for (pid in n) {
      if (ROOT[pid] != "") printf "MAP\t%s\t%s\n", pid, LABEL[ROOT[pid]]
      else if (pid in LEFTF) printf "MAP\t%s\tleftover\n", pid
    }
  }'
}

load1() { sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print $1}'; }
swap_used() { sysctl -n vm.swapusage 2>/dev/null | sed -E 's/.*used = ([0-9.]+[MG]).*/\1/'; }
mem_free_pct() { memory_pressure 2>/dev/null | awk '/free percentage/ {gsub("%", "", $NF); print $NF; exit}'; }

# Power settings that change how fast builds run. Read-only (pmset -g never changes anything).
energy_mode() {
  pmset -g 2>/dev/null | awk '$1 == "lowpowermode" { lp = $2 } $1 == "powermode" { pw = $2 }
    END { if (lp == 1 || pw == 1) print "low"; else if (pw == 2) print "high"; else print "automatic" }'
}
thermal_limit() { pmset -g therm 2>/dev/null | awk '/CPU_Speed_Limit/ { print $NF; exit }'; }

# Sums from a scan result
total() { echo "$SCAN" | awk -F'\t' -v k="$1" -v w="$2" -v col="$3" '$1 == k && (w == "" || $2 == w) { s += $col } END { print s + 0 }'; }
count() { echo "$SCAN" | awk -F'\t' -v k="$1" '$1 == k { n++ } END { print n + 0 }'; }
agent_list() { echo "$SCAN" | awk -F'\t' '$1 == "SESS" { split($2, a, "#"); if (!(a[1] in c)) o[++m] = a[1]; c[a[1]]++ } END { for (i = 1; i <= m; i++) printf "%s%s %d", (i > 1 ? ", " : ""), o[i], c[o[i]]; if (!m) printf "none" }'; }
pct() { awk -v a="$1" -v c="$CORES" 'BEGIN { v = a / c; if (v < 10) printf "%.1f", v; else printf "%.0f", v }'; } # points of ps %CPU -> % of the whole machine

# Listening TCP ports held by processes that belong to an agent session or look left over (lsof only lists, never connects)
ports() {
  [ "$FIXTURE" = 1 ] && return
  local map; map=$(echo "$SCAN" | awk -F'\t' '$1 == "MAP" { print $2 " " $3 }')
  [ -z "$map" ] && return
  awk 'NR == FNR { own[$1] = $2; next }
    $1 != "COMMAND" && ($2 in own) { name = $(NF - 1); sub(/.*:/, "", name); k = $2 ":" name
      if (!(k in seen)) { seen[k] = 1; printf "%s\t%s\t%s\n", $1, name, own[$2] } }' <(echo "$map") <(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null)
}

# Folder each session works in: the current directory of the agent process (lsof only lists it, nothing is opened)
folders() {
  [ "$FIXTURE" = 1 ] && return
  local pids; pids=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" { printf "%s%s", (n++ ? "," : ""), $3 }')
  [ -z "$pids" ] && return
  lsof -a -d cwd -Fpn -p "$pids" 2>/dev/null | awk '/^p/ { pid = substr($0, 2) } /^n/ { printf "%s\t%s\n", pid, substr($0, 2) }'
}

# Branch (or short commit) of a folder's git checkout, read straight from .git/HEAD; handles worktrees. Runs no git.
git_branch() {
  local d=$1 g h
  while [ -n "$d" ] && [ "$d" != / ]; do
    if [ -e "$d/.git" ]; then
      g="$d/.git"
      if [ -f "$g" ]; then g=$(sed -n 's/^gitdir: //p' "$g" 2>/dev/null | head -1); case $g in /*) ;; *) g="$d/$g" ;; esac; fi
      h=$(head -1 "$g/HEAD" 2>/dev/null)
      case $h in "ref: refs/heads/"*) echo "${h#ref: refs/heads/}" ;; "") ;; *) echo "${h:0:7}" ;; esac
      return
    fi
    d=${d%/*}
  done
}
branches() { # pid<TAB>branch for every session folder, from the FOLDERS list
  local pid path b
  while IFS=$'\t' read -r pid path; do
    [ -n "${pid:-}" ] || continue
    b=$(git_branch "$path"); [ -n "$b" ] && printf '%s\t%s\n' "$pid" "$b"
  done <<< "$FOLDERS"
}
# Version of each session's program, from the install path of its executable (.../versions/2.1.319, .../releases/0.166.0).
# Reads lsof -F output on stdin: p<pid> then the n<path> lines, the first of which is the program itself.
parse_versions() {
  awk '/^p/ { pid = substr($0, 2); got = 0; next } /^n/ { if (!got) { got = 1; path = substr($0, 2); if (match(path, /\/(versions|releases)\/[0-9][^\/]*/)) { v = substr(path, RSTART, RLENGTH); sub(/.*\//, "", v); printf "%s\t%s\n", pid, v } } }'
}
session_versions() {
  [ "$FIXTURE" = 1 ] && return
  local pids; pids=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" { printf "%s%s", (n++ ? "," : ""), $3 }')
  [ -z "$pids" ] && return
  lsof -a -d txt -Fpn -p "$pids" 2>/dev/null | parse_versions
}
# agents running more than one version at once: "claude 2.1.319 (claude#1), 2.1.300 (claude#2)"
versions_report() {
  awk -F'\t' 'FNR == NR { ver[$1] = $2; next } $1 == "SESS" && ($3 in ver) { split($2, a, "#"); k = a[1]; key = k SUBSEP ver[$3]; if (!(key in seen)) { seen[key] = 1; nv[k]++; list[k] = list[k] (list[k] != "" ? ", " : "") ver[$3] " (" $2 ")" } }
    END { for (k in nv) if (nv[k] > 1) printf "%s%s %s", (m++ ? "; " : ""), k, list[k] }' <(printf '%s\n' "$VERSIONS") <(echo "$SCAN")
}
# Bytes each process has moved over the network (nettop only reads counters; it sends nothing): pid<TAB>in<TAB>out
net_usage() {
  [ "$FIXTURE" = 1 ] && return
  nettop -P -L 1 -n -J bytes_in,bytes_out -x 2>/dev/null | awk -F, 'NR > 1 && NF >= 3 { n = split($1, a, "."); pid = a[n]; if (pid ~ /^[0-9]+$/) printf "%s\t%s\t%s\n", pid, $2, $3 }'
}
# The same, added up per session: label<TAB>in<TAB>out
net_by_session() {
  awk -F'\t' 'FNR == NR { if ($1 == "MAP") own[$2] = $3; next } ($1 in own) && own[$1] != "leftover" { i[own[$1]] += $2; o[own[$1]] += $3 } END { for (k in i) printf "%s\t%d\t%d\n", k, i[k], o[k] }' <(echo "$SCAN") <(echo "$NET")
}
mtime() { if [ "$OS" = mac ]; then stat -f %m "$1"; else stat -c %Y "$1"; fi; }
git_running() { pgrep -x git >/dev/null 2>&1; }
# Lock files git leaves behind when it is killed mid-command. While one exists, every git command in that repository fails with
# "Unable to create index.lock". Reported only when no git process is running at all and the file is older than two minutes.
git_locks() { # path<TAB>session pid<TAB>age in seconds
  [ "$FIXTURE" = 1 ] && return
  # a live git command holds a lock for seconds, so 2 minutes old is stale; while git runs elsewhere (editors poll it constantly) wait 10
  local min=120; git_running && min=600
  local pid path d g f age now; now=$(date +%s)
  while IFS=$'\t' read -r pid path; do
    [ -n "${pid:-}" ] || continue
    d=$path; g=""
    while [ -n "$d" ] && [ "$d" != / ]; do if [ -e "$d/.git" ]; then g="$d/.git"; break; fi; d=${d%/*}; done
    [ -n "$g" ] || continue
    if [ -f "$g" ]; then g=$(sed -n 's/^gitdir: //p' "$g" 2>/dev/null | head -1); case $g in /*) ;; *) g="$d/$g" ;; esac; fi
    for f in index.lock HEAD.lock shallow.lock packed-refs.lock; do
      if [ -f "$g/$f" ]; then age=$(( now - $(mtime "$g/$f" 2>/dev/null || echo "$now") )); if (( age > min )); then printf '%s\t%s\t%d\n' "$g/$f" "$pid" "$age"; fi; fi
    done
  done <<< "$FOLDERS"
}
# What is keeping the Mac from sleeping, and which agent session started it (pmset only lists)
awake() {
  [ "$FIXTURE" = 1 ] && return
  local map; map=$(echo "$SCAN" | awk -F'\t' '$1 == "MAP" { print $2 " " $3 }')
  awk 'NR == FNR { own[$1] = $2; next }
    /^ *pid [0-9]+\(/ && ($5 ~ /^(PreventUserIdleSystemSleep|PreventSystemSleep|NoIdleSleepAssertion|PreventUserIdleDisplaySleep|NoDisplaySleepAssertion)$/) {
      pid = $2; sub(/\(.*/, "", pid); name = $2; sub(/^[0-9]+\(/, "", name); sub(/\).*/, "", name)
      if (name == "powerd" || name == "coreaudiod") next
      kind = ($5 ~ /Display/) ? "screen" : "system"; k = pid SUBSEP kind; if (k in seen) next; seen[k] = 1
      printf "%s\t%s\t%s\t%s\n", name, kind, $4, ((pid in own) ? own[pid] : "-") }' <(printf '%s\n' "$map") <(pmset -g assertions 2>/dev/null)
}

disk_free_gb() { df -k "$HOME" 2>/dev/null | awk 'NR == 2 { printf "%d", $4 / 1048576 }'; }
power_source() { pmset -g batt 2>/dev/null | awk -F"'" '/Now drawing/ { print ($2 ~ /Battery/ ? "battery" : "plug"); exit }'; }
battery_pct() { pmset -g batt 2>/dev/null | awk '/InternalBattery/ { for (i = 1; i <= NF; i++) if ($i ~ /%;?$/) { v = $i; gsub(/[%;]/, "", v); print v; exit } }'; }
macos_info() { echo "macOS $(sw_vers -productVersion 2>/dev/null), $(sysctl -n machdep.cpu.brand_string 2>/dev/null)"; }
uptime_days() { sysctl -n kern.boottime 2>/dev/null | awk -v now="$(date +%s)" '{ for (i = 1; i <= NF; i++) if ($i == "sec") { v = $(i + 2); gsub(/,/, "", v); printf "%d", (now - v) / 86400; exit } }'; }
# Open files (numeric file descriptors) held by each session's processes. lsof only lists.
session_files() {
  [ "$FIXTURE" = 1 ] && return
  local map pids; map=$(echo "$SCAN" | awk -F'\t' '$1 == "MAP" && $3 != "leftover" { print $2 " " $3 }')
  [ -z "$map" ] && return
  pids=$(echo "$map" | awk '{ printf "%s%s", (n++ ? "," : ""), $1 }')
  awk 'NR == FNR { own[$1] = $2; next } /^p/ { p = substr($0, 2) } /^f[0-9]/ { if (p in own) c[own[p]]++ } END { for (o in c) printf "%s\t%d\n", o, c[o] }' <(printf '%s\n' "$map") <(lsof -p "$pids" -Fpf 2>/dev/null)
}
gpu_info() { ioreg -r -d 1 -w0 -c IOAccelerator 2>/dev/null | awk '/"Device Utilization %"=/ && !u { match($0, /"Device Utilization %"=[0-9]+/); u = substr($0, RSTART + 24, RLENGTH - 24) } /"In use system memory"=/ && !m { match($0, /"In use system memory"=[0-9]+/); m = substr($0, RSTART + 23, RLENGTH - 23) } END { if (u != "") printf "%d %.1f", u, m / 1073741824 }'; }
compressed_gb() { vm_stat 2>/dev/null | awk '/page size of/ { for (i = 1; i <= NF; i++) if ($i == "of") ps = $(i + 1) } /occupied by compressor/ { v = $NF; sub(/\./, "", v); pg = v } END { if (ps && pg) printf "%.1f", pg * ps / 1073741824 }'; }
timemachine() { tmutil status 2>/dev/null | awk '/Running/ { v = $3; gsub(/;/, "", v); r = v } /Percent/ { p = $3; gsub(/[";]/, "", p) } END { if (r == 1) printf "%s", (p + 0 > 0 ? sprintf("%d", p * 100) : "?") }'; }
limits() { echo "$(sysctl -n kern.num_files 2>/dev/null || echo 0) $(sysctl -n kern.maxfiles 2>/dev/null || echo 0) $(sysctl -n kern.maxproc 2>/dev/null || echo 0)"; }

# ---- Linux and Windows: the same questions, asked the way each system answers them. macOS uses the functions above. ----
# Linux reads /proc. Windows runs this script in Git Bash and asks PowerShell once per snapshot (win_bundle), whose answers
# travel in the scan as SYS lines. A question a system cannot answer returns nothing, and the report leaves it out.
sys() { echo "${SCAN:-}" | awk -F'\t' -v k="$1" '$1 == "SYS" && $2 == k { print $3; exit }'; }
meminfo() { awk -v k="$1:" '$1 == k { print $2; exit }' /proc/meminfo 2>/dev/null; }
if [ "$OS" != mac ]; then
  load1() { awk '{ print $1 }' /proc/loadavg 2>/dev/null; }
  swap_used() { awk '$1 == "SwapTotal:" { t = $2 } $1 == "SwapFree:" { f = $2 } END { printf "%.2fM", (t - f) / 1024 }' /proc/meminfo 2>/dev/null; }
  mem_free_pct() { awk '$1 == "MemTotal:" { t = $2 } $1 == "MemFree:" { f = $2 } $1 == "MemAvailable:" { a = $2 } END { if (a == "") a = f; if (t) printf "%d", 100 * a / t }' /proc/meminfo 2>/dev/null; }
  uptime_days() { awk '{ printf "%d", $1 / 86400 }' /proc/uptime 2>/dev/null; }
  thermal_limit() { :; }; compressed_gb() { :; }; timemachine() { :; }; awake() { :; }; net_usage() { :; }
fi
if [ "$OS" = linux ]; then
  # pid and CPU seconds of every process, to a hundredth: ps on Linux only shows whole seconds
  ticks() { cat /proc/[0-9]*/stat 2>/dev/null | awk -v hz="$HZ" '{ pid = $1; sub(/^.*\) /, ""); printf "%s 0:%.2f\n", pid, ($12 + $13) / hz }'; }
  first_snapshot() { ticks; }
  # The same columns as on a Mac. Two things differ on Linux and are evened out here: an orphan goes to the user's systemd (or to
  # WSL's init) instead of process 1, and apps are children of the desktop shell. Both become children of 1. Services that
  # systemd runs on purpose get a V in the state column, so they are never called left over.
  real_procs() {
    { ticks | sed 's/^/T /'
      grep -lE '/(system\.slice|(app|background|session)\.slice)/[^:]*\.service$' /proc/[0-9]*/cgroup 2>/dev/null | awk -F/ '{ print "V", $3 }'
      echo "PS"; ps -axww -o pid=,ppid=,stat=,pcpu=,rss=,etime=,time=,command= 2>/dev/null; } | awk '
      !ps && $1 == "T" { t[$2] = $3; next } !ps && $1 == "V" { svc[$2] = 1; next } $1 == "PS" && NF == 1 { ps = 1; next }
      { pid[++n] = $1; par[n] = $2; if ($1 in t) $7 = t[$1]; if ($1 in svc) $3 = $3 "V"; line[n] = $0
        c = $8; sub(/.*\//, "", c)
        if ($0 ~ /systemd --user/ || $8 == "/init" || c ~ /^(gnome-shell|gnome-session.*|plasmashell|kwin.*|ksmserver|startplasma.*|sway|Hyprland|i3|bspwm|xfce4-(session|panel)|xfdesktop|cinnamon|cinnamon-session|mate-(session|panel)|lxqt-(session|panel)|openbox|awesome|niri|labwc|cosmic-.*)$/) top[$1] = 1 }
      END { for (i = 1; i <= n; i++) { $0 = line[i]; if (par[i] in top) $2 = 1; print } }'
  }
  energy_mode() {
    local p; p=$(cat /sys/firmware/acpi/platform_profile 2>/dev/null)
    case $p in low-power|quiet) echo low ;; performance) echo high ;; *) echo automatic ;; esac
  }
  ports() {
    [ "$FIXTURE" = 1 ] && return
    awk -F'\t' 'FNR == NR { if ($1 == "MAP") own[$2] = $3; next }
      ($1 in own) && !(($1, $2) in seen) { seen[$1, $2] = 1; printf "%s\t%s\t%s\n", $3, $2, own[$1] }' <(echo "$SCAN") <(listening)
  }
  # "pid<TAB>port<TAB>name" for everything that listens: the kernel's socket table, matched to who has the socket open
  listening() {
    awk 'function hex(h,   i, v) { v = 0; for (i = 1; i <= length(h); i++) v = v * 16 + index("0123456789ABCDEF", substr(h, i, 1)) - 1; return v }
      FILENAME != "-" { if ($4 == "0A") { split($2, a, ":"); port[$10] = hex(a[2]) } next }
      { n = $2; gsub(/[^0-9]/, "", n); if (n in port) { split($1, q, "/"); k = q[3] "\t" port[n]; if (!(k in seen)) { seen[k] = 1; print k } } }' \
      <(cat /proc/net/tcp /proc/net/tcp6 2>/dev/null) - < <(find /proc/[0-9]*/fd -lname 'socket:*' -printf '%p %l\n' 2>/dev/null) \
      | while IFS=$'\t' read -r p o; do printf '%s\t%s\t%s\n' "$p" "$o" "$(cat "/proc/$p/comm" 2>/dev/null)"; done
  }
  session_pids() { echo "$SCAN" | awk -F'\t' '$1 == "SESS" { print $3 }'; }
  folders() {
    [ "$FIXTURE" = 1 ] && return
    local p d; for p in $(session_pids); do d=$(readlink "/proc/$p/cwd" 2>/dev/null) && printf '%s\t%s\n' "$p" "$d"; done
  }
  session_versions() {
    [ "$FIXTURE" = 1 ] && return
    local p d; for p in $(session_pids); do d=$(readlink "/proc/$p/exe" 2>/dev/null) && printf 'p%s\nn%s\n' "$p" "$d"; done | parse_versions
  }
  session_files() {
    [ "$FIXTURE" = 1 ] && return
    local p o; while read -r p o; do set -- "/proc/$p/fd/"*; [ -e "$1" ] || [ -L "$1" ] && printf '%s\t%s\n' "$o" "$#"; done < <(echo "$SCAN" | awk -F'\t' '$1 == "MAP" && $3 != "leftover" { print $2, $3 }') \
      | awk -F'\t' '{ c[$1] += $2 } END { for (o in c) printf "%s\t%d\n", o, c[o] }'
  }
  battery_dir() { local d; for d in /sys/class/power_supply/*; do if [ "$(cat "$d/type" 2>/dev/null)" = Battery ] && [ "$(cat "$d/scope" 2>/dev/null)" != Device ]; then echo "$d"; return; fi; done; }
  power_source() { local d; d=$(battery_dir); if [ -n "$d" ] && [ "$(cat "$d/status" 2>/dev/null)" = Discharging ]; then echo battery; else echo plug; fi; }
  battery_pct() { local d; d=$(battery_dir); if [ -n "$d" ]; then cat "$d/capacity" 2>/dev/null; fi; }
  macos_info() {
    local n; n=$(sed -n 's/^PRETTY_NAME="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' /etc/os-release 2>/dev/null | head -1 | tr -d ,)
    if (( WSL )); then n="${n:-Linux} on WSL"; fi
    echo "${n:-Linux}, $(sed -n 's/^\(model name\|Model\)[^:]*: *//p' /proc/cpuinfo 2>/dev/null | head -1 | sed -E 's/\((R|TM|r|tm)\)//g; s/ (CPU )?@.*//; s/ [0-9]+-Core.*//; s/  +/ /g' | tr -d , | awk '{ print } END { if (!NR) print "'"$(uname -m)"'" }')"
  }
  gpu_info() { nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader,nounits 2>/dev/null | awk -F', *' 'NR == 1 && $1 ~ /^[0-9]+$/ { printf "%d %.1f", $1, $2 / 1024 }'; }
  limits() { awk -v p="$(cat /proc/sys/kernel/pid_max 2>/dev/null || echo 0)" '{ printf "%s %s %s", $1, ($3 > 1000000000 ? 0 : $3), p }' /proc/sys/fs/file-nr 2>/dev/null; }
fi
if [ "$OS" = win ]; then
  # Two readings of every process, about a second apart, and a few facts about the PC, from one PowerShell. It only queries.
  # Command lines are written the Unix way (forward slashes, no quotes, no .exe), so the same rules recognise the same programs.
  win_bundle() {
    powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command - <<'PS1' 2>/dev/null | tr -d '\r'
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
$inv = [Globalization.CultureInfo]::InvariantCulture
function Snap { Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, CommandLine, ExecutablePath, WorkingSetSize, CreationDate, KernelModeTime, UserModeTime }
function Secs($p) { '0:' + (([double]$p.KernelModeTime + [double]$p.UserModeTime) / 1e7).ToString('0.00', $inv) }
function Unix($p) { $c = [string]$p.CommandLine; if (-not $c) { $c = [string]$p.ExecutablePath }; if (-not $c) { $c = [string]$p.Name }; $c = $c.Trim(); $x = [string]$p.ExecutablePath; if ($c.StartsWith('"')) { $e = $c.IndexOf('"', 1); if ($e -lt 0) { $e = $c.Length }; $exe = $c.Substring(1, $e - 1); $rest = $c.Substring([Math]::Min($c.Length, $e + 1)) } elseif ($x -and $c.StartsWith($x, [StringComparison]::OrdinalIgnoreCase)) { $exe = $x; $rest = $c.Substring($x.Length) } else { $e = $c.IndexOf(' '); if ($e -lt 0) { $e = $c.Length }; $exe = $c.Substring(0, $e); $rest = $c.Substring($e) }; $exe = ($exe -replace '\\', '/' -replace ' ', '_') -replace '(?i)\.exe$', ''; if ($exe -match '(?i)/(AnthropicClaude|WindowsApps/(Claude|OpenAI))') { $exe += '-app' }; $rest = [regex]::Replace($rest, '"([^"]*[\\/][^"]*)"', { param($m) $m.Groups[1].Value -replace ' ', '_' }); ($exe + ($rest -replace '\\', '/' -replace '"', '')) -replace '\s+', ' ' }
$sw = [Diagnostics.Stopwatch]::StartNew(); $a = Snap; $ta = $sw.Elapsed.TotalSeconds; Start-Sleep -Milliseconds 700; $b = Snap; $tb = $sw.Elapsed.TotalSeconds; $now = Get-Date
$o = New-Object System.Text.StringBuilder
[void]$o.Append('@dt ' + ($tb - $ta).ToString('0.000', $inv) + "`n")
foreach ($p in $a) { if ($p.ProcessId -gt 0) { [void]$o.Append('T0 ' + $p.ProcessId + ' ' + (Secs $p) + "`n") } }
$born = @{}; $name = @{}; foreach ($p in $b) { $born[[int]$p.ProcessId] = $p.CreationDate; $name[[int]$p.ProcessId] = $p.Name }
foreach ($p in $b) { if ($p.ProcessId -gt 0) { $pp = [int]$p.ParentProcessId; if (-not $born.ContainsKey($pp) -or $pp -le 4 -or $name[$pp] -eq 'explorer.exe' -or ($born[$pp] -and $p.CreationDate -and $born[$pp] -gt $p.CreationDate)) { $pp = 1 }; $s = 0; if ($p.CreationDate) { $s = [Math]::Max(0, [int]($now - $p.CreationDate).TotalSeconds) }; $t = [TimeSpan]::FromSeconds($s); [void]$o.Append(('{0} {1} S 0.0 {2} {3}-{4:00}:{5:00}:{6:00} {7} {8}' -f $p.ProcessId, $pp, [long]($p.WorkingSetSize / 1024), $t.Days, $t.Hours, $t.Minutes, $t.Seconds, (Secs $p), (Unix $p)) + "`n") } }
$os = Get-CimInstance Win32_OperatingSystem; $cpu = @(Get-CimInstance Win32_Processor)[0]; $bat = @(Get-CimInstance Win32_Battery)[0]; $pf = (Get-CimInstance Win32_PageFileUsage | Measure-Object CurrentUsage -Sum).Sum
if ($os) { [void]$o.Append('@os ' + ($os.Caption -replace '^Microsoft ', '') + "`n@free " + [int](100 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) + "`n@uptime " + [int][Math]::Floor(($now - $os.LastBootUpTime).TotalDays) + "`n") }
if ($cpu) { [void]$o.Append('@chip ' + ($cpu.Name -replace '\((R|TM)\)', '' -replace ' (CPU )?@.*', '' -replace ' \d+-Core.*', '' -replace ',', '').Trim() + "`n") }
[void]$o.Append('@swap ' + [int]$pf + "`n"); if ($bat) { [void]$o.Append('@battery ' + $bat.EstimatedChargeRemaining + "`n@discharging " + [int]($bat.BatteryStatus -eq 1) + "`n") }
if ((powercfg /getactivescheme) -match 'a1841308-3541-4fab-bc81-f71556f20b4a') { [void]$o.Append("@saver 1`n") }
foreach ($c in Get-NetTCPConnection -State Listen) { [void]$o.Append('@port ' + $c.OwningProcess + ' ' + $c.LocalPort + "`n") }
[Console]::Out.Write($o.ToString())
PS1
  }
  real_procs() { if [ -n "$WINB" ]; then echo "$WINB"; else win_bundle; fi; }; first_snapshot() { :; }
  swap_used() { echo "$(sys swap)M"; }
  mem_free_pct() { sys free; }
  uptime_days() { sys uptime; }
  energy_mode() { if [ "$(sys saver)" = 1 ]; then echo low; else echo automatic; fi; }
  power_source() { if [ "$(sys discharging)" = 1 ]; then echo battery; else echo plug; fi; }
  battery_pct() { sys battery; }
  macos_info() { local n c; n=$(sys os); c=$(sys chip); echo "${n:-Windows}, ${c:-$(uname -m)}"; }
  ports() {
    [ "$FIXTURE" = 1 ] && return
    echo "$SCAN" | awk -F'\t' '$1 == "MAP" { own[$2] = $3 } $1 == "SYS" && $2 == "port" { n++; split($3, w, " "); pid[n] = w[1]; port[n] = w[2] }
      END { for (i = 1; i <= n; i++) if ((pid[i] in own) && !((pid[i] ":" port[i]) in seen)) { seen[pid[i] ":" port[i]] = 1; printf "process %s\t%s\t%s\n", pid[i], port[i], own[pid[i]] } }'
  }
  folders() { :; }; session_versions() { :; }; session_files() { :; }; gpu_info() { :; }; limits() { echo "0 0 0"; }
fi

LINK="https://meetyare.dev/?ref=doctor"

share_line() { # $1 = extra text
  echo "Yare doctor v$VERSION ($OSINFO): $CPUS cores, ${MEM_GB} GB. Agents: $(agent_list) in ${SESS_N} sessions, using ${AG_PCT}% of CPU and ${AG_MB} MB. Builds: $B_AGENT started by agents, $B_OWN not. Load ${LOAD:-?}, swap ${SWAP:-?}, ${LEFT_N} possible leftovers, ${IDLE_N} idle helpers (${IDLE_MB} MB), ${DUP_N} repeated helpers, ${PORT_N} ports held, ${RUN_N} possible runaways, ${STUCK_N} suspended, ${FORGOT_N} forgotten sessions, ${AWAKE_N} sleep locks by agents, ${SHARED_N} shared folders.${1:-}"
}

# ---- notes: what stands out, sorted by how much it matters (1 act on it, 2 worth a look, 3 good to know) ----
NOTES=""
# level, the whole story (for --json, --slow and --check), one line for the screen, the command that helps.
# "-" as the line: the bars, the agents or another section of the screen already show it.
note() { NOTES="${NOTES}$1${TAB}$2${TAB}${3:-}${TAB}${4:-}"$'\n'; }

gather() { # fills the globals the report and the share line use, from $SCAN
  # Each of these asks macOS one question and mostly waits for the answer, so they are all asked at once and read below.
  # (Pipes, not files: the doctor writes nothing. The CPU was measured before this, so asking does not show up in it.)
  exec 11< <(mem_free_pct) 12< <(energy_mode) 13< <(thermal_limit) 14< <(ports) 15< <(folders) 16< <(net_usage) 17< <(session_versions) \
    18< <(session_files) 19< <(awake) 20< <(power_source) 21< <(battery_pct) 22< <(gpu_info) 23< <(compressed_gb) 24< <(timemachine) 25< <(disk_free_gb)
  LOAD=$(load1); SWAP=$(swap_used); FREE=$(cat <&11); ENERGY=$(cat <&12); THERM=$(cat <&13)
  A_N=$(total AGENT "" 3)
  B_AGENT=$(total BUILD agent 3)
  B_OWN=$(total BUILD own 3)
  UNK_N=$(count UNK); SVC_N=$(count SVC); LEFT_N=$(count LEFT); SESS_N=$(count SESS); DUP_N=$(count DUP); RUN_N=$(count RUN); STUCK_N=$(count STUCK)
  ALL_CPU=$(total TOT "" 2); AG_CPU=$(total TOT "" 4); AG_MB=$(total TOT "" 5); P_NOW=$(total TOT "" 6)
  AG_PCT=$(pct "$AG_CPU"); UN_PTS=$(total TOT "" 7); UN_PCT=$(pct "$UN_PTS")
  IDLE_N=$(total SESS "" 9); IDLE_MB=$(total SESS "" 10); FORGOT_N=$(total SESS "" 12)
  PORTS=$(cat <&14); PORT_N=$(echo "$PORTS" | awk 'NF { n++ } END { print n + 0 }')
  FOLDERS=$(cat <&15)
  if (( REDACT )); then BRANCHES=""; else BRANCHES=$(branches); fi
  LOCKS=$(git_locks | sort -u -t"$TAB" -k1,1)
  NET=$(cat <&16); NETSESS=$(net_by_session); VERSIONS=$(cat <&17)
  if (( REDACT )); then
    FOLDERS=$(echo "$FOLDERS" | awk -F'\t' 'NF == 2 { if (!($2 in m)) m[$2] = "folder-" ++n; print $1 "\t/" m[$2] }')
    SCAN=$(echo "$SCAN" | awk -F'\t' -v OFS='\t' '$1 == "DUP" { if (!($2 in m)) m[$2] = "helper-" ++n; $2 = m[$2] } $1 == "LEFT" { $6 = "(command hidden)" } $1 == "RUN" { $6 = "process" } $1 == "STUCK" { $5 = "process" } 1')
  fi
  FILES=$(cat <&18)
  SHARED=$(echo "$FOLDERS" | awk -F'\t' -v h="$HOME" 'NF == 2 && $2 != "/" && $2 != h { c[$2]++ } END { for (p in c) if (c[p] > 1) { n = split(p, a, "/"); print c[p] "\t" a[n] } }')
  SHARED_N=$(echo "$SHARED" | awk 'NF { n++ } END { print n + 0 }')
  AWAKE=$(cat <&19); AWAKE_N=$(echo "$AWAKE" | awk -F'\t' 'NF && $4 != "-" { n++ } END { print n + 0 }')
  DISK=$(cat <&25); PSRC=$(cat <&20); BATT=$(cat <&21); OSINFO=$(macos_info)
  read -r F_OPEN F_MAX P_MAX <<< "$(limits)"
  read -r GPU GPU_GB <<< "$(cat <&22)"; COMPR=$(cat <&23); TM=$(cat <&24); HUNG_N=$(count HUNG)
  exec 11<&- 12<&- 13<&- 14<&- 15<&- 16<&- 17<&- 18<&- 19<&- 20<&- 21<&- 22<&- 23<&- 24<&- 25<&-
}

# folders where two or more sessions are running builds at the same moment: "folder<TAB>claude#1 and claude#2"
# sessions starting processes at a runaway rate (120+ in the last minute) or holding 400+ processes: label<TAB>processes<TAB>started
storms() { echo "$SCAN" | awk -F'\t' '$1 == "SESS" && ($17 >= 120 || $5 >= 400) { printf "%s\t%d\t%d\n", $2, $5, $17 }'; }
collisions() {
  awk -F'\t' 'FNR == NR { if ($1 == "SESS") { lab[$3] = $2; bld[$3] = $11 } next }
    NF == 2 && ($1 in lab) && bld[$1] > 0 { who[$2] = who[$2] (who[$2] != "" ? " and " : "") lab[$1]; c[$2]++ }
    END { for (k in c) if (c[k] > 1) { n = split(k, a, "/"); printf "%s\t%s\n", a[n], who[k] } }' <(echo "$SCAN") <(echo "$FOLDERS")
}

stand_out() { # builds NOTES from what gather found
  NOTES=""
  local line top
  if (( B_AGENT > 0 && B_OWN > 0 )); then
    line=$(echo "$SCAN" | awk -F'\t' '$1 == "BLIST" { k = ($3 == "-") ? "own" : "agent"; if (!(k in cpu) || $4 > cpu[k]) { cpu[k] = $4; nm[k] = $7; ow[k] = $3 } } END { printf "%s (started by %s) and %s (probably yours)", nm["agent"], ow["agent"], nm["own"] }')
    note 2 "Builds are colliding: $line are running at the same time, so each gets less of the ${MACH}. To see how often this happens: yare-doctor watch" "$(echo "$SCAN" | awk -F'\t' '$1 == "BLIST" && $3 != "-" && !($3 in s) { s[$3] = 1; if (!n++) f = $3 } END { printf "%s and you are building at the same time", (n > 1 ? n " agents" : f) }')" "yare-doctor watch"
  fi
  if (( UNK_N > 0 )); then
    line=$(echo "$SCAN" | awk -F'\t' '$1 == "UNK" { printf "%s%s (pid %s, open %s)", (n++ ? ", " : ""), $2, $3, $4 }')
    note 3 "$(pl "$UNK_N" "process looks" "processes look") like a coding agent the doctor does not recognise: $line. It is not counted. If it is one, run YARE_DOCTOR_AGENTS=NAME yare-doctor to include it, and please send the output of yare-doctor capture so the next version knows it." "-"
  fi
  if (( SVC_N > 0 )); then
    line=$(echo "$SCAN" | awk -F'\t' '$1 == "SVC" { printf "%s%s (open %s, %d MB)", (n++ ? ", " : ""), $2, $4, $5 }')
    note 3 "$(pl "$SVC_N" "agent is" "agents are") running as a background service: $line. A service waits for messages or jobs, so it is not counted as a session. What it starts while it works appears under no session." "-"
  fi
  while IFS=$'\t' read -r _ pid owner cpu age name; do
    [ -n "${pid:-}" ] && note 1 "$name (pid $pid, started by $owner) is using ${cpu}% CPU and has been running $age. It may be stuck in a loop." "$name ($owner) may be stuck in a loop: ${cpu%.*}% of a core for $age" "yare-doctor why $pid"
  done <<< "$(echo "$SCAN" | awk -F'\t' '$1 == "RUN"')"
  while IFS=$'\t' read -r _ pid owner age name; do
    [ -n "${pid:-}" ] && note 2 "A $name build (pid $pid, $( [ "$owner" = - ] && echo yours || echo "started by $owner")) has been running $age at almost no CPU. It may be hung." "$name has been building for $age without doing anything" "yare-doctor why $pid"
  done <<< "$(echo "$SCAN" | awk -F'\t' '$1 == "HUNG"')"
  while IFS=$'\t' read -r pid cpu cnt name starter; do
    [ -n "${pid:-}" ] || continue
    if (( cnt > 1 )); then
      note 3 "$cnt $name processes (for example pid $pid) are using $(awk -v c="$cpu" 'BEGIN { printf "%.0f", c }')% of a core together and have no agent or app above them: they were started by $starter, which started under the system. If an agent left them running, they keep going after its command ended. Try --why $pid." "$cnt $name processes keep running, and no agent or app is using them" "yare-doctor why $pid"
    else
      note 3 "$name (pid $pid, $(awk -v c="$cpu" 'BEGIN { printf "%.0f", c }')% of a core) has no agent or app above it: it was started by $starter, which started under the system. If an agent left it running (a dev server, a test watcher), it keeps going after the agent's command ended. Try --why $pid." "$name keeps running, and no agent or app is using it" "yare-doctor why $pid"
    fi
  done <<< "$(echo "$SCAN" | awk -F'\t' '$1 == "DETACH" { k = $4 SUBSEP $5; c[k]++; cpu[k] += $3; if (!(k in pid)) pid[k] = $2; nm[k] = $4; st[k] = $5 } END { for (k in c) printf "%s\t%.1f\t%d\t%s\t%s\n", pid[k], cpu[k], c[k], nm[k], st[k] }' | sort -t"$TAB" -k2 -nr | head -2)"
  if [ -n "${TM:-}" ]; then note 2 "Time Machine is backing up right now${TM:+ ($TM%)}. Backups use the disk and CPU and can slow builds." "Time Machine is backing up${TM:+ ($TM%)}, which can slow builds"; fi
  if [[ ${THERM:-100} =~ ^[0-9]+$ ]] && (( ${THERM:-100} < 100 )); then note 1 "The system has recorded a CPU speed limit of ${THERM}% (heat or power). The ${MACH} is running slower than normal." "The ${MACH} is slowed to ${THERM}% by heat or power"; fi
  local swap_mb; swap_mb=$(echo "${SWAP:-0}" | awk '/G/ { v = $1; sub(/G/, "", v); print int(v * 1024); next } { v = $1; sub(/M/, "", v); print int(v) }')
  if [[ ${swap_mb:-0} =~ ^[0-9]+$ ]] && (( ${swap_mb:-0} >= 2048 )) && [[ ${FREE:-100} =~ ^[0-9]+$ ]] && (( ${FREE:-100} < 30 )); then
    local big; big=$(echo "$SCAN" | awk -F'\t' '$1 == "MEM"' | sort -t"$TAB" -k4 -nr | head -1)
    note 1 "Swap use is $(fmt_size "$SWAP") and free memory is ${FREE}%. The ${MACH} is short of memory.${big:+ The biggest holder is $(echo "$big" | cut -f5) at $(fmt_size "$(echo "$big" | cut -f4)M") ($(echo "$big" | cut -f3 | sed 's/^-$/not an agent/'))}." "Memory is short: $(fmt_size "$SWAP") moved to disk, ${FREE}% free" "yare-doctor processes"
  fi
  while IFS=$'\t' read -r _ name _ acpu _ _ asess ascpu; do
    [ -n "${name:-}" ] || continue
    if awk -v a="$acpu" -v s="$ascpu" 'BEGIN { exit !(a >= 20 && a >= 3 * s) }'; then
      note 2 "$name is using $(awk -v a="$acpu" 'BEGIN { printf "%.0f", a }')% of a core while the $(pl "$asess" "agent session" "agent sessions") inside it use only $(awk -v a="$ascpu" 'BEGIN { printf "%.0f", a }')%. The load is in the app itself (its windows, rendering and helper processes), not in the agent's own processes." "$name itself is busier than the agents in it: $(awk -v a="$acpu" 'BEGIN { printf "%.0f", a }')% of a core"
    fi
  done <<< "$(echo "$SCAN" | awk -F'\t' '$1 == "HOSTAPP"')"
  if awk -v p="$AG_PCT" 'BEGIN { exit !(p >= 25) }'; then note 2 "Agents are using $(awk -v p="$AG_PCT" 'BEGIN { printf "%.0f", p }')% of the CPU. Anything you build now shares the machine with them." "-"; fi
  if (( STUCK_N > 0 )); then note 2 "$(pl "$STUCK_N" process processes) inside agent sessions $( [ "$STUCK_N" = 1 ] && echo is || echo are) suspended or zombies. A suspended one still holds its memory." "$(pl "$STUCK_N" process processes) inside agents $( [ "$STUCK_N" = 1 ] && echo is || echo are) suspended or dead" "yare-doctor cleanup"; fi
  line=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" && $12 == 1 { printf "%s%s (open %s, %d MB)", (n++ ? "; " : ""), $2, $4, $7 }')
  if [ -n "$line" ]; then note 2 "Looks forgotten (open over 12 hours, almost no CPU used): $line. Closing it would free that memory." "$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" && $12 == 1 { n++; mb += $7; o = $4; l = l (n > 1 ? ", " : "") $2 } END { size = (mb >= 1024) ? sprintf("%.1f GB", mb / 1024) : mb " MB"; if (n == 1) printf "%s looks forgotten: open %s, %s", l, o, size; else printf "%d agents look forgotten, holding %s: %s", n, size, l }')" "yare-doctor cleanup"; fi
  line=$(collisions | awk -F'\t' '{ printf "%s%s are both running builds in %s", (n++ ? "; " : ""), $2, $1 }')
  if [ -n "$line" ]; then note 1 "$line right now. They share one build folder, so the builds can corrupt each other or fail with lock errors." "$(echo "$line" | sed "s/ are both running builds in / are building in the same folder: /g")"; fi
  if [ -n "$LOCKS" ]; then
    local lk_n lk_first lk_age
    lk_n=$(echo "$LOCKS" | awk 'NF { n++ } END { print n + 0 }')
    IFS=$'\t' read -r lk_first _ lk_age <<< "$(echo "$LOCKS" | head -1)"
    if (( REDACT )); then lk_first="a lock file"; else lk_first="${lk_first##*/.git/}"; fi
    note 2 "$(pl "$lk_n" "stale git lock" "stale git locks") ($lk_first, left $(awk -v s="$lk_age" 'BEGIN { if (s >= 3600) printf "%dh ago", s / 3600; else printf "%dm ago", s / 60 }')) and old enough that nothing is using it. Git commands in those folders fail with 'Unable to create index.lock' until the file is removed (--cleanup shows the command)." "$(pl "$lk_n" "old git lock blocks" "old git locks block") git commands" "yare-doctor cleanup"
  fi
  line=$(storms | awk -F'\t' '{ printf "%s%s (%d processes, %d started in the last minute)", (n++ ? "; " : ""), $1, $2, $3 }')
  if [ -n "$line" ]; then note 2 "A session is starting processes at a very high rate, which usually means a tool loop or a retry storm: $line." "$(storms | awk -F'\t' '{ printf "%s%s has %d processes and started %d in the last minute", (n++ ? "; " : ""), $1, $2, $3 }')" "yare-doctor tree $(storms | head -1 | cut -f1)"; fi
  line=$(echo "$SCAN" | awk -F'\t' '$1 == "WAIT" { printf "%s%s (%s has waited %s with no CPU)", (n++ ? "; " : ""), $3, $5, $4 }')
  if [ -n "$line" ]; then note 2 "A session is probably waiting for you: $line. An agent cannot type a password or click a prompt, so it sits there until you answer or close it." "$(echo "$SCAN" | awk -F'\t' '$1 == "WAIT" { if (!($3 in s)) { s[$3] = 1; n++; l = l (n > 1 ? ", " : "") $3; c = $5 } } END { if (n == 1) printf "%s is waiting for you to answer %s", l, c; else printf "%d agents are waiting for you: %s", n, l }')"; fi
  line=$(versions_report)
  if [ -n "$line" ]; then note 3 "Sessions of the same agent run different versions: $line. A session keeps the build it started with, so older ones miss updates and fixes until restarted." "Some agents run an older version than others: restart those to update"; fi
  if (( SHARED_N > 0 )); then
    note 2 "More than one agent session is working in the same folder: $(echo "$SHARED" | awk -F'\t' '{ printf "%s%s (%d sessions)", (n++ ? ", " : ""), $2, $1 }'). They share its files and build output, so their builds can collide." "$(echo "$SHARED" | awk -F'\t' -v busy="$(collisions | cut -f1 | tr '\n' '/')" 'BEGIN { split(busy, b, "/"); for (i in b) skip[b[i]] = 1 } !($2 in skip) { printf "%s%d agents work in %s", (n++ ? ", " : ""), $1, $2 } END { if (!n) printf "-" }')" "yare-doctor edits"
  fi
  line=$(echo "$FILES" | awk -F'\t' 'NF && $2 >= 2000 { printf "%s%s has %d files open", (n++ ? "; " : ""), $1, $2 }')
  if [ -n "$line" ]; then note 2 "Many open files: $line. Hitting the per-process limit causes 'too many open files' errors." "$(echo "$FILES" | awk -F'\t' 'NF && $2 >= 2000 { printf "%s%s has %d files open", (n++ ? "; " : ""), $1, $2 }')"; fi
  if (( AWAKE_N > 0 )); then note 2 "$(pl "$AWAKE_N" thing things) started by agent sessions $( [ "$AWAKE_N" = 1 ] && echo is || echo are) keeping this ${MACH} from sleeping." "$(pl "$AWAKE_N" program) started by agents $( [ "$AWAKE_N" = 1 ] && echo keeps || echo keep) this ${MACH} awake" "yare-doctor processes"; fi
  if (( LEFT_N > 0 )); then note 2 "$(pl "$LEFT_N" "helper process" "helper processes") $( [ "$LEFT_N" = 1 ] && echo looks || echo look) left over from sessions that ended." "$(pl "$LEFT_N" helper) left behind by $( [ "$LEFT_N" = 1 ] && echo "a closed agent" || echo "closed agents"), $(fmt_size "$(total LEFT "" 4)M")" "yare-doctor cleanup"; fi
  # Slowness that is not the agents' doing: name the busiest background process when it is a known macOS or sync service
  top=$(echo "$SCAN" | awk -F'\t' '$1 == "TOP" && $3 == "-" && $4 >= 15 && $6 ~ /^(mds|mds_stores|mdworker|mdworker_shared|backupd|photoanalysisd|photolibraryd|cloudd|fileproviderd|syspolicyd|trustd|kernel_task|XprotectService|XProtect|Dropbox|OneDrive|Google Drive|MsMpEng|SearchIndexer|TiWorker|tracker-miner|localsearch|baloo_file|packagekitd|updatedb|snapd|kswapd)/' | sort -t"$TAB" -k4 -nr | head -1)
  if [ -n "$top" ]; then
    note 2 "$(echo "$top" | cut -f6) is using $(echo "$top" | cut -f4)% CPU and it is not an agent. If your ${MACH} feels slow, this may be the cause." "$(echo "$top" | cut -f6) uses $(echo "$top" | awk -F'\t' '{ printf "%.0f", $4 }')% of a core, and it is not an agent"
    case $(echo "$top" | cut -f6) in mds*|mdworker*) note 3 "Spotlight indexes folders that agents write into (node_modules, build output). Excluding them in System Settings > Spotlight can help." "Spotlight indexes what agents write; exclude folders in System Settings" ;; esac
  fi
  local cpu_in_use; cpu_in_use=$(awk -v a="${ALL_CPU:-0}" -v c="$CORES" 'BEGIN { printf "%.0f", a / c }')
  if awk -v l="${LOAD:-0}" -v c="$CORES" 'BEGIN { exit !(l / c >= 1.0) }' && (( cpu_in_use < 50 )); then
    note 3 "The load average is high (${LOAD} on $CORES cores) but only ${cpu_in_use}% of the CPU is in use. The ${MACH} is probably waiting on something else, often disk work such as Spotlight or media indexing after a restart, not on the CPU." "The ${MACH} is waiting on something other than the CPU, often the disk"
  fi
  if awk -v l="${LOAD:-0}" -v c="$CORES" 'BEGIN { exit !(l / c >= 1.0) }' && (( cpu_in_use >= 50 )); then
    local who="" tn tc to tk
    top=$(echo "$SCAN" | awk -F'\t' '$1 == "TOP" { k = $3 SUBSEP $6; c[k]++; cpu[k] += $4; own[k] = $3; nm[k] = $6 } END { for (k in c) printf "%s\t%.1f\t%s\t%d\n", nm[k], cpu[k], own[k], c[k] }' | sort -t"$TAB" -k2 -nr | head -1)
    if [ -n "$top" ]; then
      IFS=$'\t' read -r tn tc to tk <<< "$top"
      who=" The biggest CPU user is $tn"
      if (( tk > 1 )); then who="$who ($tk processes)"; fi
      who="$who at ${tc}% of a core ($( [ "$to" = - ] && echo "not an agent" || echo "started by $to"))."
    fi
    note 2 "The ${MACH} is overloaded: ${cpu_in_use}% of the CPU is in use and its load is ${LOAD} on $CORES cores (1.0 per core means fully busy).$who" "The ${MACH} is overloaded: load ${LOAD} on $CORES cores" "yare-doctor processes"
  fi
  top=$(echo "$SCAN" | awk -F'\t' '$1 == "MEM" && tolower($5) ~ /virtualization\.virtualmachine|qemu-system|com\.docker|docker desktop|vmmem|orbstack|colima|limactl|utm|prl_vm_app|virtualboxvm|krunkit/' | sort -t"$TAB" -k4 -nr | head -1)
  if [ -n "$top" ]; then
    local vmmb; vmmb=$(echo "$top" | cut -f4)
    note "$( (( vmmb >= 8192 )) && echo 2 || echo 3 )" "A virtual machine ($(echo "$top" | cut -f5)) holds $(fmt_size "${vmmb}M") of memory. Containers and VMs that agents start live inside it, so it is a common reason memory runs out." "$(echo "$top" | cut -f5) holds $(fmt_size "${vmmb}M") of memory (a virtual machine)"
  fi
  if [ "$ENERGY" = low ]; then note 2 "Low power mode is on. The system slows CPU-heavy work such as builds in that mode." "-"; fi
  if [[ ${DISK:-99} =~ ^[0-9]+$ ]] && (( ${DISK:-99} < 20 )); then note 2 "Only ${DISK} GB of disk is free. Builds, swap and caches can fail or slow down when the disk is this full." "Only ${DISK} GB of disk is free" "yare-doctor disk"; fi
  if (( ${F_MAX:-0} > 0 && ${F_OPEN:-0} * 100 / ${F_MAX:-1} >= 60 )); then note 2 "The ${MACH} has ${F_OPEN} files open out of a limit of ${F_MAX}. Agents and file watchers can hit that limit (errors like 'too many open files')." "${F_OPEN} of ${F_MAX} files are open: expect 'too many open files'"; fi
  if (( ${P_MAX:-0} > 0 && ${P_NOW:-0} * 100 / ${P_MAX:-1} >= 60 )); then note 2 "${P_NOW} processes are running out of a limit of ${P_MAX}. New processes can fail to start near the limit." "${P_NOW} of ${P_MAX} processes are running: new ones may fail to start"; fi
  if [[ ${GPU:-0} =~ ^[0-9]+$ ]] && (( ${GPU:-0} >= 70 )); then note 3 "The GPU is ${GPU}% busy (${GPU_GB:-?} GB in use). Local models, screen recording and GPU-heavy apps compete for it." "-"; fi
  if [ "${PSRC:-}" = battery ]; then note 3 "The ${MACH} is on battery${BATT:+ (${BATT}%)}. Builds and agents drain it fast, and the system may slow them down." "-"; fi
  line=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" && $14 > 0 { printf "%s%s runs %d nested agent process(es)", (n++ ? "; " : ""), $2, $14 }')
  if [ -n "$line" ]; then note 3 "Agents inside agents (parallel workers): $line." "-"; fi
  if (( IDLE_N > 0 && IDLE_MB >= 100 )); then
    note 3 "$(pl "$IDLE_N" "helper process" "helper processes") inside agent sessions $( [ "$IDLE_N" = 1 ] && echo has || echo have) been alive over 30 minutes and barely used any CPU, holding $IDLE_MB MB. (MCP servers waiting for requests look like this too, so it is not always a problem.)" "-"
  fi
  top=$(echo "$SCAN" | awk -F'\t' '$1 == "DUP"' | sort -t"$TAB" -k3 -nr | head -1)
  if [ -n "$top" ]; then
    note 3 "The same helper was started $(echo "$top" | cut -f3) times across $(pl "$(echo "$top" | cut -f5)" place places) inside agent sessions: $(echo "$top" | cut -f2) ($(echo "$top" | cut -f4) MB in total). Often that is one tool per session, which adds up." "-"
  fi
  if (( PORT_N > 0 )); then note 3 "Agent sessions (or things they left behind) are holding $(pl "$PORT_N" "listening port") open. A new dev server on the same port can fail." "-"; fi
  if (( SESS_N > 0 )); then
    note 3 "$(pl "$SESS_N" "agent session") $( [ "$SESS_N" = 1 ] && echo is || echo are) running. $( [ "$SESS_N" = 1 ] && echo "It and the app it runs in" || echo "Together they and the apps they run in") use about $(cpu_txt "$UN_PTS") and $(fmt_size "${AG_MB}M") of memory (agent processes alone: $(cpu_txt "$AG_CPU"))." "-"
  fi
  if [ -z "$NOTES" ]; then note 4 "Nothing stands out right now. Run it again while an agent is working hard." "-"; fi
}

# ---- terminal styling: colour only on a terminal (and when NO_COLOR is unset); plain text when piped ----
# On a 256-colour terminal (almost every Mac terminal) it uses a soft palette, gradient gauges, coloured status dots and severity pills.
# On an 8-colour terminal it falls back to the basic colours. Piped, or with NO_COLOR set, everything is plain text.
setup_ui() {
  COLS=${COLUMNS:-}; [[ $COLS =~ ^[0-9]+$ ]] || COLS=$(tput cols 2>/dev/null || echo 100); [[ $COLS =~ ^[0-9]+$ ]] || COLS=100
  if (( COLS > 110 )); then COLS=110; fi
  if (( COLS < 80 )); then COLS=80; fi
  ON=0; P256=0
  EMPC=238; B=""; D=""; R=""; Y=""; G=""; C=""; U=""; X=""; CM=""; CB=""; CO=""; CP=""; CK=""
  PILL_R=""; PILL_Y=""; PILL_C=""; PILL_G=""; PILL_B=""
  if [ "$COLOR" = 1 ] || { [ "$COLOR" = auto ] && [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; }; then ON=1; fi
  if (( ON )); then
    local e=$'\033'
    case "${TERM:-}" in *256*) P256=1 ;; esac
    if [ -n "${COLORTERM:-}" ] || [ -n "${TERM_PROGRAM:-}" ] || [ -z "${TERM:-}" ] || { [ "$COLOR" = 1 ] && [ "${TERM:-}" = dumb ]; }; then P256=1; fi
    B="${e}[1m"; D="${e}[2m"; U="${e}[4m"; X="${e}[0m"
    # Two colours that always mean the same: blue is agents, orange is you or something worth a look. Red is "act now". The rest is text.
    if (( P256 )) && [ "$THEME" = light ]; then R="${e}[38;5;160m"; Y="${e}[38;5;166m"; CM="${e}[38;5;26m"; EMPC=250; D="${e}[38;5;242m"
    elif (( P256 )); then R="${e}[38;5;203m"; Y="${e}[38;5;208m"; CM="${e}[38;5;75m"; EMPC=238; D="${e}[38;5;245m"
    else R="${e}[31m"; Y="${e}[33m"; CM="${e}[34m"; fi
    PILL_R="$B$R"; PILL_Y="$B$Y"; PILL_B="$B$CM"; PILL_C="$D"; PILL_G="$B"
  fi
  local loc="${LC_ALL:-${LC_CTYPE:-${LANG:-}}}"
  if [ "${ASCII:-0}" = 1 ]; then loc=C; fi
  case "$loc" in
    *UTF-8*|*utf-8*|*UTF8*|*utf8*) FULL="■"; EMPTY="·"; DOT="●"; RUL="─"; ELL="…"; MID="·"; OK="✓"; NO="✗"; ARR="↳"; ARW="→"; SPARKS="▁ ▂ ▃ ▄ ▅ ▆ ▇ █" ;;
    *) FULL="#"; EMPTY="."; DOT="*"; RUL="-"; ELL="~"; MID="|"; OK="ok"; NO="X"; ARR=">"; ARW="->"; SPARKS="_ . , : - = + #" ;;
  esac
}
uawk() { awk -v ON="$ON" -v P256="$P256" -v ELL="$ELL" -v FULL="$FULL" -v EMPTY="$EMPTY" -v RED="$R" -v YEL="$Y" -v GRN="$G" -v CYA="$C" -v MAG="$CM" -v BLU="$CB" -v ORG="$CO" -v PNK="$CP" -v GRY="$CK" \
  -v PLR="$PILL_R" -v PLY="$PILL_Y" -v PLC="$PILL_C" -v PLG="$PILL_G" -v PLB="$PILL_B" -v DIM="$D" -v BLD="$B" -v UND="$U" -v RST="$X" -v W="$COLS" -v RUL="$RUL" -v DOT="$DOT" -v ARR="$ARR" -v MID="$MID" -v SPARKS="$SPARKS" -v EMPC="$EMPC" -v NC="$CORES" "$@"; }
AWKLIB='
# awk counts bytes, so cutting a name with accents or CJK characters could split a character in two and print garbage.
# These count and cut whole UTF-8 characters instead (a character is one lead byte plus its continuation bytes 0x80-0xBF).
function u8init(   i) { if (U8) return; U8 = 1; for (i = 128; i < 256; i++) BV[sprintf("%c", i)] = i }
function ulen(s,   i, n, b) {
  if (s !~ /[^ -~]/) return length(s)
  u8init(); n = 0
  for (i = 1; i <= length(s); i++) { b = BV[substr(s, i, 1)] + 0; if (b < 128 || b >= 192) n++ }
  return n
}
function ucut(s, k,   i, n, b, e) { # the first k characters of s
  if (s !~ /[^ -~]/) return substr(s, 1, k)
  u8init(); n = 0; e = length(s)
  for (i = 1; i <= length(s); i++) { b = BV[substr(s, i, 1)] + 0; if (b < 128 || b >= 192) { if (n == k) { e = i - 1; break } n++ } }
  return substr(s, 1, e)
}
function fit(s, w) { if (ulen(s) <= w) return s; return ucut(s, w - 1) ELL }
function rp(s, w,   t, n) { t = fit(s, w); n = w - ulen(t); return (n > 0 ? sprintf("%" n "s", "") : "") t }
function pad(s, w,   t, n) { t = fit(s, w); n = w - ulen(t); return t (n > 0 ? sprintf("%" n "s", "") : "") }
function c256(n, fb) { if (!ON) return ""; return P256 ? sprintf("%c[38;5;%dm", 27, n) : sprintf("%c[%dm", 27, fb) }
function gcol(f) { return (f < 0.75) ? MAG : (f < 0.9) ? YEL : RED }
function emp() { return c256(EMPC, 2) }
function bar(f, w,   n, i, o, e) { if (f < 0) f = 0; if (f > 1) f = 1; n = int(f * w + 0.5); o = ""; e = ""; for (i = 1; i <= n; i++) o = o FULL; for (; i <= w; i++) e = e EMPTY; return o (e == "" ? "" : emp() e RST) }
function gbar(f, w,   n, i, o, e) { if (f < 0) f = 0; if (f > 1) f = 1; n = int(f * w + 0.5); o = ""; e = ""; for (i = 1; i <= n; i++) o = o gcol(i / w) FULL; for (; i <= w; i++) e = e EMPTY; return o RST (e == "" ? "" : emp() e RST) }
function heat(v, w, c) { return (v + 0 >= c) ? YEL : "" }
function lvl(v, w, c) { return (v + 0 >= c) ? 2 : (v + 0 >= w) ? 1 : 0 }
function lcol(l) { return (l >= 2) ? RED : (l == 1) ? YEL : "" }
function chip(l, a, b, c,   t) { t = (l >= 2) ? c : (l == 1) ? b : a; return lcol(l) DOT RST " " lcol(l) BLD pad(t, 12) RST }
function pill(k, t) { return ((k == "r") ? PLR : (k == "y") ? PLY : (k == "c") ? PLC : (k == "b") ? PLB : PLG) t RST }
function mb(v) { return (v >= 1024) ? sprintf("%.1f GB", v / 1024) : sprintf("%d MB", v) }
function scol(l) { return (l ~ /#/) ? MAG : "" }
function paint(s,   o) { # agent sessions in blue, the rest as it is
  if (!ON) return s
  o = ""
  while (match(s, /[a-z][a-z-]*#[0-9]+/)) { o = o substr(s, 1, RSTART - 1) MAG substr(s, RSTART, RLENGTH) RST; s = substr(s, RSTART + RLENGTH) }
  return o s
}
function cpu_of(v,   p) { p = v / (NC > 0 ? NC : 1); return (p < 0.05) ? "0%" : (p < 9.95) ? sprintf("%.1f%%", p) : sprintf("%d%%", p + 0.5) }
function spark(vals, mx,   n, a, i, g, ng, o, k) {
  ng = split(SPARKS, g, " "); n = split(vals, a, " "); o = ""
  if (mx < 1) mx = 1
  for (i = 1; i <= n; i++) { k = int(a[i] / mx * (ng - 1) + 0.5) + 1; if (k < 1) k = 1; if (k > ng) k = ng; o = o gcol((k - 1) / (ng - 1)) g[k] }
  return o RST
}
function pl(n, one, many) { return n (n == 1 ? " " one : " " many) }
function wrap(s, w, ind,   n, a, i, line, out) {
  n = split(s, a, " "); line = ""; out = ""
  for (i = 1; i <= n; i++) {
    if (line != "" && ulen(line) + 1 + ulen(a[i]) > w) { out = out line "\n" ind; line = a[i] }
    else line = (line == "" ? a[i] : line " " a[i])
  }
  return out line
}
'
fmt_size() { echo "$1" | awk '/G/ { v = $1; sub(/G/, "", v); printf "%.1f GB", v; next } { v = $1; sub(/M/, "", v); v = v + 0; if (v >= 1024) printf "%.1f GB", v / 1024; else printf "%d MB", v }'; }
pl() { if [ "$1" = 1 ]; then echo "$1 $2"; else echo "$1 ${3:-${2}s}"; fi; }
# CPU in the unit Activity Monitor uses (100% = one core), plus the share of the whole Mac so the two are never confused
cpu_txt() { awk -v p="$1" -v c="$CORES" 'BEGIN { m = p / c; printf "%.0f%% of one core (%s%% of the whole '"$MACH"')", p, (m < 10 ? sprintf("%.1f", m) : sprintf("%.0f", m)) }'; }
fmt_k() { awk -v n="$1" 'BEGIN { if (n >= 1000) printf "%.1fk", n / 1000; else printf "%d", n }'; }

rule() { local s; s=$(printf '%*s' "$COLS" ''); printf '%s%s%s\n' "$D" "${s// /$RUL}" "$X"; }
banner() { printf '%syare-doctor%s  %s%s%s\n' "$B" "$X" "$D" "$1" "$X"; }
# a heading: "AGENT SESSIONS" is written as "Agent sessions"
heading() { printf '%s' "$1" | awk '{ s = tolower($0); s = toupper(substr(s, 1, 1)) substr(s, 2); n = split(s, w, " "); o = ""
  for (i = 1; i <= n; i++) { k = w[i]; if (tolower(k) ~ /^(cpu|mcp|pc)$/) k = toupper(k); if (k == "mac") k = "Mac"; o = o (i > 1 ? " " : "") k }; print o }'; }
# each section gets its own accent colour
section() {
  printf '\n  %s%s%s' "$B" "$(heading "$1")" "$X"
  if [ -n "${2:-}" ] && [ "${TABMODE:-0}" != 1 ]; then printf '  %s%s%s' "$D" "$2" "$X"; fi
  printf '\n'
}

# the one-line answer. It counts exactly the lines listed below it (a finding whose short line is "-" is not listed)
verdict() {
  uawk -v a="$(notes_at 1 | wc -l | tr -d ' ')" -v l="$(notes_at 2 | wc -l | tr -d ' ')" -v k="$(notes_at 3 | wc -l | tr -d ' ')" -v ns="$SESS_N" "$AWKLIB"'BEGIN {
    more = (k > 0) ? ", " k " to know about" : ""
    if (a > 0) h = RED BLD pl(a, "thing", "things") " to fix now" RST (l > 0 ? ", " l " to look at" : "") more
    else if (l > 0) h = YEL BLD pl(l, "thing", "things") " to look at" RST more
    else h = BLD "All good" RST (k > 0 ? ", " pl(k, "thing", "things") " to know about" : "")
    print "  " h ". " (ns == 0 ? "No coding agent is running." : MAG pl(ns, "agent", "agents") RST " running.") }'
}
notes_at() { printf '%s' "$NOTES" | awk -F'\t' -v l="$1" '$1 == l && $3 != "-"'; } # the findings of one level that screens list
has_notes() { [ -n "$(notes_at 1; notes_at 2; notes_at 3)" ]; }

# one line per problem: what it is, and in a column of its own the command that helps (under it when it does not fit)
print_notes() {
  { notes_at 1; notes_at 2; notes_at 3; } | uawk -F'\t' "$AWKLIB"'
    { n++; lv[n] = $1; t[n] = ($3 != "") ? $3 : $2; f[n] = $4 }
    END {
      room = W - 5
      for (i = 1; i <= n; i++) if (f[i] != "" && ulen(t[i]) + 3 + ulen(f[i]) <= room && ulen(t[i]) > col) col = ulen(t[i])
      for (i = 1; i <= n; i++) {
        c = (lv[i] == 1) ? RED : (lv[i] == 2) ? YEL : DIM
        d = (ON || lv[i] == 2) ? DOT : (lv[i] == 1) ? "!" : MID
        m = split(wrap(t[i], room, ""), L, "\n")
        beside = (f[i] != "" && m == 1 && ulen(t[i]) <= col && col + 3 + ulen(f[i]) <= room)
        for (j = 1; j <= m; j++) printf "  %s%s%s %s%s\n", c, (j == 1 ? d : " "), RST, paint(beside ? pad(L[j], col) : L[j]), (beside ? "   " DIM f[i] RST : "")
        if (f[i] != "" && !beside) printf "    %s%s%s\n", DIM, f[i], RST
      }
    }'
}

# ---- the machine at a glance ----
# CPU and memory as two bars, split into agents (blue) and everything else, and only the other facts that matter right now
dash() {
  local swmb; swmb=$(echo "${SWAP:-0M}" | awk '/G/ { v = $1; sub(/G/, "", v); print v * 1024; next } { v = $1; sub(/M/, "", v); print v + 0 }')
  uawk -v all="${ALL_CPU:-0}" -v ag="${AG_CPU:-0}" -v free="${FREE:-100}" -v agmb="${AG_MB:-0}" -v gb="$MEM_GB" -v swmb="$swmb" -v disk="${DISK:-}" -v bat="$([ "${PSRC:-}" = battery ] && echo "${BATT:-}")" -v low="$ENERGY" -v gpu="${GPU:-}" -v ns="${SESS_N:-0}" "$AWKLIB"'
  function split_(f, g, w,   i, o, a, n) { # f of the bar is used, g of that by agents
    if (f > 1) f = 1; if (g > f) g = f; n = int(f * w + 0.5); a = int(g * w + 0.5); if (g > 0.004 && a == 0) { a = 1; if (n < 1) n = 1 }; o = MAG
    for (i = 1; i <= w; i++) { if (i == a + 1) o = o RST; if (i == n + 1) o = o emp(); o = o (i <= n ? FULL : EMPTY) }
    return o RST
  }
  BEGIN {
    w = 40; c = all / NC; if (c > 100) c = 100; m = 100 - free
    printf "  %s %s %s%4d%%%s%s\n", pad("CPU", 8), split_(c / 100, ag / NC / 100, w), (c >= 90 ? YEL BLD : BLD), c + 0.5, RST, (ns > 0 ? "  " DIM "agents " RST MAG cpu_of(ag) RST : "")
    # swap is left out when the list below already says that memory is short
    printf "  %s %s %s%4d%%%s%s%s\n", pad("Memory", 8), split_(m / 100, (gb > 0 ? agmb / 1024 / gb : 0), w), (m >= 90 ? YEL BLD : BLD), m, RST, (ns > 0 ? "  " DIM "agents " RST MAG mb(agmb) RST : ""), (swmb >= 1024 && !(swmb >= 2048 && free < 30) ? DIM ", swap " RST mb(swmb) : "")
    s = ""
    if (disk != "" && disk + 0 < 50 && disk + 0 >= 20) s = s ", " disk " GB of disk free"
    if (bat != "") s = s ", " (bat + 0 < 20 ? YEL : "") "on battery at " bat "%" RST
    if (low == "low") s = s ", " YEL "low power mode" RST
    if (gpu != "" && gpu + 0 >= 50) s = s ", GPU " gpu "%"
    if (s != "") printf "  %s %s\n", pad("", 8), substr(s, 3)
  }'
}

# ---- tables ----
# what a session is doing, in a word or two; used by the agents table and by the tree
DOINGLIB='
function doing_read() {
  if ($1 == "NOW") { now[$2] = $6; nowc[$2] = $4 }
  else if ($1 == "WAIT") wt[$3] = 1
  else if ($1 == "BLIST") { if ($3 == "-") { yc += $4; if ($5 + 0 >= ya) { ya = $5 + 0; yn = $7; yt = $6 } } else if (!($3 in bl) || $5 + 0 > ba[$3]) { bl[$3] = $7 " " $6; ba[$3] = $5 + 0 } }
}
function doing(s, forgot, quiet, last, listed,   d, x) { # sets DC to the colour
  DC = ""
  if (s in wt) { DC = YEL; return "waiting for you" }
  if (s in bl) return "building: " bl[s]
  if (forgot == 1) { DC = YEL; return listed ? "idle" : "looks forgotten" }
  if ((s in now) && nowc[s] >= 1) { x = s; sub(/#.*/, "", x); return (now[s] == x) ? "working" : now[s] }
  if (quiet >= 0 && quiet < 30) return "working"
  DC = DIM
  if (quiet >= 60) { x = last; sub(/ ago/, "", x); return "idle for " x }
  return "idle"
}
function details(s, folder, branch, mcp, nest, stop, idn, idm, host,   x) {
  x = folder
  if (branch != "") x = x (x == "" ? "branch " : " on ") branch
  if (host != "-" && host != "") x = x ", in " host
  if (mcp > 0) x = x ", " pl(mcp, "MCP server", "MCP servers")
  if (nest > 0) x = x ", " pl(nest, "nested agent", "nested agents")
  if (stop > 0) x = x ", " stop " suspended"
  if (idn > 0) x = x ", " pl(idn, "idle helper", "idle helpers") " holding " mb(idm)
  sub(/^, /, "", x); return x
}
'
# One row per agent, and one for you: who is doing what right now. $1 = how many rows, $2 = 1 for a line of details under each,
# $3 = 1 when the list of findings is on the same screen (it then says which ones look forgotten)
sessions_table() {
  if (( SESS_N == 0 )); then printf '  %sNo coding agent is running.%s\n' "$D" "$X"; return; fi
  uawk -F'\t' -v lim="${1:-999}" -v more="${2:-0}" -v listed="${3:-0}" "$AWKLIB$DOINGLIB"'
    FNR == 1 { fi++ }
    fi == 1 { if (NF == 2) { n = split($2, a, "/"); fold[$1] = a[n] } next }
    fi == 2 { br[$1] = $2; next }
    $1 == "SESS" { l[++ns] = $2; root[$2] = $3; open[$2] = $4; cpu[$2] = $6; mem[$2] = $7; idn[$2] = $9; idm[$2] = $10; forgot[$2] = $12; stop[$2] = $13; nest[$2] = $14; host[$2] = $15; quiet[$2] = $16; last[$2] = $18; next }
    $1 == "MCPS" { mcp[$2] = $3; next }
    { doing_read() }
    END {
      AW = 8; for (i = 1; i <= ns && i <= lim; i++) { s = l[i]; if (ulen(s) > AW) AW = ulen(s); f = (root[s] in fold) ? fold[root[s]] : ""; if (f != "" && ulen(f) > FW) FW = ulen(f) }
      if (AW > 14) AW = 14
      if (FW > 0 && FW < 6) FW = 6
      most = W - 52 - AW; if (most > 18) most = 18; if (FW > most) FW = most
      FC = FW ? FW + 2 : 0
      DW = W - 2 - AW - 2 - FC - 6 - 2 - 8 - 2 - 7 - 1; if (DW > 30) DW = 30
      print "  " DIM pad("Agent", AW) "  " (FW ? pad("Folder", FW) "  " : "") pad("Doing", DW) rp("CPU", 6) "  " rp("Memory", 8) "  " rp("Open", 7) RST
      for (i = 1; i <= ns && i <= lim; i++) { s = l[i]; f = (root[s] in fold) ? fold[root[s]] : ""
        d = doing(s, forgot[s], quiet[s], last[s], listed)
        print "  " MAG pad(s, AW) RST "  " (FW ? pad(f, FW) "  " : "") DC pad(d, DW) RST rp(cpu_of(cpu[s]), 6) "  " heat(mem[s], 1500, 4000) rp(mb(mem[s]), 8) RST "  " DIM rp(open[s], 7) RST
        if (more + 0) { x = details(s, "", (root[s] in br) ? br[root[s]] : "", mcp[s], nest[s], stop[s], idn[s], idm[s], host[s]); if (x != "") print "    " DIM fit(x, W - 6) RST } }
      if (ns > lim) print "  " DIM "and " (ns - lim) " more on the Agents tab" RST
      if (yn != "") print "  " YEL pad("You", AW) RST "  " (FW ? pad("", FW) "  " : "") pad("building: " yn " " yt, DW) rp(cpu_of(yc), 6)
    }' <(printf '%s\n' "$FOLDERS") <(printf '%s\n' "$BRANCHES") <(echo "$SCAN")
}

apps_table() {
  local ap; ap=$(echo "$SCAN" | awk -F'\t' '$1 == "HOSTAPP"' | sort -t"$TAB" -k4 -nr | head -5)
  [ -n "$ap" ] || return 0
  section "APPS THE AGENTS RUN IN" "with all their windows, yours included"
  echo "$ap" | uawk -F'\t' "$AWKLIB"'BEGIN { NW = W - 46; if (NW > 40) NW = 40; print "  " DIM pad("App", NW) "  " rp("CPU", 6) "  " rp("Memory", 9) "  Agents" RST }
    { print "  " pad($2, NW) "  " rp(cpu_of($4), 6) "  " rp(mb($5), 9) "  " MAG $7 RST }'
}

# One table: the busiest processes and the biggest memory holders, each once. Under it, only what the table does not show:
# programs whose many small copies add up.
procs_table() {
  echo "$SCAN" | uawk -F'\t' "$AWKLIB"'
    $1 == "TOP" { p = $2; own[p] = $3; cpu[p] = $4; mem[p] = $5; nm[p] = $6; next }
    $1 == "MEM" { p = $2; big[p] = 1; if (!(p in nm)) { own[p] = $3; mem[p] = $4; nm[p] = $5; cpu[p] = $6 + 0 } next }
    $1 == "LEFT" { left[$2] = 1; next }
    $1 == "BLIST" { if ($3 == "-") mine[$2] = 1; next }
    $1 == "GRP" { gn[++ng] = $2; gc[ng] = $3; gm[ng] = $4; ga[ng] = $6; next }
    $1 == "DUP" { split($2, w, " "); dup[w[1]] += $3; next }
    function best(by, filter,   k, b) { b = ""; for (k in cnt) if (!(k in pick) && filter[k] && (b == "" || by[k] > by[b] || (by[k] == by[b] && k < b))) b = k; return b }
    END {
      for (p in nm) {
        o = (own[p] != "-") ? own[p] : (p in left) ? "left" : (p in mine) ? "you" : "-"
        k = nm[p] SUBSEP o; cnt[k]++; c[k] += cpu[p]; m[k] += mem[p]; name[k] = nm[p]; who[k] = o
        if (cpu[p] >= 1) busy[k] = 1
        if (p in big) heavy[k] = 1
      }
      for (i = 1; i <= 6; i++) { k = best(c, busy); if (k == "") break; pick[k] = 1; row[++n] = k }
      for (i = 1; i <= 4; i++) { k = best(m, heavy); if (k == "") break; pick[k] = 1; row[++n] = k }
      for (i = 2; i <= n; i++) { t = row[i]; for (j = i - 1; j > 0 && (c[row[j]] < c[t] || (c[row[j]] == c[t] && m[row[j]] < m[t])); j--) row[j + 1] = row[j]; row[j + 1] = t }
      NW = W - 46; if (NW > 34) NW = 34
      if (!n) print "  " DIM "Nothing is using more than 1% of a core." RST
      else print "  " DIM pad("Process", NW) "  " rp("CPU", 6) "  " rp("Memory", 9) "  " "Started by" RST
      for (i = 1; i <= n; i++) { k = row[i]; o = who[k]; shown[name[k]] += cnt[k]
        by = (o == "-") ? DIM "not an agent" RST : (o == "you") ? YEL "you" RST : (o == "left") ? YEL "a closed agent" RST : MAG o RST
        print "  " pad(name[k] (cnt[k] > 1 ? " x" cnt[k] : ""), NW) "  " rp(cpu_of(c[k]), 6) "  " rp(mb(m[k]), 9) "  " by }
      for (i = 2; i <= ng; i++) for (j = i; j > 1 && gm[j] > gm[j - 1]; j--) { t = gn[j]; gn[j] = gn[j-1]; gn[j-1] = t; t = gc[j]; gc[j] = gc[j-1]; gc[j-1] = t; t = gm[j]; gm[j] = gm[j-1]; gm[j-1] = t; t = ga[j]; ga[j] = ga[j-1]; ga[j-1] = t }
      h = 0
      for (i = 1; i <= ng && h < 5; i++) {
        if (shown[gn[i]] >= gc[i] || dup[gn[i]] >= gc[i]) continue
        if (!h++) printf "\n  %sMany copies add up%s\n  %s%s  %s  %s  %s%s\n", BLD, RST, DIM, pad("Program", NW), rp("Copies", 6), rp("Memory", 9), "In agents", RST
        print "  " pad(gn[i], NW) "  " rp(gc[i], 6) "  " rp(mb(gm[i]), 9) "  " (ga[i] > 0 ? MAG ga[i] " of " gc[i] RST : DIM "none" RST) }
    }'
}

footer() {
  if (( SHARE )); then section "PASTE-ABLE SUMMARY" "counts only: no paths, user names or commands"; echo "$1"; fi
  local age_days; age_days=$(( ( $(date +%s) - $(if [ "$OS" = mac ]; then date -j -f %Y-%m-%d "$RELEASED" +%s; else date -d "$RELEASED" +%s; fi 2>/dev/null || date +%s) ) / 86400 ))
  if (( age_days > 120 )); then printf '\n  %sThis copy is %s days old (version %s). Newer versions detect more agents: https://github.com/Yare-Org/yare-doctor%s\n' "$D" "$age_days" "$VERSION" "$X"; fi
  printf '\n  %sNext: yare-doctor week, today, cleanup, worktrees, help%s\n' "$D" "$X"
  printf '  %sYare, an early prototype Mac app so agents take turns:%s\n  %s%s%s\n' "$D" "$X" "$D" "$LINK" "$X"
}

sec_helpers() {
  (( DUP_N > 0 )) || return 0
  section "THE SAME HELPER, STARTED MANY TIMES"
  echo "$SCAN" | awk -F'\t' '$1 == "DUP"' | sort -t"$TAB" -k3 -nr | head -5 | uawk -F'\t' "$AWKLIB"'{ print "  " pad($2, 34) "  " rp($3 " copies", 10) "  " rp(mb($4), 8) "  " DIM "in " pl($5, "session", "sessions") RST }'
}
sec_ports() {
  (( PORT_N > 0 )) || return 0
  section "PORTS IN USE"
  echo "$PORTS" | uawk -F'\t' "$AWKLIB"'{ print "  " BLD pad($2, 6) RST "  " pad($1, 20) "  " ($3 == "leftover" ? YEL "left behind" RST : MAG $3 RST) }'
}
sec_awake() {
  [ -n "$AWAKE" ] || return 0
  section "KEEPING THIS $(echo "$MACH" | tr a-z A-Z) AWAKE"
  echo "$AWAKE" | uawk -F'\t' "$AWKLIB"'NF { k = $1 SUBSEP $4; if (k in seen) next; seen[k] = 1; print "  " pad($1, 20) "  " DIM pad($3, 10) RST "  " ($4 == "-" ? DIM "not an agent" RST : MAG $4 RST) }'
}
machine_line() { echo "${OSINFO#*, }, $CORES cores, $MEM_GB GB, ${OSINFO%%,*}"; }
processes_mode() {
  prepare; banner "processes $MID $(machine_line)"
  echo; procs_table; sec_helpers; apps_table; sec_ports; sec_awake
}
snapshot() {
  prepare

  if (( JSON )); then
    local sj; sj=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" { split($2, ag, "#"); printf "%s{\"label\":\"%s\",\"agent\":\"%s\",\"pid\":%d,\"processes\":%d,\"cpu_percent\":%s,\"memory_mb\":%d,\"cpu_minutes\":%d,\"idle_helpers\":%d,\"builds\":%d,\"looks_forgotten\":%s,\"host\":\"%s\",\"age_seconds\":%d}", (n++ ? "," : ""), $2, ag[1], $3, $5, $6, $7, $8, $9, $11, ($12 == 1 ? "true" : "false"), $15, $19 }')
    local ukj; ukj=$(echo "$SCAN" | awk -F'\t' '$1 == "UNK" { printf "%s{\"name\":\"%s\",\"pid\":%d,\"age\":\"%s\"}", (n++ ? "," : ""), $2, $3, $4 }')
    local svj; svj=$(echo "$SCAN" | awk -F'\t' '$1 == "SVC" { printf "%s{\"agent\":\"%s\",\"pid\":%d,\"age\":\"%s\",\"memory_mb\":%d}", (n++ ? "," : ""), $2, $3, $4, $5 }')
    local fj; fj=$(printf '%s' "$NOTES" | awk -F'\t' 'NF { t = $2; gsub(/\\/, "\\\\", t); gsub(/"/, "\\\"", t); printf "%s{\"level\":\"%s\",\"text\":\"%s\"}", (n++ ? "," : ""), ($1 == 1 ? "act" : $1 == 2 ? "look" : $1 == 3 ? "info" : "ok"), t }')
    printf '{"version":"%s","macos":"%s","cores":%s,"memory_gb":%s,"load_1m":%s,"swap_used":"%s","agents":%s,"agent_sessions":%s,"agent_cpu_percent_of_machine":%s,"agent_memory_mb":%s,"agent_builds":%s,"other_builds":%s,"possible_leftovers":%s,"idle_helpers":%s,"idle_helper_mb":%s,"repeated_helpers":%s,"ports_held":%s,"possible_runaways":%s,"suspended_or_zombie":%s,"forgotten_sessions":%s,"sleep_locks_by_agents":%s,"shared_folders":%s,"disk_free_gb":%s,"energy_mode":"%s","agent_cpu_percent_with_host_apps":%s,"agent_cpu_points_one_core":%s,"agent_with_host_apps_points_one_core":%s,"gpu_percent":%s,"compressed_memory_gb":%s,"time_machine_running":%s,"hung_builds":%s,"health_score":%s,"health_grade":"%s","reclaimable_mb":%s,"findings":[%s],"sessions":[%s],"services":[%s],"unknown_agents":[%s]}\n' \
      "$VERSION" "$OSINFO" "$CPUS" "$MEM_GB" "${LOAD:-null}" "${SWAP:-?}" "$A_N" "$SESS_N" "$AG_PCT" "$AG_MB" "$B_AGENT" "$B_OWN" "$LEFT_N" "$IDLE_N" "$IDLE_MB" "$DUP_N" "$PORT_N" "$RUN_N" "$STUCK_N" "$FORGOT_N" "$AWAKE_N" "$SHARED_N" "${DISK:-null}" "$ENERGY" "$UN_PCT" "$AG_CPU" "$UN_PTS" "${GPU:-null}" "${COMPR:-null}" "$([ -n "${TM:-}" ] && echo true || echo false)" "$HUNG_N" "$HSCORE" "$HGRADE" "$RECLAIM_MB" "$fj" "$sj" "$svj" "$ukj"
    return
  fi

  banner "$(machine_line)"
  echo
  verdict
  echo
  dash
  if (( SESS_N > 0 )); then section "AGENTS"; sessions_table 999 1 1; fi
  if has_notes; then echo; print_notes; fi
  section "PROCESSES" "measured over about a second"
  procs_table
  sec_helpers
  sec_ports
  sec_awake
  sec_services
  sec_unknown
  installed_line
  footer "$( (( SHARE )) && share_line )"
}

# ---- --watch: a table that fills in as it samples, then the answer: did an agent's build run at the same time as yours? ----
# Two lanes on one time scale, one mark per sample: your builds above, the agents' below. $1, $2 = a 0 or 1 per sample
watch_lanes() {
  uawk -v you="$1" -v ag="$2" "$AWKLIB"'
    function lane(name, v, other, col,   n, a, b, i, k, w, s, on, both) {
      n = split(v, a, " "); split(other, b, " "); w = (n < W - 14) ? n : W - 14; s = ""
      if (n && w * 2 <= W - 14 && n <= 24) k = 2; else k = 1
      for (i = 1; i <= w * k; i++) {
        on = a[int((i - 1) * n / (w * k)) + 1]; both = on && b[int((i - 1) * n / (w * k)) + 1]
        s = s (on ? (both ? YEL : col) FULL : DIM EMPTY) RST
      }
      printf "  %s%-8s%s %s\n", BLD, name, RST, s
    }
    BEGIN { lane("You", you, ag, ""); lane("Agents", ag, you, MAG); if (index(you, "1") && index(ag, "1")) printf "  %-8s %s%s%s %sat the same time%s\n", "", YEL, FULL, RST, DIM, RST }'
}
watch_mode() {
  local samples=$(( WATCH_SECS / INTERVAL )) i taken=0 stop=0 t_start next you_s="" ag_s=""
  local peak_agents=0 peak_ab=0 peak_ob=0 peak_load=0 peak_sess=0 overlap=0 agent_build_samples=0 own_build_samples=0
  local sstat="" squeezed=0 busy=0 rows="" srows="" first_mem="" last_mem=0 allpids="" n0="" roots_first="" roots_all="" roots_last="" prows=""
  local swap_start; swap_start=$(swap_used)
  if (( ! JSON )); then
    banner "watching for ${WATCH_SECS} seconds"
    printf '\n  Build something while your agents work. %sCtrl-C stops early.%s\n\n' "$D" "$X"
    printf '  %s%-9s  %11s  %12s  %11s%s\n' "$D" "Time" "Agents, CPU" "Agent builds" "Your builds" "$X"
  fi
  t_start=$(date +%s)
  trap 'stop=1' INT
  for (( i = 1; i <= samples; i++ )); do
    SCAN=$(scan)
    (( stop )) && break   # Ctrl-C landed in the middle of this sample: leave it out
    local a ab ob l ns allc agc sp
    a=$(total AGENT "" 3); ab=$(total BUILD agent 3); ob=$(total BUILD own 3); l=$(load1); ns=$(count SESS)
    allc=$(total TOT "" 2); agc=$(total TOT "" 4); sp=$(pct "$agc")
    if (( ! JSON )); then
      uawk -v t="$(date +%H:%M:%S)" -v sp="$sp" -v l="${l:-0}" -v cores="$CORES" -v ns="$ns" -v ab="$ab" -v ob="$ob" "$AWKLIB"'BEGIN {
        printf "  %s%-9s%s  %11s  %s%12s%s  %s%11s%s%s\n", DIM, t, RST, sp "%", (ab > 0 ? MAG BLD : DIM), ab, RST, (ob > 0 ? YEL BLD : DIM), ob, RST, (ab > 0 && ob > 0 ? "  " YEL "at the same time" RST : "") }'
    fi
    (( a > peak_agents )) && peak_agents=$a
    (( ns > peak_sess )) && peak_sess=$ns
    (( ab > peak_ab )) && peak_ab=$ab
    (( ob > peak_ob )) && peak_ob=$ob
    if [ -n "${l:-}" ] && (( $(echo "${l:-0} > $peak_load" | bc 2>/dev/null || echo 0) )); then peak_load=$l; fi
    (( ab > 0 )) && agent_build_samples=$((agent_build_samples + 1))
    (( ob > 0 )) && own_build_samples=$((own_build_samples + 1))
    (( ab > 0 && ob > 0 )) && overlap=$((overlap + 1))
    you_s="$you_s $(( ob > 0 ))"; ag_s="$ag_s $(( ab > 0 ))"; taken=$i
    # "busy": the Mac is at 80% or more of its CPU; "squeezed": busy and agents are at least a third of that load
    if awk -v a="$allc" -v g="$agc" -v c="$CORES" 'BEGIN { exit !(a / c >= 80) }'; then
      busy=$((busy + 1))
      if awk -v a="$allc" -v g="$agc" 'BEGIN { exit !(g >= a / 3) }'; then squeezed=$((squeezed + 1)); fi
    fi
    roots_last=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" { print $3 }'); [ -z "$roots_first" ] && roots_first=$roots_last
    roots_all="${roots_all}${roots_last}"$'\n'
    prows="${prows}$(echo "$SCAN" | awk -F'\t' '$1 == "MEM" { print $2 "\t" $3 "\t" $4 "\t" $5 }')"$'\n'
    rows="${rows}${allc} ${agc}"$'\n'
    srows="${srows}$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" { print $3, $2, $6, $7 }')"$'\n'
    sstat="${sstat}$(echo "$SCAN" | awk -F'\t' -v i="$i" '$1 == "SESS" { print i "\t" $3 "\t" $2 "\t" $6 "\t" $7 }')"$'\n'
    last_mem=$(total TOT "" 5); [ -z "$first_mem" ] && first_mem=$last_mem
    local pl; pl=$(echo "$SCAN" | awk -F'\t' '$1 == "MAP" && $3 != "leftover" { print $2 }')
    allpids="${allpids}${pl}"$'\n'; [ -z "$n0" ] && n0=$(echo "$pl" | awk 'NF { n++ } END { print n + 0 }')
    # Samples start INTERVAL seconds apart, however long each one takes, so a 60 second watch takes about 60 seconds
    if (( i < samples )); then next=$(( t_start + i * INTERVAL - $(date +%s) )); (( next > 0 )) && sleep "$next"; fi
    (( stop )) && break
  done
  trap - INT
  if (( taken == 0 )); then echo "Stopped before the first sample." >&2; exit 130; fi
  (( stop && ! JSON )) && printf '\n'
  samples=$taken; WATCH_SECS=$(( taken * INTERVAL ))
  gather
  local swap_end; swap_end=$(swap_used)
  local ov_s=$(( overlap * INTERVAL )) ab_s=$(( agent_build_samples * INTERVAL )) ob_s=$(( own_build_samples * INTERVAL ))
  local sq_s=$(( squeezed * INTERVAL )) busy_s=$(( busy * INTERVAL ))
  local mins; mins=$(echo "$rows" | awk -v iv="$INTERVAL" 'NF { all += $1; ag += $2 } END { printf "%.1f %.1f", ag / 100 * iv / 60, (all - ag) / 100 * iv / 60 }')
  local ag_min=${mins% *} oth_min=${mins#* }
  local grow; grow=$(echo "$srows" | awk 'NF { if (!($1 in f)) { f[$1] = $4; nm[$1] = $2 } l[$1] = $4 } END { for (p in l) { d = l[p] - f[p]; if (d > m) { m = d; b = nm[p] " (pid " p ")" } } if (m >= 50) printf "%s +%d MB", b, m }')
  local newp; newp=$(echo "$allpids" | sort -u | awk -v n0="${n0:-0}" 'NF { n++ } END { v = n - n0; print (v > 0 ? v : 0) }')
  local started ended n_first n_last
  n_first=$(echo "$roots_first" | awk 'NF { n++ } END { print n + 0 }'); n_last=$(echo "$roots_last" | awk 'NF { n++ } END { print n + 0 }')
  started=$(echo "$roots_all" | sort -u | awk 'NR == FNR { f[$1] = 1; next } NF && !($1 in f) { n++ } END { print n + 0 }' <(echo "$roots_first") -)
  ended=$(echo "$roots_all" | sort -u | awk 'NR == FNR { l[$1] = 1; next } NF && !($1 in l) { n++ } END { print n + 0 }' <(echo "$roots_last") -)
  local pgrow; pgrow=$(printf '%s' "$prows" | awk -F'\t' 'NF { if (!($1 in f)) { f[$1] = $3; nm[$1] = $4; ow[$1] = $2 } l[$1] = $3 } END { for (p in l) { d = l[p] - f[p]; if (d > m) { m = d; b = nm[p] " (" (ow[p] == "-" ? "not an agent" : "started by " ow[p]) ")" } } if (m >= 100) printf "%s grew by %d MB", b, m }')
  LOAD=$peak_load; SWAP=$swap_end; B_AGENT=$peak_ab; B_OWN=$peak_ob
  if (( JSON )); then
    printf '{"version":"%s","watch_seconds":%s,"peak_agents":%s,"peak_sessions":%s,"peak_agent_builds":%s,"peak_other_builds":%s,"seconds_agent_builds_overlapped_other_builds":%s,"seconds_with_agent_builds":%s,"seconds_with_other_builds":%s,"seconds_machine_busy":%s,"seconds_squeezed_by_agents":%s,"agent_cpu_minutes":%s,"other_cpu_minutes":%s,"agent_memory_mb_start":%s,"agent_memory_mb_end":%s,"sessions_started":%s,"sessions_ended":%s,"new_processes_seen":%s,"peak_load_1m":%s,"swap_used_start":"%s","swap_used_end":"%s"}\n' \
      "$VERSION" "$WATCH_SECS" "$peak_agents" "$peak_sess" "$peak_ab" "$peak_ob" "$ov_s" "$ab_s" "$ob_s" "$busy_s" "$sq_s" "$ag_min" "$oth_min" "${first_mem:-0}" "${last_mem:-0}" "$started" "$ended" "$newp" "${peak_load:-0}" "${swap_start:-?}" "${swap_end:-?}"
    return
  fi
  # The answer first: the rest is detail
  echo
  if (( ov_s > 0 )); then
    printf '  %sYes, you collided.%s You built for ~%ss. An agent was building for ~%ss of that.\n\n' "$PILL_Y" "$X" "$ob_s" "$ov_s"
  elif (( ab_s > 0 && ob_s > 0 )); then
    printf '  %sNo collision.%s You built for ~%ss and agents for ~%ss, never at the same time.\n\n' "$PILL_G" "$X" "$ob_s" "$ab_s"
  elif (( ab_s > 0 )); then
    printf '  %sNo collision.%s Agents built for ~%ss, but you did not build. Try again while you do.\n\n' "$PILL_G" "$X" "$ab_s"
  elif (( ob_s > 0 )); then
    printf '  %sNo collision.%s You built for ~%ss, but no agent did. Try again while one is working.\n\n' "$PILL_G" "$X" "$ob_s"
  else
    printf '  %sNo collision.%s Nobody built anything. Try again while you and an agent are building.\n\n' "$PILL_G" "$X"
  fi
  if (( ab_s + ob_s > 0 )); then watch_lanes "$you_s" "$ag_s"; fi
  if [ -n "$sstat" ]; then
    section "AGENTS WHILE WATCHING"
    printf '%s' "$sstat" | uawk -F'\t' -v n="$samples" -v iv="$INTERVAL" "$AWKLIB"'
      NF >= 5 { r = $2; if (!(r in first)) { first[r] = $1; order[++no] = r; m0[r] = $5 } last[r] = $1; lab[r] = $3; c[r]++; sum[r] += $4; if ($4 > pk[r]) pk[r] = $4; m1[r] = $5 }
      END {
        if (!no) exit
        printf "  %s%-12s %8s  %8s  %9s  %10s  %s%s\n", DIM, "Agent", "CPU", "Peak", "Memory", "At the end", "", RST
        for (i = 1; i <= no; i++) {
          r = order[i]; w = ""
          if (first[r] > 1) w = w "started " (first[r] - 1) * iv "s in" RST " "
          if (last[r] < n) w = w "ended " last[r] * iv "s in" RST " "
                    printf "  %s%-12s%s %8s  %8s  %9s  %10s  %s\n", MAG, lab[r], RST, cpu_of(sum[r] / c[r]), cpu_of(pk[r]), mb(m0[r]), mb(m1[r]), w
        }
      }'
  fi
  section "DETAILS"
  if (( sq_s > 0 )); then
    printf '  %s%-16s%s %s%s%s the '"$MACH"' was at 80%% CPU or more for ~%ss; agents were a third or more of it for ~%ss\n' "$D" "Busy" "$X" "$Y" "$DOT" "$X" "$busy_s" "$sq_s"
  else
    printf '  %s%-16s%s the '"$MACH"' was at 80%% CPU or more for ~%ss\n' "$D" "Busy" "$X" "$busy_s"
  fi
  printf '  %s%-16s%s agents %s CPU-min %s everything else %s CPU-min\n' "$D" "CPU used" "$X" "$ag_min" "$MID" "$oth_min"
  printf '  %s%-16s%s agent sessions: %s %s %s%s\n' "$D" "Memory" "$X" "$(fmt_size "${first_mem:-0}M")" "$ARW" "$(fmt_size "${last_mem:-0}M")" "${grow:+  $MID biggest growth: $grow}"
  printf '  %s%-16s%s %s at the start, %s at the end %s(%s started, %s ended)%s\n' "$D" "Sessions" "$X" "$n_first" "$n_last" "$D" "$started" "$ended" "$X"
  if [ -n "$pgrow" ]; then printf '  %s%-16s%s %s%s%s %s\n' "$D" "Fastest growth" "$X" "$Y" "$DOT" "$X" "$pgrow"; fi
  printf '\n  %sThis is how often you collided, not how much it slowed you.%s\n' "$D" "$X"
  if (( SHARE )); then
    section "PASTE-ABLE SUMMARY" "counts only: no paths, user names or commands"
    share_line " Over ${WATCH_SECS}s agent builds overlapped non-agent builds for ~${ov_s}s and agents were a third or more of a busy ${MACH} for ~${sq_s}s."
  fi
  printf '  %sYare, the Mac app we are building so agents take turns (early prototype): %s%s\n' "$D" "$LINK" "$X"
}

# ---- --why PID: the chain of processes that started one process ----
why() {
  if [ "$OS" = win ] && [ -z "$WINB" ]; then WINB=$(win_bundle); fi
  SCAN=$(scan)
  local out; out=$(real_procs | uawk -v t="$WHY_PID" "$AWKLIB"'
    function etsecs(x,   d, y, p, n) { d = 0; if (index(x, "-")) { split(x, y, "-"); d = y[1]; x = y[2] }; n = split(x, p, ":"); if (n == 3) return d*86400 + p[1]*3600 + p[2]*60 + p[3]; if (n == 2) return d*86400 + p[1]*60 + p[2]; return d*86400 + p[1] }
    function human(v,   d, h, m) { d = int(v / 86400); h = int((v % 86400) / 3600); m = int((v % 3600) / 60); if (d > 0) return d "d " h "h"; if (h > 0) return h "h " m "m"; return m "m" }
    function shortpath(x,   q, m) { m = split(x, q, "/"); if (length(x) <= 28) return x; return (m > 2 && length(q[m - 1] "/" q[m]) <= 30) ? ".../" q[m - 1] "/" q[m] : q[m] }
    function short(c,   a, k, o, i, r, n, j) {
      j = index(c, ".app/Contents/MacOS/"); if (j) { r = substr(c, j + 20); sub(/ -.*/, "", r); return substr(r, 1, 40) }
      k = split(c, a, " "); n = split(a[1], o, "/"); r = o[n]
      for (i = 2; i <= k && i <= 3; i++) r = r " " ((a[i] ~ /\//) ? shortpath(a[i]) : a[i])
      return substr(r, 1, 60)
    }
    { P[$1] = $2; C[$1] = $4; R[$1] = $5; E[$1] = $6; cmd = ""; for (i = 8; i <= NF; i++) cmd = cmd (i > 8 ? " " : "") $i; N[$1] = cmd }
    END {
      if (!(t in N)) { print "No process with pid " t "."; exit 1 }
      q = t; d = 0
      while (q in N && d < 30) { chain[++d] = q; q = P[q]; if (q <= 1) break }
      for (i = d; i >= 1; i--) {
        pad2 = ""; for (j = 0; j < d - i; j++) pad2 = pad2 "  "
        printf "  %s%s%s%s%s%s  %s(pid %s) %s%.1f%% CPU%s%s, %s, running %s%s\n", pad2, CYA, (i < d ? ARR " " : ""), (i == 1 ? GRN BLD : (i == d ? BLD : "")), short(N[chain[i]]), RST, DIM, chain[i], heat(C[chain[i]], 50, 100), C[chain[i]], RST, DIM, mb(R[chain[i]] / 1024), human(etsecs(E[chain[i]])), RST
      }
      list = ""; for (i = 1; i <= d; i++) list = list " " chain[i]
      print "@@CHAIN" list
    }') || { echo "$out"; return 1; }
  banner "who started pid $WHY_PID?"
  echo
  echo "$out" | grep -v '^@@CHAIN'
  local owner="" p
  for p in $(echo "$out" | awk '/^@@CHAIN/ { $1 = ""; print }'); do
    owner=$(echo "$SCAN" | awk -F'\t' -v p="$p" '$1 == "MAP" && $2 == p { print $3; exit }')
    [ -n "$owner" ] && break
  done
  echo
  local line rec
  line=$(real_procs | awk -v p="$WHY_PID" '$1 == p')
  if [ -n "$line" ]; then
    procs() { printf '%s\n' "$line"; }
    rec=$(INSTANT=0 scan | awk -F'\t' '$1 == "AGENT" { print $2; exit }')
    procs() { real_procs; }
    if [ -n "$rec" ]; then printf '  %s this process is itself a coding agent (%s)\n' "$(uawk "$AWKLIB"'BEGIN { printf "%s", pill("g", "AGENT") }')" "$rec"
    else printf '  %s%s this process is not recognised as a coding agent (see --rules)%s\n' "$D" "$ARW" "$X"; fi
  fi
  if [ -n "$owner" ] && [ "$owner" != leftover ]; then printf '  %s %s\n' "$(uawk "$AWKLIB"'BEGIN { printf "%s", pill("c", "OWNER") }')" "it belongs to agent session $(uawk -v o="$owner" "$AWKLIB"'BEGIN { printf "%s%s%s%s", scol(o), BLD, o, RST }')"; else printf '  %s %s%s%s\n' "$(uawk "$AWKLIB"'BEGIN { printf "%s", pill("b", "NO AGENT") }')" "$D" "it is not under any coding agent we recognise" "$X"; fi
}

# ---- --oneline: a short status for a tmux or prompt status bar (skips the slower checks) ----
oneline() {
  SAMPLE_GAP=0.4; SCAN=$(scan)
  SESS_N=$(count SESS); AG_MB=$(total TOT "" 5); LOAD=$(load1); FREE=$(mem_free_pct)
  local mark="$OK"; if (( $(count RUN) > 0 )); then mark="$DOT"; fi
  UN_PTS=$(total TOT "" 7); AG_MB=$(total TOT "" 5)
  if [ -n "$(over_budget)" ]; then mark="$DOT"; fi
  printf '%s %s %s %s %s %s%% CPU %s load %s %s %s%% memory free\n' "$mark" "$(pl "$SESS_N" agent agents)" "$MID" "$(fmt_size "${AG_MB}M")" "$MID" "$(pct "$(total TOT "" 4)")" "$MID" "${LOAD:-?}" "$MID" "${FREE:-?}"
}

# ---- --check: quiet, exit code 0 nothing to do / 1 worth a look / 2 act on it ----
# --notify (with --check): also show a macOS notification when there is something to look at. The only thing it ever "does".
notify_mac() {
  (( NOTIFY )) || return 0
  local t="${2//\\/}"; t="${t//\"/}"; t="${t:0:200}"
  if [ "$OS" != mac ]; then notify-send "yare-doctor: $1" "$t" >/dev/null 2>&1 || true; return 0; fi
  osascript -e "display notification \"$t\" with title \"yare-doctor: $1\"" >/dev/null 2>&1 || true
}
check() {
  prepare
  local over; over=$(over_budget)
  if [ -n "$over" ]; then printf '%s%s over budget:%s %s\n' "$R" "$DOT" "$X" "$(echo "$over" | head -1)"; notify_mac "Over budget" "$(echo "$over" | head -1)"; return 2; fi
  local worst; worst=$(printf '%s' "$NOTES" | awk -F'\t' 'NF && $1 < 3 { if (!w || $1 < w) w = $1 } END { print w + 0 }')
  local first; first=$(printf '%s' "$NOTES" | awk -F'\t' 'NF && $1 < 3' | sort -t"$TAB" -k1,1 | head -1 | cut -f2)
  case $worst in
    1) printf '%s%s act on it:%s %s\n' "$R" "$DOT" "$X" "$first"; notify_mac "Act on it" "$first"; return 2 ;;
    2) printf '%s%s worth a look:%s %s\n' "$Y" "$DOT" "$X" "$first"; notify_mac "Worth a look" "$first"; return 1 ;;
    *) printf '%s%s nothing to do%s\n' "$G" "$OK" "$X"; return 0 ;;
  esac
}

# ---- --live: the same sessions and CPU tables, refreshed in place ----
live() {
  local frame tty=0 key="" nl=$'\n' clr=$'\033[K\n'   # in variables: bash 3.2 reads them wrong inside the replacement below
  [ -t 1 ] && tty=1
  if (( tty )); then trap 'printf "\033[?25h\n"; exit 0' INT TERM; printf '\033[?25l\033[2J'; else trap 'exit 0' INT TERM; fi
  while true; do
    prepare
    frame=$(
      banner "live, every 3 seconds"
      echo; verdict; echo; dash
      section "AGENTS"; sessions_table 999 0 1
      if has_notes; then echo; print_notes; fi
      section "PROCESSES"; procs_table
      printf '\n  %sq quit   space pause   r refresh%s\n' "$D" "$X"
    )
    if (( tty )); then printf '\033[H%s\033[J' "${frame//$nl/$clr}"; else printf '%s\n\n' "$frame"; fi
    if (( tty )); then
      key=""; read -rsn1 -t 3 key || true
      case $key in q|Q) printf '\033[?25h\n'; exit 0 ;; " ") read -rsn1 key || true ;; esac
    else
      sleep 3
    fi
  done
}

checksum() {
  local f="${BASH_SOURCE[0]:-$0}"
  if [ -f "$f" ]; then
    echo "sha256 $(shasum -a 256 "$f" | cut -d' ' -f1)  yare-doctor $VERSION"
    echo "Compare it with the checksum in the release notes at https://github.com/Yare-Org/yare-doctor/releases"
  else
    echo "Not running from a file (for example piped into bash), so there is nothing to hash. Download the file and run it with bash."
  fi
}

# ---- --selftest: does every part work on this ${MACH}? ----
selftest() {
  local pass=0 fail=0 t
  chk() {
    if [ "$2" = "$3" ]; then printf '  %s%s%s  %s\n' "$G" "$OK" "$X" "$1"; pass=$((pass + 1))
    else printf '  %s%s%s  %s %s(expected %s, got %s)%s\n' "$R" "$NO" "$X" "$1" "$D" "$3" "${2:-nothing}" "$X"; fail=$((fail + 1)); fi
  }
  banner "self-test"
  printf '%sbash %s, %s%s\n' "$D" "$BASH_VERSION" "$(macos_info)" "$X"
  section "TOOLS" "everything the script relies on"
  case $OS in mac) set -- ps sysctl pmset lsof df sw_vers memory_pressure awk sort sed ;; linux) set -- ps df awk sort sed grep find readlink ;; *) set -- powershell.exe df awk sort sed ;; esac
  for t in "$@"; do
    if command -v "$t" >/dev/null 2>&1; then chk "$t is available" ok ok; else chk "$t is available" missing ok; fi
  done
  # 1) the parser on a made-up process list with known answers
  procs() { cat <<'EOF'
10 1 S 0.5 90000 05:00:00 00:30.00 /Applications/iTerm.app/Contents/MacOS/iTerm2
100 10 S 1.0 100000 02:00:00 00:10.00 /usr/local/bin/claude --resume
101 100 S 0.0 90000 01:30:00 00:00.10 node /x/mcp-server.js
102 100 S 0.0 90000 01:30:00 00:00.10 node /y/mcp-server.js
103 100 S 0.0 90000 01:30:00 00:00.10 node /z/mcp-server.js
104 100 S 5.0 20000 01:00 00:02.00 /usr/bin/clang -c a.c
105 104 T 0.0 1000 20:00 00:00.00 worker
106 100 R 90.0 80000 20:00 00:12.00 python3 loop.py
107 106 S 0.0 1000 01:00 00:00.01 /usr/local/bin/claude -p subtask
108 100 S 0.0 1000 30:00 00:00.50 /usr/bin/clang -c hung.c
300 1 S 0.0 40000 01:00:00 00:00.10 node /w/mcp-leftover.js
301 1 S 0.0 9000 93:00:00 00:00.10 /bin/zsh -c source /Users/x/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'python3 job.py'
302 301 S 5.0 50000 93:00:00 5600:00.00 python3 job.py
303 1 S 0.0 30000 47:00:00 00:03.00 /Users/x/proj/.venv/bin/python -m pytest tests
400 1 S 80.0 100000 10:00 05:00.00 /opt/homebrew/bin/node /srv/dev-server.js
EOF
  }
  INSTANT=0; SCAN=$(scan); INSTANT=1
  section "PARSER" "a made-up process list with known answers"
  chk "one agent session found" "$(count SESS)" 1
  chk "session has 9 processes" "$(total SESS "" 5)" 9
  chk "nested agent found" "$(total SESS "" 14)" 1
  chk "terminal app found (iTerm)" "$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" { print $15 }')" iTerm
  chk "agent builds found under the agent" "$(total BUILD agent 3)" 2
  chk "hung build found" "$(count HUNG)" 1
  chk "same helper 3 times found" "$(echo "$SCAN" | awk -F'\t' '$1 == "DUP" { print $3 }')" 3
  chk "program group found (node x5)" "$(echo "$SCAN" | awk -F'\t' '$1 == "GRP" && $2 == "node" { print $3 }')" 5
  chk "leftovers found (mcp server, shell wrapper, its child, pytest)" "$(count LEFT)" 4
  chk "leftover keeps its CPU time" "$(echo "$SCAN" | awk -F'\t' '$1 == "LEFT" && $2 == 302 { print $7 }')" 5600:00.00
  chk "busy detached process found" "$(count DETACH)" 1
  chk "card upload holds the card's numbers only" "$( HSCORE=79; HGRADE=C; SESS_N=3; AG_MB=1200; LEFT_N=2; MEM_GB=16; OSINFO="macOS 27.2, Apple M2 Pro"; NOTES=""; card_json )" "{\"s\":79,\"g\":\"C\",\"a\":3,\"m\":1200,\"l\":2,\"f\":0,\"r\":16,\"c\":\"M2-Pro\",\"v\":\"$VERSION\"}"
  chk "suspended process found" "$(count STUCK)" 1
  chk "runaway process found" "$(count RUN)" 1
  chk "MCP servers counted per session" "$(echo "$SCAN" | awk -F'\t' '$1 == "MCPS" { print $3 }')" 3
  chk "busiest thing the session runs now" "$(echo "$SCAN" | awk -F'\t' '$1 == "NOW" { print $6 }')" python3
  chk "this script and its tools are not counted" "$(echo "$SCAN" | awk -F'\t' '$1 == "TOT" { print $6 }')" 15
  # 1b) which command lines are coding agents: every case is one process; "-" means it must NOT be recognised
  section "DETECTION" "what counts as a coding agent, and what must not"
  det() { # expected, command line
    local want=$1 cmd=$2 got
    procs() { printf '5000 1 S 0.0 1000 01:00:00 00:00.10 %s\n' "$cmd"; }
    INSTANT=0; got=$(scan | awk -F'\t' '$1 == "AGENT" { print $2; exit }'); INSTANT=1
    chk "${cmd:0:62}" "${got:--}" "$want"
  }
  det claude        '/Users/me/.local/share/claude/versions/2.1.319 --resume'
  det cursor-agent  '/Users/me/.local/bin/cursor-agent --use-system-ca /Users/me/.local/share/cursor-agent/versions/2026.05.20-2b5dd59/index.js'
  det codex         '/Users/me/.local/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex'
  det gemini        '/Users/me/.hermes/node/bin/node --max-old-space-size=18432 /opt/homebrew/bin/gemini'
  det -             '/Users/me/.codex/packages/app-server-daemon/releases/0.166.0-aarch64-apple-darwin/bin/codex app-server --listen unix:// --managed-daemon'
  det -             '/Users/me/.codex/packages/app-server-daemon/releases/0.166.0-aarch64-apple-darwin/bin/codex app-server daemon pid-update-loop'
  det -             '/Users/me/.opencode/bin/opencode serve --service'
  det claude        'claude --resume'
  det grok          '/opt/homebrew/bin/grok'
  det junie         'node /opt/homebrew/bin/junie --resume'
  det jules         '/Users/me/.local/bin/jules'
  det -             'grok --version'
  det kiro-cli      '/tmp/live/kiro/kirocli/bin/kiro-cli chat'
  det devin         '/tmp/live/home/.local/bin/devin'
  det plandex       '/tmp/live/plandex/plandex'
  det -             '/tmp/live/kiro/kirocli/bin/kiro-cli --version'
  det -             '/tmp/live/home/.local/bin/devin login'
  det -             '/Users/me/.hermes/hermes-agent/.hermes/bin/hermes gateway run --external-supervisor'
  det -             '/Users/me/.hermes/tools/python-3.14.7/bin/python3 -I -c import os, re, sys\012sys.path.insert(0, /Users/me/.hermes/hermes-agent)\012from hermes_cli.main import main\012sys.exit(main())\012 gateway run --external-supervisor'
  det hermes        '/Users/me/.hermes/hermes-agent/.hermes/bin/hermes'
  det hermes        '/Users/me/.hermes/hermes-agent/.hermes/bin/hermes chat'
  det -             '/Users/me/.cline/bin/.cline --cline-hub-daemon --cwd /tmp/w'
  det -             '/Users/me/.local/bin/claude --chrome-native-host'
  det -             '/Users/me/.local/share/claude/versions/2.1.319 --chrome-native-host chrome-extension://fcoeoabgfenejglbffodgkkbkcdhcgfn/'
  det claude        '/Users/me/.local/bin/claude --chrome'
  det junie         '/Users/me/.local/share/junie/versions/3110.7/Applications/junie.app/Contents/MacOS/junie'
  det junie         '/Users/me/.local/share/junie/versions/3110.7/Applications/junie.app/Contents/MacOS/junie --resume'
  det -             '/Users/me/.local/share/junie/versions/3110.7/Applications/junie.app/Contents/MacOS/junie --version'
  det openhands     '/tmp/live/oh/tools/openhands/bin/python /tmp/live/oh/bin/openhands'
  det -             '/tmp/live/cline/node_modules/cline/bin/.cline --cline-hub-daemon --cwd /tmp/work'
  det -             'junie login'
  det claude        '/Users/me/Library/Application Support/Claude/claude-code/2.1.317/91184d3d9ba3/claude.app/Contents/MacOS/claude --output-format stream-json --verbose'
  det -             '/Users/me/Library/Application Support/Claude/claude-code/2.1.317/91184d3d9ba3/claude.app/Contents/MacOS/claude --version'
  det -             '/Applications/Claude.app/Contents/MacOS/Claude'
  det -             'node /Users/me/app/server.js --name claude'
  det -             'python3 /Users/me/tools/report.py --agent codex'
  det -             'node /Users/me/app/index.js gemini'
  det -             'node -e console.log("claude")'
  det -             'python3 -c print("aider")'
  det aider         'python3 -m aider --model sonnet'
  det aider         '/Users/me/venv/bin/python3 -m aider'
  det claude        'node --max-old-space-size=8192 --import tsx /Users/me/.nvm/versions/node/v22.1.0/lib/node_modules/@anthropic-ai/claude-code/cli.js'
  det claude        'npx -y @anthropic-ai/claude-code@latest'
  det codex         'bunx @openai/codex@0.1.2'
  det aider         'uvx --from aider-chat aider'
  det aider         'uv tool run aider'
  det gemini        'bun run /Users/me/.bun/bin/gemini'
  det claude        '/Users/me/.local/bin/claude --output-format stream-json --verbose'
  det claude        'node /usr/local/lib/node_modules/@anthropic-ai/claude-code/cli.js'
  det claude        '/Applications/T3 Code (Beta).app/Contents/Resources/bin/claude --model x'
  det codex         'codex'
  det codex         'node /opt/homebrew/bin/codex'
  det codex         '/Applications/Codex.app/Contents/Resources/codex app-server --listen stdio'
  det codex         'npx @openai/codex'
  det gemini        'node /Users/me/proj/node_modules/.bin/gemini'
  det gemini        'node /usr/lib/node_modules/@google/gemini-cli/dist/index.js'
  det aider         'python3 -m aider --model sonnet'
  det aider         '/usr/bin/python3 /Users/me/.local/bin/aider'
  det aider         'uvx --from aider-chat aider'
  det opencode      'opencode'
  det opencode      'bunx opencode-ai'
  det cursor-agent  'cursor-agent --print'
  # seen when the published tools were started on real machines
  det antigravity   '/opt/homebrew/Caskroom/antigravity-cli/1.5.30,6546581994995712/antigravity'
  det octofriend    '/Users/me/lib/node_modules/octofriend/node_modules/@syntheticlab/octofriend-darwin-arm64/octo'
  det snow-ai       'Snow CLI - SNOW AI CLI'
  det nanobot       'nanobot-agent'
  det -             'nanobot-gateway'
  det kimi          'kimi-code'
  det aider         '/Library/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python /Users/me/.local/bin/aider'
  det gptme         '/opt/homebrew/Cellar/python@3.13/3.13.9/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python -m gptme'
  det -             '/Library/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python /Users/me/pi.py'
  # the table of agents (AGENT_BINS, AGENT_PKGS ...); scripts/doctor-tests/matrix.py goes through all of them
  det pi            'pi --model x'
  det pi            'node /Users/me/.nvm/versions/node/v22.1.0/lib/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js'
  det mistral-vibe  '/Users/me/.local/share/uv/tools/mistral-vibe/bin/python /Users/me/.local/bin/vibe'
  det claude        'node /Users/me/lib/node_modules/@agentclientprotocol/claude-agent-acp/dist/index.js'
  det cursor-agent  '/Users/me/.local/bin/agent --use-system-ca /Users/me/.local/share/cursor-agent/versions/2026.05.20-2b5dd59/index.js'
  det forge         'forge'
  det -             'forge build'
  det amazon-q      'q chat'
  det -             'q login'
  det every-code    'node /opt/homebrew/bin/coder'
  det -             'coder ssh dev'
  det -             'cmd.exe /c dir'
  det openclaw      'openclaw tui'
  det -             'openclaw-gateway'
  det -             'python3 pi.py'
  det -             'node /Users/me/projects/openclaw/server.js'
  det antigravity   'agy'
  det antigravity   '/Users/me/.local/bin/agy --continue'
  det antigravity   'agy -p fix the failing test'
  det antigravity   '/Users/me/.gemini/bin/agy --hub --hub-port=56148 --app_data_dir=antigravity --csrf_token=0000'
  det antigravity   '/Applications/Antigravity.app/Contents/Resources/app/extensions/antigravity/bin/language_server_macos_arm --csrf_token 0000 --app_data_dir antigravity'
  det -             '/Applications/Windsurf.app/Contents/Resources/app/extensions/windsurf/bin/language_server_macos_arm --csrf_token 0000 --ide_name windsurf'
  det -             '/Applications/Antigravity.app/Contents/MacOS/Antigravity'
  det -             'agy update'
  det -             'agy models'
  det -             'agy server'
  det goose         'goose session'
  det copilot       'copilot'
  det amp           'amp'
  det hermes        '/Users/me/.hermes/hermes-agent/.hermes/bin/hermes --run-module cli'
  det hermes        "/Users/me/.hermes/tools/python-3.14.7/bin/python3 -I -c import sys, runpy; sys.path.insert(0, '/Users/me/.hermes/hermes-agent')"
  det -             'python3 -c print(1)'
  det aider         '/tmp/live/aider2.hGD9/venv/bin/python3 /tmp/live/aider2.hGD9/venv/bin/aider --no-check-update --no-analytics'
  det kimi          '/tmp/live/kimi.i9O9/venv/bin/python3 /tmp/live/kimi.i9O9/venv/bin/kimi'
  det goose         '/tmp/live/goose.DVic/x/goose session'
  det claude        '/usr/local/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe --resume'
  det opencode      '/opt/homebrew/lib/node_modules/opencode-ai/bin/opencode.exe'
  det amp           '/opt/homebrew/lib/node_modules/@sourcegraph/amp/node_modules/@ampcode/cli/bin/amp.exe'
  det kilo          'node /opt/homebrew/lib/node_modules/@kilocode/cli/bin/kilo'
  det continue      'node /opt/homebrew/lib/node_modules/@continuedev/cli/dist/cn.js'
  det continue      'node /tmp/live/cn.NKo7/node_modules/.bin/cn'
  det -             'node /tmp/proj/node_modules/.bin/cnpm install'
  det copilot       'node /tmp/live/copilot.wofm/node_modules/.bin/copilot'
  det copilot       '/tmp/live/copilot.wofm/node_modules/@github/copilot-darwin-arm64/copilot'
  det amp           '/tmp/live/amp.c9S5/node_modules/.bin/amp'
  det qwen          'node /tmp/live/qwen.McGW/node_modules/.bin/qwen'
  det auggie        'node /tmp/live/auggie.bbzh/node_modules/.bin/auggie'
  det crush         'node /tmp/live/crush.jqyC/node_modules/.bin/crush'
  det kilo          'node /tmp/live/kilo.uCfb/node_modules/.bin/kilo'
  det droid         '/tmp/live/droid.coMv/node_modules/.bin/droid'
  det droid         '/Users/me/.local/bin/droid'
  det copilot       'node /opt/homebrew/lib/node_modules/@github/copilot/npm-loader.js'
  det qwen          'node /opt/homebrew/lib/node_modules/@qwen-code/qwen-code/cli-entry.js'
  det auggie        'node /opt/homebrew/lib/node_modules/@augmentcode/auggie/augment.mjs'
  det crush         'node /opt/homebrew/lib/node_modules/@charmland/crush/run-crush.js'
  det qwen          'qwen'
  det kiro-cli      'kiro-cli chat'
  det -             '/Applications/Claude.app/Contents/MacOS/Claude'
  det -             '/Applications/Codex.app/Contents/MacOS/Codex'
  det -             '/Applications/Cursor.app/Contents/MacOS/Cursor'
  det -             'claude --version'
  det -             'claude mcp serve'
  det -             'codex login'
  det -             'gemini --help'
  det -             'goose up'
  det -             '/usr/local/bin/hermes app.js'
  det -             'node server.js'
  det -             'node /Users/me/proj/codex/server.js'
  det -             'python3 /Users/me/claude_notes.py'
  det -             'grep -r claude .'
  det -             'tail -f /tmp/claude.log'
  det -             'sh -c exec t3-claude claude --output-format stream-json'
  det -             'vim claude.md'
  det claude        'claude -p write a helper script for the build'
  det -             '/Applications/Foo.app/Contents/MacOS/Foo Helper (Renderer) --type=renderer'
  det -             '/usr/bin/ssh claude-box'
  # 1b2) what counts as a build or test: compilers and test runners yes, long-running watchers and dev servers no
  bld() { # 1 = counted as a build, 0 = not; command line
    local want=$1 cmd=$2 got
    procs() { printf '5000 1 S 0.0 1000 01:00:00 00:00.10 %s\n' "$cmd"; }
    INSTANT=0; got=$(scan | awk -F'\t' '$1 == "BLIST" { n++ } END { print n + 0 }'); INSTANT=1
    chk "build? ${cmd:0:56}" "$got" "$want"
  }
  bld 1 'xcodebuild -scheme Yare build'
  bld 1 'swift-build --build-tests'
  bld 1 'swiftpm-testing-helper --test-bundle-path x'
  bld 1 '/usr/bin/clang -c a.c'
  bld 1 'node /x/node_modules/.bin/tsc -p .'
  bld 1 'vite build'
  bld 1 'python3 -m pytest tests'
  bld 1 'cargo test --release'
  bld 1 'go test ./...'
  bld 1 'next build'
  bld 1 'swift test'
  bld 1 'swift build -c release'
  bld 1 'npm test'
  bld 1 'npm run build:prod'
  bld 1 'node /opt/homebrew/bin/npm run test'
  bld 1 'pnpm build'
  bld 1 'bun test'
  bld 1 'uv run pytest -q'
  bld 1 'docker build .'
  bld 1 'dotnet test'
  bld 0 'npm run dev'
  bld 0 'npm run test -- --watch'
  bld 0 'npm run build-notes'
  bld 0 'bun run server.ts'
  bld 0 'swift run App'
  bld 0 'docker compose up'
  bld 0 'uv run server.py'
  # a runner and what it runs are one build; the count reaches the session's own line; two sessions building in one folder are reported
  got=$( procs() { printf '%s\n' '10 1 S 0.0 9000 01:00:00 00:01.00 claude' '11 10 S 0.0 9000 00:00:20 00:00.10 npm test' '12 11 S 0.0 9000 00:00:20 00:00.10 sh -c jest' '13 12 R 90.0 9000 00:00:20 00:09.00 node /x/node_modules/.bin/jest' '20 1 S 0.0 9000 01:00:00 00:01.00 codex' '21 20 R 90.0 9000 00:00:20 00:09.00 cargo test'; }
    INSTANT=0; SCAN=$(scan); FOLDERS="10${TAB}/x/shop"$'\n'"20${TAB}/x/shop"; echo "$SCAN" | awk -F'\t' '$1 == "SESS" { print $2 "=" $11 }' | sort | tr '\n' ' '; collisions | tr '\t' ' ' )
  chk "builds per session, and two in one folder" "$got" "claude#1=1 codex#1=1 shop claude#1 and codex#1"
  bld 0 'vite --host'
  bld 0 'vite dev'
  bld 0 'node /x/node_modules/.bin/webpack serve'
  bld 0 'tsc --watch'
  bld 0 'cargo run --bin server'
  bld 0 'jest --watch'
  bld 0 'next dev'
  bld 0 'node server.js'
  bld 0 'go run main.go'
  # 1b2b) which app or program a session runs in, and how sessions are numbered
  hostchk() { # expected host; the fixture is on stdin (pid ppid state cpu rss etime time command)
    local want=$1 fx got; fx=$(cat)
    procs() { printf '%s\n' "$fx"; }
    INSTANT=0; got=$(scan | awk -F'\t' '$1 == "SESS" { print $15; exit }'); INSTANT=1
    chk "host: $want" "${got:--}" "$want"
  }
  hostchk tmux <<'EOF3'
20 1 S 0.0 1000 02:00:00 00:00.10 tmux: server
21 20 S 0.0 1000 02:00:00 00:00.10 -zsh
22 21 S 0.0 9000 02:00:00 00:01.00 claude
EOF3
  hostchk "VS Code" <<'EOF3'
30 1 S 0.0 1000 02:00:00 00:00.10 /Applications/Visual Studio Code.app/Contents/MacOS/Electron
31 30 S 0.0 1000 02:00:00 00:00.10 /Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin) --type=utility
32 31 S 0.0 1000 02:00:00 00:00.10 /bin/zsh -l
33 32 S 0.0 9000 02:00:00 00:01.00 claude
EOF3
  hostchk ssh <<'EOF3'
40 1 S 0.0 1000 02:00:00 00:00.10 sshd-session: me [priv]
41 40 S 0.0 1000 02:00:00 00:00.10 -zsh
42 41 S 0.0 9000 02:00:00 00:01.00 codex
EOF3
  hostchk JetBrains <<'EOF3'
50 1 S 0.0 1000 02:00:00 00:00.10 /Applications/IntelliJ IDEA.app/Contents/MacOS/idea
51 50 S 0.0 1000 02:00:00 00:00.10 -zsh
52 51 S 0.0 9000 02:00:00 00:01.00 claude
EOF3
  hostchk Nimbalyst <<'EOF3'
60 1 S 0.0 1000 02:00:00 00:00.10 /Applications/Nimbalyst.app/Contents/MacOS/Nimbalyst
61 60 S 0.0 9000 02:00:00 00:01.00 claude
EOF3
  hostchk Codex <<'EOF3'
80 1 S 0.0 1000 02:00:00 00:00.10 /Applications/Codex.app/Contents/MacOS/Codex
81 80 S 0.0 9000 02:00:00 00:01.00 /Applications/Codex.app/Contents/Resources/codex app-server --listen stdio
EOF3
  hostchk Claude <<'EOF3'
82 1 S 0.0 1000 02:00:00 00:00.10 /Applications/Claude.app/Contents/MacOS/Claude
83 82 S 0.0 1000 02:00:00 00:00.10 /Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper --type=utility
84 82 S 0.0 9000 02:00:00 00:01.00 /Users/me/Library/Application Support/Claude/claude-code/2.1.317/91184d3d9ba3/claude.app/Contents/MacOS/claude --output-format stream-json
EOF3
  hostchk "Provider" <<'EOF3'
85 1 S 0.0 1000 02:00:00 00:00.10 /Applications/Provider.app/Contents/MacOS/Provider
86 85 S 0.0 9000 02:00:00 00:01.00 claude
EOF3
  hostchk Zed <<'EOF3'
87 1 S 0.0 1000 02:00:00 00:00.10 /Applications/Zed.app/Contents/MacOS/zed
88 87 S 0.0 1000 02:00:00 00:00.10 /bin/zsh -l
89 88 S 0.0 9000 02:00:00 00:01.00 gemini
EOF3
  hostchk background <<'EOF3'
70 1 S 0.0 9000 02:00:00 00:01.00 claude -p run the nightly job
EOF3
  # real process shapes recorded on a Mac (npm installs launched for 7 seconds): Cline runs a hidden native binary and a hub daemon below its node wrapper
  procs() { printf '%s\n' '47283 1 Ss+ 0.0 46976 00:07 0:00.06 node /tmp/live/cline/node_modules/cline/bin/cline' \
    '47284 47283 S+ 5.6 312192 00:07 0:00.95 /tmp/live/cline/node_modules/cline/bin/.cline' \
    '47331 47284 Ss 0.3 229312 00:04 0:00.51 /tmp/live/cline/node_modules/cline/bin/.cline --cline-hub-daemon --cwd /tmp/work' \
    '48315 1 Ss+ 0.0 54528 00:07 0:00.06 node /tmp/live/jules/node_modules/.bin/jules' \
    '48316 48315 S+ 0.0 29744 00:07 0:00.07 /tmp/live/jules/node_modules/@google/jules/node_modules/.bin/jules' \
    '48505 1 Ss+ 0.1 87792 00:08 0:00.21 /tmp/live/grok/node_modules/.bin/grok'; }
  INSTANT=0; got=$(scan | awk -F'\t' '$1 == "SESS" { printf "%s:%d\n", $2, $5 }' | sort | tr '\n' ' '); INSTANT=1
  chk "real Cline (3 processes), Jules (2) and Grok (1) shapes are one session each" "$got" "cline#1:3 grok#1:1 jules#1:2 "
  # the Hermes gateway seen on a real Mac (osascript wrapper, then two python processes): a service, not a session
  procs() { printf '%s\n' '1163 1 S 0.0 3000 05:57:23 0:00.06 /usr/bin/osascript -l JavaScript -e exec /Users/me/.hermes/hermes-agent/.hermes/bin/hermes --run-module hermes_cli.stderr_timestamp -- /Users/me/.hermes/hermes-agent/.hermes/bin/hermes gateway run --external-supervisor' \
    '1452 1163 S 0.0 14000 05:57:20 0:11.71 /Users/me/.hermes/tools/py/bin/python3 -I -c import sys\012sys.path.insert(0, /Users/me/.hermes/hermes-agent)\012from hermes_cli.main import main\012 --run-module hermes_cli.stderr_timestamp -- hermes gateway run --external-supervisor' \
    '2067 1452 S 0.3 99000 05:57:15 5:13.24 /Users/me/.hermes/tools/py/bin/python3 -I -c import sys\012sys.path.insert(0, /Users/me/.hermes/hermes-agent)\012from hermes_cli.main import main\012 gateway run --external-supervisor'; }
  INSTANT=0; got=$(scan | awk -F'\t' '$1 == "SESS" { s++ } $1 == "SVC" { v++; m += $5 } END { printf "%d sessions %d service %d MB", s, v, m }'); INSTANT=1
  chk "an idle Hermes gateway is listed as a service, not counted as a session" "$got" "0 sessions 1 service 110 MB"
  # agents the doctor does not know: listed once, never counted as sessions; YARE_DOCTOR_AGENTS adds one by name
  unk() { # fixture on stdin -> "UNK names" found
    local fx; fx=$(cat); procs() { printf '%s\n' "$fx"; }
    INSTANT=0; got=$(scan | awk -F'\t' '$1 == "UNK" { printf "%s ", $2 } $1 == "SESS" { printf "session:%s ", $2 }'); INSTANT=1; echo "${got:-none}"
  }
  chk "an unknown agent that starts MCP servers is listed" "$(unk <<'EOF3'
100 1 S 0.0 9000 02:00:00 00:01.00 /opt/newagent/bin/newagent --resume
101 100 S 0.0 9000 02:00:00 00:01.00 npm exec some-mcp-server@latest
102 101 S 0.0 9000 02:00:00 00:01.00 node /x/some-mcp-server
EOF3
)" "newagent "
  chk "an unknown agent with agent-style flags is listed" "$(unk <<'EOF3'
100 1 S 0.0 9000 02:00:00 00:01.00 /opt/newagent2/bin/newagent2 --output-format stream-json --verbose
EOF3
)" "newagent2 "
  chk "an unknown agent that an editor talks to is listed" "$(unk <<'EOF3'
100 1 S 0.0 9000 02:00:00 00:01.00 /opt/newagent3/bin/newagent3 --acp
EOF3
)" "newagent3 "
  chk "MCP servers under a desktop app are not an unknown agent" "$(unk <<'EOF3'
100 1 S 0.0 9000 02:00:00 00:01.00 /Applications/Some Editor.app/Contents/MacOS/Some Editor
101 100 S 0.0 9000 02:00:00 00:01.00 node /x/some-mcp-server
EOF3
)" none
  chk "an MCP server started by hand in a terminal is not an unknown agent" "$(unk <<'EOF3'
100 1 S 0.0 9000 02:00:00 00:01.00 /usr/bin/login -fp me
101 100 S 0.0 9000 02:00:00 00:01.00 -zsh
102 101 S 0.0 9000 02:00:00 00:01.00 node /x/some-mcp-server
EOF3
)" none
  chk "MCP servers under a known agent are not an unknown agent" "$(unk <<'EOF3'
100 1 S 0.0 9000 02:00:00 00:01.00 claude --resume
101 100 S 0.0 9000 02:00:00 00:01.00 npm exec some-mcp-server@latest
102 101 S 0.0 9000 02:00:00 00:01.00 node /x/some-mcp-server
EOF3
)" "session:claude#1 "
  chk "a plain program with no MCP servers is not an unknown agent" "$(unk <<'EOF3'
100 1 S 0.0 9000 02:00:00 00:01.00 node /Users/me/app/server.js
EOF3
)" none
  procs() { printf '%s\n' '100 1 S 0.0 9000 02:00:00 00:01.00 /opt/newagent/bin/newagent --resume'; }
  INSTANT=0; got=$(YARE_DOCTOR_AGENTS="NewAgent, other" scan | awk -F'\t' '$1 == "SESS" { printf "%s", $2 }'); INSTANT=1
  chk "YARE_DOCTOR_AGENTS adds an agent by name" "$got" "newagent#1"
  # a high load average with a quiet CPU (a Mac right after a restart, busy indexing) is a note, not an "overloaded" warning
  procs() { printf '%s\n' '100 1 S 0.0 9000 02:00:00 00:01.00 claude --resume'; }
  local save_cores=$CORES save_fixture=$FIXTURE; CORES=12; FIXTURE=1
  load1() { echo 15.58; }
  INSTANT=0; prepare; INSTANT=1
  chk "high load with a quiet CPU is noted, not called overloaded" "$(printf '%s' "$NOTES" | grep -c 'load average is high')$(printf '%s' "$NOTES" | grep -c 'is overloaded')" 10
  procs() { printf '%s\n' '100 1 S 0.0 9000 02:00:00 00:01.00 claude --resume' '101 100 R 700.0 9000 02:00:00 20:00.00 clang -c big.c'; }
  INSTANT=0; prepare; INSTANT=1
  chk "high load with a busy CPU is called overloaded" "$(printf '%s' "$NOTES" | grep -c 'is overloaded')" 1
  CORES=$save_cores; FIXTURE=$save_fixture; if [ "$OS" = mac ]; then load1() { sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print $1}'; }; else load1() { awk '{ print $1 }' /proc/loadavg; }; fi
  # a capture replayed with --from detects the same agents, and its masking leaves no secret behind
  local capf; capf=$(mktemp)
  printf '%s\n' '10 1 S 0.0 1000 02:00:00 00:00.10 /usr/local/bin/node --max-old-space-size=8192 /Users/me/SECRETPROJ/node_modules/@google/gemini-cli/dist/index.js --token=hunter2' \
    '11 1 S 0.0 1000 02:00:00 00:00.10 /Users/me/.hermes/tools/py/bin/python3 -I -c import sys\012sys.path.insert(0, /Users/me/.hermes/hermes-agent)' \
    '12 1 S 0.0 1000 02:00:00 00:00.10 psql postgres://user:hunter2@db.internal/prod' '13 1 S 0.0 1000 02:00:00 00:00.10 /Users/me/.local/bin/claude -p summarize SECRETPROJ' > "$capf"
  procs() { cat "$capf"; }
  capture_mode > "$capf.cap"
  chk "--capture drops private words (secrets, project names)" "$(cut -d' ' -f8- "$capf.cap" | grep -c 'hunter2\|SECRETPROJ')" 0
  procs() { cat "$capf.cap"; }
  INSTANT=0; got=$(scan | awk -F'\t' '$1 == "SESS" { n++ } END { print n + 0 }'); INSTANT=1
  chk "a capture replayed with --from finds the same sessions" "$got" 3
  rm -f "$capf" "$capf.cap"
  procs() { printf '%s\n' '900 1 S 0.0 9000 01:00:00 00:01.00 claude' '50 1 S 0.0 9000 05:00 00:01.00 claude'; }
  INSTANT=0; got=$(scan | awk -F'\t' '$1 == "SESS" && $2 == "claude#1" { print $3 }'); INSTANT=1
  chk "oldest session is #1 even with a higher pid" "$got" 900
  # 1b2c) CPU is measured from two snapshots of cumulative CPU time, not read from ps's lagging average
  first_snapshot() { printf '5000 00:05.00\n'; }
  procs() { printf '5000 1 S 0.0 1000 01:00:00 00:10.00 /usr/local/bin/claude\n'; }
  SAMPLE_GAP=0.5; got=$(scan | awk -F'\t' '$1 == "TOT" { printf "%d", $4 }'); SAMPLE_GAP=0.7
  chk "measured CPU uses the time delta (5 CPU-seconds in about 0.5 s)" "$([ "${got:-0}" -ge 400 ] && echo ok || echo "only $got")" ok
  first_snapshot() { ps -axo pid=,time= 2>/dev/null; }
  # 1b2g) garbage in, no crash out: odd lines, cycles, duplicates, empty commands, huge arguments, control characters
  local fz; fz=$(mktemp)
  {
    printf '%s\n' '1 1 S 0.0 100 00:01 00:00.01 launchd' '5 6 S 0.0 100 00:01 00:00.01 claude' '6 5 S 0.0 100 00:01 00:00.01 claude' '7 7 S 0.0 100 00:01 00:00.01 codex' '8 1 Z 0.0 0 00:01 00:00.00' '9 1 S x y z w v u claude' '10 1 S 0.0 100 00:01 00:00.01' '11 1 S 9999.9 99999999999 99-23:59:59 999:59:59.99 claude -p'
    printf '12 1 S 1.0 100 00:05 00:00.01 claude %s\n' "$(printf 'x%.0s' $(seq 1 3000))"
    printf '13 1 S 1.0 100 00:05 00:00.01 /Applications/日本語.app/Contents/MacOS/日本語 --type=renderer\n'
    printf '14 1 S 1.0 100 00:05 00:00.01 node /x/ünïcödé/gemini\n'
    printf '15 1 S 1.0 100 00:05 00:00.01 claude \001\002 \t tab\n'
    printf '5 1 S 1.0 100 00:05 00:00.01 claude duplicate pid\n'
    awk 'BEGIN { srand(7); for (i = 0; i < 400; i++) { printf "%d %d %s %.1f %d %02d:%02d %d:%02d.%02d %s\n", 100 + i, int(rand() * 500), (rand() < .1 ? "T" : "S"), rand() * 120, int(rand() * 1e6), int(rand() * 59), int(rand() * 59), int(rand() * 99), int(rand() * 59), int(rand() * 99), (rand() < .3 ? "claude -p job" : (rand() < .5 ? "node /x/mcp.js" : "/usr/bin/clang -c f.c")) } }'
  } > "$fz"
  local fzout; fzout=$(INSTANT=0 bash "${BASH_SOURCE[0]}" --from "$fz" --json --no-color 2>&1); local fzrc=$?
  chk "garbage process lines do not crash the scan (exit code)" "$fzrc" 0
  chk "garbage process lines give valid JSON and no awk errors" "$(echo "$fzout" | grep -c 'awk:\|unbound\|syntax error')$(echo "$fzout" | head -1 | cut -c1-1)" "0{"
  chk "the full report survives garbage too" "$(bash "${BASH_SOURCE[0]}" --from "$fz" --no-color 2>&1 | grep -cE 'awk:|unbound|syntax error|command not found')" 0
  find "$fz" -delete
  # 1b2h) a big machine: 6,000 processes must not take long
  local big t0 t1; big=$(mktemp)
  awk 'BEGIN { srand(3); print "1 0 S 0.0 100 10:00:00 0:01.00 launchd"; print "2 1 S 0.0 9000 05:00:00 0:01.00 -zsh"; print "3 2 S 0.0 90000 05:00:00 0:20.00 claude"; for (i = 10; i < 6010; i++) printf "%d %d S %.1f %d 02:00:00 0:%02d.00 %s\n", i, (i % 3 == 0 ? 3 : 1 + int(rand() * 30)), rand() * 3, int(rand() * 50000), int(rand() * 59), (i % 5 == 0 ? "node /x/mcp-server.js" : "/usr/bin/worker --id " i) }' > "$big"
  t0=$(date +%s); bash "${BASH_SOURCE[0]}" --from "$big" --json --no-color >/dev/null 2>&1; t1=$(date +%s)
  chk "6,000 processes are analysed in under 15 seconds" "$([ $((t1 - t0)) -le 15 ] && echo ok || echo "took $((t1 - t0))s")" ok
  find "$big" -delete
  # 1b2f) names with accents or CJK characters are cut on a character boundary and padded by characters
  chk "a long CJK name is cut into valid UTF-8" "$(uawk "$AWKLIB"'BEGIN { printf "%s", fit("日本語フォルダ名", 5) }' | iconv -f UTF-8 -t UTF-8 2>&1 | head -c 40)" "日本語フ$ELL"
  chk "padding counts characters, not bytes" "$(uawk "$AWKLIB"'BEGIN { printf "%s|", pad("日本語", 5) }')" "日本語  |"
  chk "an accented name that fits is left alone" "$(uawk "$AWKLIB"'BEGIN { printf "%s|", pad("café-é", 8) }')" "café-é  |"
  chk "ASCII is unchanged" "$(uawk "$AWKLIB"'BEGIN { printf "%s|", pad("abcdefghij", 6) }')" "abcde$ELL|"
  # 1b2e) an agent running detached for days (a gateway or a nightly job) is deliberate: not "looks forgotten"
  procs() { printf '%s\n' '80 1 S 0.0 9000 3-02:00:00 00:01.00 claude -p watch the inbox' '81 10 S 0.0 9000 3-02:00:00 00:01.00 claude --resume' '10 2 S 0.0 9000 3-02:00:00 00:01.00 -zsh' '2 1 S 0.0 9000 3-02:00:00 00:01.00 /Applications/iTerm.app/Contents/MacOS/iTerm2'; }
  INSTANT=0; got=$(scan | awk -F'\t' '$1 == "SESS" { printf "%s=%s;", $3, $12 }'); INSTANT=1
  chk "detached agent is not 'forgotten', an attached idle one is" "$got" "80=0;81=1;"
  # 1b2d) leftovers: orphaned helpers and headless browsers yes; an agent run in the background, or a service, no
  left() { # expected count; the fixture is on stdin
    local want=$1 fx n; fx=$(cat)
    procs() { printf '%s\n' "$fx"; }
    INSTANT=0; n=$(scan | awk -F'\t' '$1 == "LEFT" { n++ } END { print n + 0 }'); INSTANT=1
    chk "leftovers: expect $want" "$n" "$want"
  }
  left 1 <<'EOF3'
300 1 S 0.0 40000 01:00:00 00:00.10 node /w/mcp-leftover.js
EOF3
  left 1 <<'EOF3'
301 1 S 0.0 90000 01:00:00 00:00.10 /x/Google Chrome for Testing --headless --remote-debugging-port=9222
EOF3
  left 1 <<'EOF3'
302 1 S 0.0 90000 01:00:00 00:00.10 node /w/node_modules/.bin/next dev
EOF3
  left 0 <<'EOF3'
303 1 S 0.0 90000 02:00:00 00:01.00 node /usr/lib/node_modules/@anthropic-ai/claude-code/cli.js -p nightly job
EOF3
  left 0 <<'EOF3'
304 1 S 0.0 90000 02:00:00 00:01.00 /opt/homebrew/bin/caddy run
305 1 S 0.0 90000 02:00:00 00:01.00 /Users/me/.hermes/hermes-agent/.hermes/bin/hermes --run-module cli
EOF3
  left 0 <<'EOF3'
306 1 S 0.0 40000 00:10:00 00:00.10 node /w/mcp-recent.js
EOF3
  # 1b3) the git branch of a session folder comes from .git/HEAD (a plain checkout, a detached HEAD, a worktree), without running git
  local gtmp; gtmp=$(mktemp -d)
  mkdir -p "$gtmp/repo/.git" "$gtmp/repo/src/deep" "$gtmp/wt" "$gtmp/repo/.git/worktrees/wt" "$gtmp/plain"
  echo "ref: refs/heads/feature/x" > "$gtmp/repo/.git/HEAD"
  echo "ref: refs/heads/other" > "$gtmp/repo/.git/worktrees/wt/HEAD"
  echo "gitdir: $gtmp/repo/.git/worktrees/wt" > "$gtmp/wt/.git"
  chk "git branch of a checkout" "$(git_branch "$gtmp/repo")" "feature/x"
  chk "git branch from a sub folder" "$(git_branch "$gtmp/repo/src/deep")" "feature/x"
  chk "git branch of a worktree" "$(git_branch "$gtmp/wt")" "other"
  chk "no branch outside a repo" "$(git_branch "$gtmp/plain")" ""
  echo "0123456789abcdef0123456789abcdef01234567" > "$gtmp/repo/.git/HEAD"
  chk "detached HEAD shows a short commit" "$(git_branch "$gtmp/repo")" "0123456"
  find "$gtmp" -depth -delete
  # 1b4) the other modes produce what they promise (on a made-up process list)
  procs() { cat <<'EOF2'
10 1 S 0.5 90000 05:00:00 00:30.00 /Applications/iTerm.app/Contents/MacOS/iTerm2
100 10 S 1.0 100000 02:00:00 00:10.00 /usr/local/bin/claude --resume
104 100 S 5.0 20000 01:00 00:02.00 /usr/bin/clang -c a.c
300 1 S 0.0 40000 01:00:00 00:00.10 node /w/mcp-leftover.js
EOF2
  }
  chk "--prom has the session metric" "$( (COLOR=0; prom_mode) 2>/dev/null | grep -c '^yare_doctor_session_memory_bytes{session="claude#1"')" 1
  chk "--cleanup suggests the leftover" "$( (cleanup_mode) 2>/dev/null | grep -c "$KILL 300")" 1
  chk "--cleanup writes how long the leftover has run as hours and minutes" "$( (cleanup_mode) 2>/dev/null | grep "$KILL 300" | grep -c '1h 0m')" 1
  chk "the headline counts the lines listed, and a hidden finding is neither" "$(NOTES=""; SESS_N=2; note 1 "long one" "short one" "fix one"; note 2 "long two" "short two"; note 3 "long hidden" "-"; { verdict; print_notes; } | grep -cE '1 thing to fix now, 1 to look at\. |short (one|two)|long|hidden')" 3
  chk "--tree shows the clang under claude#1" "$( (WANT_TREE=1; tree_mode) 2>/dev/null | grep -cE '(└─|`-) clang')" 1
  local cap; cap=$(mktemp)
  printf '%s\n' '10 1 S 0.5 90000 05:00:00 0:30.00 /Applications/iTerm.app/Contents/MacOS/iTerm2' '100 10 S 1.0 100000 02:00:00 0:10.00 claude --resume' '101 100 S 0.0 9000 01:30:00 0:00.10 node /x/mcp-server.js' > "$cap"
  local one2; one2=$(mktemp); printf '4001 1 S 0.0 9000 02:00:00 00:01.00 /Users/me/.local/bin/claude --resume\n' > "$one2"
  chk "--json lists each session with its agent and pid" "$(bash "${BASH_SOURCE[0]}" --from "$one2" --json 2>/dev/null | grep -o '"agent":"claude","pid":4001')" '"agent":"claude","pid":4001'
  local mk; mk=$(mktemp); printf '%s\n' '5000 1 S 0.0 9000 02:00:00 00:01.00 claude --resume' '5001 5000 S 0.0 9000 02:00:00 00:01.00 <b>hello&amp;' > "$mk"
  chk "--html escapes markup in process names" "$(bash "${BASH_SOURCE[0]}" --from "$mk" --html --tree 2>/dev/null | grep -c '&lt;b&gt;hello&amp;amp;')" 1
  rm -f "$mk"
  chk "--html is a complete page" "$(bash "${BASH_SOURCE[0]}" --from "$one2" --html 2>/dev/null | grep -c '</html>')" 1
  chk "--snippet launchd prints a plist" "$(bash "${BASH_SOURCE[0]}" --snippet launchd 2>/dev/null | grep -c '<key>StartInterval</key>')" 1
  chk "--snippet with an unknown kind fails" "$(bash "${BASH_SOURCE[0]}" --snippet nope >/dev/null 2>&1; echo $?)" 2
  local tw; for tw in 80 100 110; do
    chk "sessions table: header and rows are the same width at $tw columns" "$(COLUMNS=$tw bash "${BASH_SOURCE[0]}" --from "$one2" --sessions --ascii --no-color 2>/dev/null | awk '/^  Agent / { h = length($0) } /^  claude#1/ { r = length($0) } END { print (h == r && h > 0) ? "same" : "differs " h " " r }')" same
  done
  chk "piped, plain yare-doctor prints the report and never opens the tabbed screen" "$(bash "${BASH_SOURCE[0]}" --from "$one2" --tabs 2>&1 | grep -c '^  Agents$')$(bash "${BASH_SOURCE[0]}" --from "$one2" --tabs 2>&1 | grep -c $'\033\\[?1049h')" 10
  chk "the word plain works like --plain" "$(bash "${BASH_SOURCE[0]}" --from "$one2" plain --no-color 2>&1 | grep -c '^  Agents$')" 1
  chk "--sessions shows only the sessions table" "$(bash "${BASH_SOURCE[0]}" --from "$one2" --sessions --no-color 2>/dev/null | grep -c 'claude#1')" 1
  chk "--installed runs and never launches an agent" "$(bash "${BASH_SOURCE[0]}" --from "$one2" --installed --no-color 2>&1 | grep -c 'Coding agents on this')" 1
  rm -f "$one2"
  chk "the report names each agent once in its table and never repeats a process table" "$(bash "${BASH_SOURCE[0]}" --from "$cap" --plain --no-color 2>/dev/null | grep -cE '^  (claude#1 |Process )')" 2
  chk "--from replays a saved process list" "$(bash "${BASH_SOURCE[0]}" --from "$cap" --json 2>/dev/null | grep -o '"agent_sessions":[0-9]*')" '"agent_sessions":1'
  find "$cap" -delete
  chk "--capture trims commands and keeps the process list" "$(bash "${BASH_SOURCE[0]}" --capture | awk 'END { print (NR > 20 ? "ok" : "short") }')" ok
  chk "--capture hides =values and the home folder" "$(bash "${BASH_SOURCE[0]}" --capture | grep -c "$HOME")" 0
  UN_PTS=50; ALL_CPU=200; AG_MB=3072; MEM_GB=36
  chk "agents' share of CPU and memory" "$(blame)" "25 8"
  local ca cb; ca=$(mktemp); cb=$(mktemp)
  printf '%s\n' '{"agent_sessions":2,"agent_memory_mb":900,"health_score":86,"findings":[{"level":"look","text":"3 helpers are left over"},{"level":"look","text":"Looks forgotten: codex#1"}]}' > "$ca"
  printf '%s\n' '{"agent_sessions":3,"agent_memory_mb":500,"health_score":100,"findings":[{"level":"look","text":"7 helpers are left over"},{"level":"look","text":"A new thing appeared"}]}' > "$cb"
  CMP_A=$ca; CMP_B=$cb
  chk "--compare shows memory going down" "$( (compare_mode) 2>/dev/null | grep -c 'agent memory mb.*down 400')" 1
  chk "--compare ignores changed numbers in a finding" "$( (compare_mode) 2>/dev/null | grep -c 'helpers are left over')" 0
  chk "--compare reports a gone and a new finding" "$( (compare_mode) 2>/dev/null | grep -cE 'gone  Looks forgotten|new   A new thing')" 2
  find "$ca" "$cb" -delete
  chk "--zoo names the animal (a small quiet session is a mouse)" "$( (INSTANT=0; zoo_mode) 2>/dev/null | grep -c 'Mouse')" 1
  chk "runs with an empty environment (cron, launchd): no HOME, no PATH" "$(env -i /bin/bash "${BASH_SOURCE[0]}" --check --no-color 2>&1 | grep -ciE 'unbound|command not found|syntax error')" 0
  chk "--completions bash" "$( (COMPL_SHELL=bash; completions_mode) | grep -c 'complete -F')" 1
  chk "--completions zsh" "$( (COMPL_SHELL=zsh; completions_mode) | grep -c compdef)" 1
  procs() { real_procs; }
  # 1b5a) waiting for a person; program versions from install paths
  procs() { printf '%s\n' '10 1 S 0.0 9000 01:00:00 00:01.00 claude' '11 10 S 0.0 900 07:00 00:00.01 sudo -S npm install -g foo' '12 10 S 0.0 900 00:20 00:00.01 sudo ls' '13 10 S 5.0 900 07:00 00:00.01 sudo make install'; }
  INSTANT=0; got=$(scan | awk -F'\t' '$1 == "WAIT" { printf "%s;", $2 }'); INSTANT=1
  chk "a sudo waiting for 7 minutes is reported; a fresh or busy one is not" "$got" "11;"
  chk "program version from an install path" "$(printf 'p10\nn/Users/me/.local/share/claude/versions/2.1.319\nn/usr/lib/x.dylib\np11\nn/opt/homebrew/bin/node\np12\nn/Users/me/.codex/releases/0.166.0-aarch64/bin/codex\n' | parse_versions | tr '\t\n' ' ')" "10 2.1.319 12 0.166.0-aarch64 "
  SCAN=$(printf 'SESS\tclaude#1\t10\nSESS\tclaude#2\t20\nSESS\tclaude#3\t30\nSESS\tcodex#1\t40\n'); VERSIONS=$(printf '10\t2.1.319\n20\t2.1.300\n30\t2.1.319\n40\t0.166.0\n')
  chk "two claude versions at once are reported, one codex version is not" "$(versions_report)" "claude 2.1.319 (claude#1), 2.1.300 (claude#2)"
  procs() { real_procs; }
  # 1b5) stale git locks are found only when no git command is running and the file is old enough; network is added up per session
  local ltmp; ltmp=$(mktemp -d)
  mkdir -p "$ltmp/r/.git" "$ltmp/r/src"
  echo "ref: refs/heads/main" > "$ltmp/r/.git/HEAD"
  : > "$ltmp/r/.git/index.lock"; touch -t 202001010000 "$ltmp/r/.git/index.lock"
  : > "$ltmp/r/.git/HEAD.lock"
  FIXTURE=0; FOLDERS=$(printf '123\t%s\n' "$ltmp/r/src")
  git_running() { return 1; }
  chk "an old index.lock is reported" "$(git_locks | cut -f1 | sed "s#^$ltmp##")" "/r/.git/index.lock"
  chk "a fresh lock is not reported" "$(git_locks | wc -l | tr -d ' ')" 1
  git_running() { return 0; }
  chk "an old lock is still reported while git runs elsewhere" "$(git_locks | wc -l | tr -d ' ')" 1
  : > "$ltmp/r/.git/shallow.lock"; touch -t "$(if [ "$OS" = mac ]; then date -v-5M +%Y%m%d%H%M; else date -d '5 minutes ago' +%Y%m%d%H%M; fi)" "$ltmp/r/.git/shallow.lock"
  rm "$ltmp/r/.git/index.lock"
  chk "a 5-minute-old lock is not reported while git runs, and is when git is idle" "$(git_locks | wc -l | tr -d ' ')$(git_running() { return 1; }; git_locks | wc -l | tr -d ' ')" 01
  git_running() { pgrep -x git >/dev/null 2>&1; }
  find "$ltmp" -depth -delete
  FOLDERS=""
  SCAN=$(printf 'MAP\t10\tclaude#1\nMAP\t11\tclaude#1\nMAP\t12\tcodex#1\nMAP\t13\tleftover\n')
  NET=$(printf '10\t100\t50\n11\t200\t0\n12\t7\t8\n13\t999\t999\n99\t5\t5\n')
  chk "network is added up per session" "$(net_by_session | sort | tr '\t\n' ' ')" "claude#1 300 50 codex#1 7 8 "
  # 1b6) a session starting processes at a runaway rate is flagged
  SCAN=$(printf 'SESS\tcodex#1\t100\t1h\t3\t1.0\t100\t1\t0\t0\t0\t0\t0\t0\t-\t5\t310\t-\t3600\nSESS\tclaude#1\t200\t1h\t3\t1.0\t100\t1\t0\t0\t0\t0\t0\t0\t-\t5\t12\t-\t3600\n')
  chk "a spawn storm is reported, a calm session is not" "$(storms | cut -f1 | tr '\n' ';')" "codex#1;"
  # 1c) two sessions building in one folder are reported; one building, or two in different folders, are not
  SCAN=$(printf 'SESS\tclaude#1\t100\t1h\t3\t1.0\t100\t1\t0\t0\t1\t0\t0\t0\t-\t5\t0\t-\nSESS\tcodex#1\t200\t1h\t3\t1.0\t100\t1\t0\t0\t2\t0\t0\t0\t-\t5\t0\t-\nSESS\tgemini#1\t300\t1h\t3\t1.0\t100\t1\t0\t0\t1\t0\t0\t0\t-\t5\t0\t-\n')
  FOLDERS=$(printf '100\t/w/app\n200\t/w/app\n300\t/w/other\n')
  chk "two sessions building in one folder" "$(collisions)" "$(printf 'app\tclaude#1 and codex#1')"
  FOLDERS=$(printf '100\t/w/app\n200\t/w/elsewhere\n300\t/w/other\n')
  chk "different folders do not collide" "$(collisions)" ""
  procs() { real_procs; }
  # 1z) names, MCP servers and the history of builds
  procs() { cat <<'EOF'
10 1 S 0 1000 01:00:00 00:01.00 /Applications/iTerm.app/Contents/MacOS/iTerm2
100 10 S 1.0 100000 02:00:00 00:10.00 claude
101 100 S 0 90000 01:30:00 00:00.10 npm exec @upstash/context7-mcp@latest
102 101 S 0 90000 01:30:00 00:00.10 node /x/node_modules/@upstash/context7-mcp/dist/index.js
103 100 S 0 90000 01:30:00 00:00.10 node /x/node_modules/@modelcontextprotocol/server-filesystem/dist/index.js /x
104 100 R 90 90000 00:30 00:20.00 node /x/node_modules/jest/bin/jest.js --ci
200 10 S 1.0 100000 02:00:00 00:10.00 codex
201 200 S 0 90000 01:30:00 00:00.10 uvx context7-mcp
EOF
  }
  got=$(INSTANT=0; WANT_TREE=1; scan)
  chk "a build run by node is named after its program" "$(echo "$got" | awk -F'\t' '$1 == "BLIST" { print $7 }')" jest
  chk "MCP servers are named after their package" "$(echo "$got" | awk -F'\t' '$1 == "MCPX" { print $6 }' | sort -u | tr '\n' ,)" "context7-mcp,server-filesystem,"
  procs() { real_procs; }
  local logs_tmp hb; logs_tmp=$(mktemp -d); hb=$(( ($(date +%s) - 7200) / 60 * 60 ))
  hz() { awk -v t="$(( hb + $1 ))" 'BEGIN { z = int(t / 86400) + 719468; r = t % 86400; doe = z % 146097; yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365); doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100)); mp = int((5 * doy + 2) / 153); d = doy - int((153 * mp + 2) / 5) + 1; m = mp + (mp < 10 ? 3 : -9)
    printf "%04d-%02d-%02dT%02d:%02d:%02d.250Z", yoe + int(z / 146097) * 400 + (m <= 2), m, d, int(r / 3600), int(r % 3600 / 60), r % 60 }'; }
  hrun() { # file start end command
    printf '{"cwd":"/w/shop","message":{"content":[{"type":"tool_use","id":"t%s","name":"Bash","input":{"command":"%s"}}]},"timestamp":"%s"}\n{"message":{"content":[{"tool_use_id":"t%s","type":"tool_result"}]},"timestamp":"%s"}\n' "$1$2" "$4" "$(hz "$2")" "$1$2" "$(hz "$3")" >> "$logs_tmp/projects/p/$1.jsonl"; }
  mkdir -p "$logs_tmp/projects/p" "$logs_tmp/sessions"
  hrun a 0 40 'cd /w && CI=1 npm test 2>&1 | tail'; hrun a 100 130 'git commit -m \\"fix; make test\\"'; hrun a 200 260 'cargo build --release'; hrun a 300 9000 'make'
  hrun b 10 80 'npm test'; hrun b 400 410 'echo done'
  printf '{"timestamp":"%s","payload":{"type":"function_call","name":"exec_command","arguments":"{\\"cmd\\":\\"pytest -q\\"}","call_id":"c1"}}\n{"timestamp":"%s","payload":{"type":"function_call_output","call_id":"c1"}}\n' "$(hz 230)" "$(hz 290)" > "$logs_tmp/sessions/r.jsonl"
  got=$(CLAUDE_CONFIG_DIR=$logs_tmp CODEX_HOME=$logs_tmp history_runs 1 | history_sum 1 | awk -F'\t' '$1 == "SUM" { print $2, $3, $4, $5, $6 }')
  chk "history: 4 builds in 3 sessions, all collided, 60 s together, 2 at once" "$got" "4 4 3 60 2"
  # edits: a and b change x.ts 100 s apart (one handover), a and codex change y.ts 90 minutes apart (none), only a changes z.ts
  chk "week share: the link holds the counts the report shows" "$(SHARE=1; YARE_DOCTOR_SITE=https://x.test; CLAUDE_CONFIG_DIR=$logs_tmp CODEX_HOME=$logs_tmp history_body 1 | grep -o 'x.test/w/[0-9-]*$')" "x.test/w/1-$(echo "$got" | awk '{ printf "%d-%d-%d-%d-%d", $1, $2, $3, ($2 ? $4 / 60 + 0.5 : 0), $5 }')"
  hedit() { printf '{"cwd":"/w/shop","message":{"content":[{"type":"tool_use","id":"e%s","name":"Edit","input":{"replace_all":false,"file_path":"%s","new_string":"\\"name\\":\\"Edit\\""}}]},"timestamp":"%s"}\n' "$1$2" "$3" "$(hz "$2")" >> "$logs_tmp/projects/p/$1.jsonl"; }
  hedit a 0 /w/x.ts; hedit b 100 /w/x.ts; hedit b 160 /w/x.ts; hedit a 200 /w/y.ts; hedit a 210 /w/z.ts
  printf '{"timestamp":"%s","type":"turn_context","payload":{"cwd":"/w"}}\n{"timestamp":"%s","payload":{"type":"custom_tool_call","input":"*** Begin Patch\\n*** Update File: y.ts\\n@@"}}\n' "$(hz 1)" "$(hz 5600)" >> "$logs_tmp/sessions/r.jsonl"
  chk "edits: who changed which file is read from the logs" "$(CLAUDE_CONFIG_DIR=$logs_tmp CODEX_HOME=$logs_tmp edit_runs 1 | awk -F'\t' '{ printf "%s%s ", $2, $4 }')" "claude/w/x.ts claude/w/x.ts claude/w/x.ts claude/w/y.ts claude/w/z.ts codex/w/y.ts "
  chk "edits: only a file that went from one agent to another within the hour is shown" "$(HIST_DAYS=1; CLAUDE_CONFIG_DIR=$logs_tmp CODEX_HOME=$logs_tmp edits_mode | awk '/\/w\// { printf "%s %s %s %s;", $1, $2, $3, $4 }')" "/w/x.ts 3 1 2m;"
  # a saved list can hold a process with the same number as this run of the doctor
  chk "--from keeps a process that has the doctor's own pid" "$(bash -c 'printf "70001 1 S 0.0 9000 05:00:00 0:01.00 codex\n%s 70001 S 0.0 9000 04:00:00 0:01.00 node /x/a.js\n" "$$" > "$1/own.txt"; exec bash "$2" --from "$1/own.txt" --json' _ "$logs_tmp" "${BASH_SOURCE[0]}" | grep -o '"processes":[0-9]*' | head -1)" '"processes":2'
  # ping: a turn that ended, one still going, and the words "end_turn" inside a message
  mkdir -p "$logs_tmp/t/projects/p"; hturn() { printf '{"type":"assistant","cwd":"/w/%s","message":{"content":[{"type":"text","text":"\\"stop_reason\\":\\"end_turn\\""}],"stop_reason":"%s"},"timestamp":"%s"}\n' "$1" "$2" "$(hz "$3")" >> "$logs_tmp/t/projects/p/$1.jsonl"; }
  hturn one tool_use 1; hturn two tool_use 1; hturn three end_turn 1
  got=$(CLAUDE_CONFIG_DIR=$logs_tmp/t CODEX_HOME=$logs_tmp/t turn_states 5); hturn one end_turn 2; hturn two tool_use 3
  chk "ping: only the agent whose turn just ended is announced" "$(turns_ended "$got" "$(CLAUDE_CONFIG_DIR=$logs_tmp/t CODEX_HOME=$logs_tmp/t turn_states 5)" | tr '\t' ' ')" "claude one"
  # worktrees: merged and clean, with unsaved work, with its own commit, just made, folder gone
  if command -v git >/dev/null 2>&1; then
    local wr=$logs_tmp/repo w; hgit() { git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null -C "$@" >/dev/null 2>&1; }
    mkdir -p "$wr" "$logs_tmp/w/projects/p"; hgit "$wr" init; hgit "$wr" checkout -b main; hgit "$wr" commit --allow-empty -m a
    for w in "done" dirty ahead new gone; do hgit "$wr" worktree add -b "$w" "$logs_tmp/wt-$w"; [ "$w" = new ] || touch -t 202001010000 "$logs_tmp/wt-$w/.git"; done
    echo x > "$logs_tmp/wt-dirty/x"; hgit "$logs_tmp/wt-ahead" commit --allow-empty -m b; find "$logs_tmp/wt-gone" -delete
    printf '{"cwd":"%s"}\n' "$wr" > "$logs_tmp/w/projects/p/a.jsonl"
    chk "worktrees: only the merged, clean, older one can go" "$(FOLDERS=""; CLAUDE_CONFIG_DIR=$logs_tmp/w worktree_rows | awk -F'\t' '{ n = split($5, a, "-"); print a[n] "=" $1 }' | sort | tr '\n' ' ')" "ahead=look dirty=look done=go gone=gone new=look "
    chk "worktrees: one an agent is working in is in use" "$(FOLDERS="1${TAB}$(git -C "$logs_tmp/wt-done" rev-parse --show-toplevel)"; CLAUDE_CONFIG_DIR=$logs_tmp/w worktree_rows | awk -F'\t' '$5 ~ /wt-done$/ { print $1 }')" busy
  fi
  find "$logs_tmp" -delete
  # 2) the real Mac
  SCAN=$(scan)
  section "THIS $(echo "$MACH" | tr a-z A-Z)" "live readings"
  chk "process list read (more than 20 processes)" "$([ "$(total TOT "" 6)" -gt 20 ] 2>/dev/null && echo ok || echo no)" ok
  chk "load average readable" "$([ -n "$(load1)" ] && echo ok || echo no)" ok
  chk "swap readable" "$([ -n "$(swap_used)" ] && echo ok || echo no)" ok
  chk "memory pressure readable" "$([ -n "$(mem_free_pct)" ] && echo ok || echo no)" ok
  chk "disk space readable" "$([ -n "$(disk_free_gb)" ] && echo ok || echo no)" ok
  chk "power settings readable" "$([ -n "$(energy_mode)" ] && echo ok || echo no)" ok
  if [ "$OS" = mac ]; then
  chk "open-port listing works (lsof exits 1 when nothing is listening, which is fine)" "$(lsof -nP -iTCP -sTCP:LISTEN >/dev/null 2>&1; rc=$?; [ "$rc" -le 1 ] && echo 0 || echo "$rc")" 0
  chk "sleep-lock listing works" "$(pmset -g assertions >/dev/null 2>&1; echo $?)" 0
  fi
  echo
  if (( fail == 0 )); then
    printf '%s%s All %s checks passed.%s\n' "$G$B" "$OK" "$pass" "$X"
  else
    printf '%s%s %s of %s checks failed.%s Please send this line when you report it (it has no personal data):\n' "$R$B" "$NO" "$fail" "$((pass + fail))" "$X"
    echo "yare-doctor $VERSION, bash $BASH_VERSION, $(macos_info), $fail failed"
    return 1
  fi
}

# ---- one number for "how is this Mac doing, because of the agents" ----
# Start at 100; every "act on it" finding costs 20 points, every "worth a look" finding 7. A to F is 90 / 80 / 70 / 55.
# It is a summary of the findings above it, not a benchmark: the list of findings is the real answer.
health_calc() {
  local n1 n2
  n1=$(printf '%s' "$NOTES" | awk -F'\t' '$1 == 1' | wc -l | tr -d ' ')
  n2=$(printf '%s' "$NOTES" | awk -F'\t' '$1 == 2' | wc -l | tr -d ' ')
  HSCORE=$(( 100 - 20 * n1 - 7 * n2 )); if (( HSCORE < 0 )); then HSCORE=0; fi
  if (( HSCORE >= 90 )); then HGRADE=A; elif (( HSCORE >= 80 )); then HGRADE=B; elif (( HSCORE >= 70 )); then HGRADE=C; elif (( HSCORE >= 55 )); then HGRADE=D; else HGRADE=F; fi
  # memory you would get back by closing sessions that look forgotten and the helpers they left behind
  RECLAIM_MB=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" && $12 == 1 { s += $7 } $1 == "LEFT" { s += $4 } END { printf "%d", s }')
}

prepare() { SCAN=$(scan); gather; stand_out; health_calc; }

# limits the user sets with --limit-mem MB, --limit-cpu PERCENT_OF_ONE_CORE, --limit-sessions N (0 = no limit)
over_budget() { # prints one line per limit that is exceeded
  if (( LIMIT_MEM > 0 )) && (( AG_MB > LIMIT_MEM )); then echo "agent sessions hold ${AG_MB} MB, over the limit of ${LIMIT_MEM} MB"; fi
  if (( LIMIT_CPU > 0 )) && awk -v a="$UN_PTS" -v l="$LIMIT_CPU" 'BEGIN { exit !(a > l) }'; then echo "agents and their apps use $(awk -v a="$UN_PTS" 'BEGIN { printf "%.0f", a }')% of a core, over the limit of ${LIMIT_CPU}%"; fi
  if (( LIMIT_SESS > 0 )) && (( SESS_N > LIMIT_SESS )); then echo "${SESS_N} agent sessions are open, over the limit of ${LIMIT_SESS}"; fi
}

# a short, deterministic-per-state one-liner for --vibe and --card
vibe() {
  local n1 n2 f="" pick over=0
  n1=$(printf '%s' "$NOTES" | awk -F'\t' '$1 == 1' | wc -l | tr -d ' ')
  n2=$(printf '%s' "$NOTES" | awk -F'\t' '$1 == 2' | wc -l | tr -d ' ')
  f=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" && $12 == 1 { print $2; exit }')
  if awk -v l="${LOAD:-0}" -v c="$CORES" 'BEGIN { exit !(l / c >= 1.0) }'; then over=1; fi
  local calm=("Everything is humming. Go touch grass." "Calm seas. Your agents are behaving." "Nothing to see here, and that is the point." "A tidy ${MACH}. Somebody is doing their dishes.")
  local none=("No agents running. Your ${MACH} is enjoying the quiet." "Zero agents. Zero problems. Suspicious, but nice." "Silence. Even the fans are taking a break.")
  local busy=("Your ${MACH} is sweating, but it is not the agents. Look at the top CPU user." "Fans spinning? Do not blame the agents this time." "Overloaded, and the agents are innocent. Rare.")
  if (( n1 > 0 )); then echo "Something needs you. Scroll up. Sorry."
  elif [ -n "$f" ]; then echo "$f has been open for ages and is doing nothing. Say goodbye."
  elif (( over )); then pick=$(( RANDOM % ${#busy[@]} )); echo "${busy[$pick]}"
  elif (( n2 > 0 )); then echo "Mostly fine. A couple of things are worth a look."
  elif (( SESS_N == 0 )); then pick=$(( RANDOM % ${#none[@]} )); echo "${none[$pick]}"
  else pick=$(( RANDOM % ${#calm[@]} )); echo "${calm[$pick]}"; fi
}

# ---- --capture: the process list with arguments trimmed, to attach to a bug report or replay with --from FILE ----
# Keeps pid, parent, state, CPU, memory, times and the first four words of each command. Your home folder becomes ~, any
# word containing "=" becomes <arg>, long words are cut. Read it before you share it; nothing is sent anywhere.
capture_mode() {
  # Every command line is kept in shape (so --from FILE detects the same sessions) but anything that could be private is masked:
  # words that are not a known agent, subcommand or ordinary system folder become <arg> or _, and flag values are dropped.
  procs | awk '$1 ~ /^[0-9]+$/' | awk -v home="$HOME" -v AG="$AGENT_BINS $AGENT_ALIAS $AGENT_BINJS" -v PK="$AGENT_PKGS" '
  BEGIN { NAME["nanoclaw"] = 1; m = split(AG, x, " "); for (i = 1; i <= m; i++) { sub(/=.*/, "", x[i]); NAME[x[i]] = 1 }
          m = split(PK, x, " "); for (i = 1; i <= m; i++) { sub(/=.*/, "", x[i]); c = split(x[i], y, "/"); for (j = 1; j <= c; j++) NAME[y[j]] = 1 } }
  function safeseg(s,   l) {
    sub(/@[^\/@]*$/, "", s); l = tolower(s)
    if (s == "" || s == "~" || s == "." || s == ".." || (l in NAME)) return 1
    if (l ~ /^v?[0-9]+(\.[0-9a-z]+)+(-[a-z0-9.]+)?$/) return 1
    if (l ~ /\.app$/) return 1
    if (l ~ /^(usr|local|bin|sbin|lib|lib64|libexec|opt|homebrew|cellar|node_modules|applications|library|system|private|var|tmp|share|versions|releases|dist|contents|macos|resources|frameworks|venv|site-packages|node|nodejs|npm|npx|bun|uv|tools|packages|plugins|cache|vendor|current|latest|stable|extensions|helpers|helper|app|build|index|cli|main|bin\.js|index\.js|cli\.js|main\.js|cli\.mjs|index\.mjs|aarch64-apple-darwin|x86_64-apple-darwin|python[0-9.]*|application|support|nvm|asdf|pyenv|volta|fnm|deno|cargo|mise|n|pnpm|yarn)$/) return 1
    if (l ~ /^\.(local|nvm|npm|npm-global|bun|cargo|claude|codex|hermes|opencode|continue|config|cache|volta|asdf|pyenv|fnm|deno|cursor|bin|kilocode|augment|qwen|factory|goose|amp|gemini|aider|kimi|copilot|kiro|cline|crush|plandex|openhands|devin|npm-packages|yarn|pnpm)$/) return 1
    if (l ~ /^@(anthropic-ai|openai|google|github|sourcegraph|qwen-code|augmentcode|charmland|continuedev|kilocode|zed-industries|agentclientprotocol)$/) return 1
    if (l ~ /^(claude|codex|gemini|opencode|aider|cursor-agent|amp|goose|crush|droid|qwen|kiro|kiro-cli|copilot|hermes|hermes-agent|hermes_cli|auggie|cline|plandex|openhands|kimi|devin|grok|junie|jules|agy|antigravity|kilo|kilocode|continue)(-code|-cli|-agent|-ai|-chat|-sdk|-acp|-darwin-arm64|-darwin-x64|-darwin-universal)*(\.(js|mjs|cjs|exe|py))?$/) return 1
    return 0
  }
  function known(w,   l) {
    l = tolower(w); if (l in NAME) return 1
    return (l ~ /^(claude|codex|gemini|opencode|aider|cursor-agent|amp|goose|crush|droid|qwen|kiro|kiro-cli|copilot|hermes|auggie|cline|plandex|openhands|kimi|devin|grok|junie|jules|agy|antigravity|kilo|kilocode|continue|claude-code|codex-cli|gemini-cli|qwen-code|opencode-ai|aider-chat|kimi-cli|cn|login|logout|update|upgrade|doctor|config|completion|install|uninstall|setup-token|migrate-installer|auth|plugin|plugins|mcp|version|help|session|run|web|acp|serve|app-server|daemon|pid-update-loop|exec|x|dlx|tool|resume|chat|tui|listen|stdio|start|build|test|dev|watch|install|add|remove|npm|node|bun|deno|python|python3)$/)
  }
  function sw(w,   n, p, i, o) {
    if (substr(w, 1, 1) == "-") {
      if (index(w, "=")) return substr(w, 1, index(w, "=")) "<arg>"
      if (w ~ /^--[A-Za-z0-9][A-Za-z0-9-]*$/ || w ~ /^-[A-Za-z0-9]$/) return w
      return "-<arg>"
    }
    if (index(w, "/")) {
      n = split(w, p, "/"); o = ""
      for (i = 1; i <= n; i++) o = o (i > 1 ? "/" : "") (safeseg(p[i]) ? p[i] : "_")
      return o
    }
    if (known(w)) return w
    return "<arg>"
  }
  { out = $1 " " $2 " " $3 " " $4 " " $5 " " $6 " " $7
    line = ""; for (i = 8; i <= NF; i++) line = line (i > 8 ? " " : "") $i
    gsub(home, "~", line)
    n = split(line, t, " "); cmd = ""
    for (k = 1; k <= n && k <= 12; k++) {
      w = sw(t[k])
      if (k == 1 && !index(t[k], "/") && t[k] ~ /^[A-Za-z0-9._+-]+$/) w = t[k]   # the program name itself is not private
      if (k == 1 && index(t[k], "/")) { m = split(t[k], q, "/"); sub(/\/[^\/]*$/, "", w); w = w "/" q[m] }   # the program name itself is not private
      cmd = cmd (k > 1 ? " " : "") w
    }
    if (index(line, ".hermes/hermes-agent") && !index(cmd, "hermes-agent")) cmd = cmd " ~/.hermes/hermes-agent"
    print out " " cmd }'
}

# share of the Mac that the agents (and the apps they run in) account for, as whole percents: "cpu mem"
blame() {
  awk -v u="$UN_PTS" -v a="$ALL_CPU" -v m="$AG_MB" -v g="$MEM_GB" 'BEGIN { c = (a > 0) ? 100 * u / a : 0; if (c > 100) c = 100; printf "%d %d", c, (g > 0) ? 100 * m / (g * 1024) : 0 }'
}

# ---- --slow: why the ${MACH} may feel slow right now, and whether the agents are to blame ----
slow_mode() {
  prepare
  banner "why is it slow?"
  section "WHAT IS LIKELY SLOWING IT DOWN" "the most serious findings first"
  local causes; causes=$(printf '%s' "$NOTES" | awk -F'\t' '$1 <= 2' | sort -t"$TAB" -k1,1n | head -4)
  if [ -n "$causes" ]; then
    printf '%s\n' "$causes" | uawk -F'\t' "$AWKLIB"'{ n++; printf "  %s%d.%s %s\n", BLD, n, RST, paint(wrap($2, W - 8, "     ")) }'
  else
    printf '  %s%s Nothing obvious: no memory pressure, no overload, no throttling, no backup or indexing job.%s\n' "$G" "$OK" "$X"
  fi
  section "ARE THE AGENTS TO BLAME?"
  local bc bm; read -r bc bm <<< "$(blame)"
  local verdict="mostly not"
  if (( bc >= 50 || bm >= 50 )); then verdict="yes, largely"; elif (( bc >= 25 || bm >= 25 )); then verdict="partly"; fi
  uawk -v bc="$bc" -v bm="$bm" -v v="$verdict" -v ns="$SESS_N" "$AWKLIB"'BEGIN {
    printf "  %-8s %s %s%d%%%s of all CPU use is agents and the apps they run in\n", "CPU", gbar(bc / 100, 20), BLD, bc, RST
    printf "  %-8s %s %s%d%%%s of memory is held by agent sessions\n", "Memory", gbar(bm / 100, 20), BLD, bm, RST
    col = (v == "mostly not") ? GRN : (v == "partly") ? YEL : RED
    printf "\n  %s%s%s%s  with %d %s open\n", col, BLD, v, RST, ns, (ns == 1 ? "session" : "sessions")
  }'
}

# ---- --compare BEFORE.json AFTER.json: what changed between two runs ----
compare_mode() {
  banner "compare"
  jnum() { grep -o "\"$2\":[-0-9.]*" "$1" | head -1 | cut -d: -f2; }
  jtexts() { grep -oE '"text":"([^"\\]|\\.)*"' "$1" | sed 's/^"text":"//; s/"$//' | sort -u; }
  section "WHAT CHANGED" "left is before, right is after; green is better"
  local rows="" k
  for k in agent_sessions agent_memory_mb agent_cpu_points_one_core possible_leftovers forgotten_sessions idle_helpers idle_helper_mb ports_held health_score load_1m; do
    rows="${rows}${k}	$(jnum "$CMP_A" $k)	$(jnum "$CMP_B" $k)"$'\n'
  done
  printf '%s' "$rows" | uawk -F'\t' -v AR="$ARW" "$AWKLIB"'
    NF == 3 && $2 != "" && $3 != "" {
      d = $3 - $2; good = ($1 == "health_score") ? (d > 0) : (d < 0); bad = ($1 == "health_score") ? (d < 0) : (d > 0)
      nm = $1; gsub(/_/, " ", nm)
      col = (d == 0) ? DIM : good ? GRN : bad ? RED : DIM
      if (d == 0) printf "  %-30s %10s  %s  %10s   %sno change%s\n", nm, $2, AR, $3, DIM, RST
      else printf "  %-30s %10s  %s  %10s   %s%s %.4g%s\n", nm, $2, AR, $3, col, (d > 0 ? "up" : "down"), (d < 0 ? -d : d), RST
    }'
  local gone new
  # findings are matched with their numbers blanked out, so "3 sessions" turning into "4 sessions" is not a new finding
  gone=$(awk 'FNR == NR { t = $0; gsub(/[0-9][0-9.,]*/, "#", t); b[t] = 1; next } { t = $0; gsub(/[0-9][0-9.,]*/, "#", t); if (!(t in b)) print }' <(jtexts "$CMP_B") <(jtexts "$CMP_A"))
  new=$(awk 'FNR == NR { t = $0; gsub(/[0-9][0-9.,]*/, "#", t); b[t] = 1; next } { t = $0; gsub(/[0-9][0-9.,]*/, "#", t); if (!(t in b)) print }' <(jtexts "$CMP_A") <(jtexts "$CMP_B"))
  section "FINDINGS"
  if [ -n "$gone" ]; then printf '%s\n' "$gone" | uawk -v OKM="$OK" "$AWKLIB"'{ printf "  %s%s%s %sgone%s  %s\n", GRN, OKM, RST, GRN, RST, fit($0, W - 14) }'; fi
  if [ -n "$new" ]; then printf '%s\n' "$new" | uawk "$AWKLIB"'{ printf "  %s%s%s %snew%s   %s\n", YEL, DOT, RST, YEL, RST, fit($0, W - 14) }'; fi
  if [ -z "$gone$new" ]; then printf '  %sThe findings are the same.%s\n' "$D" "$X"; fi
}

# ---- --zoo: every session as the animal it behaves like ----
zoo_mode() {
  prepare
  banner "the agent zoo"
  section "YOUR ZOO" "each session is the animal it behaves like right now"
  if (( SESS_N == 0 )); then printf '  %sThe zoo is empty. Open an agent and come back.%s\n' "$D" "$X"; return; fi
  local utf=1; [ "$RUL" = "-" ] && utf=0
  echo "$SCAN" | uawk -F'\t' -v utf="$utf" "$AWKLIB"'
    $1 == "MCPS" { mc[$2] = $3; next }
    $1 == "SESS" {
      lab = $2; cpu = $6; mem = $7; age = $19; quiet = $16; sp = $17; procs = $5; idle = $9
      if ($12 == 1 || (quiet > 7200 && cpu < 1)) { an = "Sloth"; em = "🦥"; ch = "S"; why = (quiet >= 3600 ? "has not moved in " int(quiet / 3600) "h" : "fast asleep") }
      else if (cpu >= 50) { an = "Cheetah"; em = "🐆"; ch = "C"; why = "sprinting at " cpu_of(cpu) " of the CPU" }
      else if (sp >= 20) { an = "Rabbit"; em = "🐇"; ch = "R"; why = sprintf("%d processes started in the last minute", sp) }
      else if (mem >= 1500) { an = "Elephant"; em = "🐘"; ch = "E"; why = "holds " mb(mem) }
      else if (mc[lab] >= 3) { an = "Octopus"; em = "🐙"; ch = "O"; why = mc[lab] " MCP servers on the go" }
      else if (age >= 21600) { an = "Tortoise"; em = "🐢"; ch = "T"; why = "steady, open for " int(age / 3600) "h" }
      else if (procs <= 3 && mem < 200) { an = "Mouse"; em = "🐭"; ch = "M"; why = "tiny: " pl(procs, "process", "processes") ", " mb(mem) }
      else { an = "Owl"; em = "🦉"; ch = "W"; why = "calm and watching" }
      printf "  %s %s%s%-12s%s %s%-9s%s %s%s%s\n", (utf ? em : "[" ch "]"), scol(lab), BLD, lab, RST, BLD, an, RST, DIM, why, RST
    }'
  printf '\n  %s%s%s\n' "$D" "$(vibe)" "$X"
}

# ---- --vibe: how the ${MACH} feels, in one line ----
vibe_mode() { prepare; printf '%s%s%s\n' "$B" "$(vibe)" "$X"; }

# ---- --card: a compact summary that fits a screenshot ----
card() {
  prepare
  local w=58 plain top bot gcol
  local mem_used=$(( 100 - ${FREE:-100} ))
  local hl V="│" tl="╭" tr="╮" bl="╰" br="╯"
  hl=$(printf '%*s' $((w + 2)) '' | sed "s/ /$RUL/g")
  if [ "$RUL" = "-" ]; then V="|"; tl="+"; tr="+"; bl="+"; br="+"; fi
  top="$tl$hl$tr"; bot="$bl$hl$br"
  crow() { printf '%s %s%*s %s\n' "$V" "$2" $((w - ${#1})) "" "$V"; }
  gcol=$X; case $HGRADE in A|B) gcol=$G ;; C) gcol=$Y ;; D) gcol=$Y ;; *) gcol=$R ;; esac
  local bar_cpu bar_mem bar_ag
  bar_cpu=$(uawk -v f="$(awk -v a="${ALL_CPU:-0}" -v c="$CORES" 'BEGIN { v = a / c / 100; if (v > 1) v = 1; printf "%.3f", v }')" "$AWKLIB"'BEGIN { printf "%s", gbar(f, 18) }')
  bar_mem=$(uawk -v f="$(awk -v u="$mem_used" 'BEGIN { printf "%.3f", u / 100 }')" "$AWKLIB"'BEGIN { printf "%s", gbar(f, 18) }')
  bar_ag=$(uawk -v f="$(awk -v u="$AG_PCT" 'BEGIN { printf "%.3f", u / 100 }')" "$AWKLIB"'BEGIN { printf "%s", gbar(f, 18) }')
  printf '%s%s%s\n' "$D" "$top" "$X"
  local title="yare-doctor" right="health ${HSCORE}/100  ${HGRADE}"
  plain="$title$(printf '%*s' $((w - ${#title} - ${#right})) '')$right"
  crow "$plain" "$B$C$title$X$(printf '%*s' $((w - ${#title} - ${#right})) '')${D}health${X} ${gcol}${B}${HSCORE}/100  ${HGRADE}${X}"
  crow "${OSINFO#*, } $MID ${MEM_GB} GB $MID ${OSINFO%%,*}" "$D${OSINFO#*, } $MID ${MEM_GB} GB $MID ${OSINFO%%,*}$X"
  crow "" ""
  cpu_use=$(awk -v a="${ALL_CPU:-0}" -v c="$CORES" 'BEGIN { printf "%.0f", a / c }'); plain="CPU     xxxxxxxxxxxxxxxxxx  ${cpu_use}% in use · load ${LOAD:-?}"
  crow "$plain" "${CO}CPU${X}     $bar_cpu  ${B}${cpu_use}%${X} in use · load ${LOAD:-?}"
  plain="Memory  xxxxxxxxxxxxxxxxxx  ${mem_used}% used $MID swap $(fmt_size "${SWAP:-0M}")"
  crow "$plain" "${CP}Memory${X}  $bar_mem  ${B}${mem_used}%${X} used $MID swap $(fmt_size "${SWAP:-0M}")"
  plain="Agents  xxxxxxxxxxxxxxxxxx  $(pl "$SESS_N" session) $MID $(fmt_size "${AG_MB}M")"
  crow "$plain" "${CM}Agents${X}  $bar_ag  ${B}$(pl "$SESS_N" session)${X} $MID $(fmt_size "${AG_MB}M")"
  crow "" ""
  local heavy; heavy=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" && $7 > m { m = $7; l = $2 } END { if (l != "") printf "%s (%d MB)", l, m }')
  if [ -n "$heavy" ]; then crow "heaviest: $heavy" "heaviest: $CM$heavy$X"; fi
  crow "reclaimable: $(fmt_size "${RECLAIM_MB}M")" "reclaimable: ${B}$(fmt_size "${RECLAIM_MB}M")${X}"
  local fn; fn=$(printf '%s' "$NOTES" | awk -F'\t' '$1 <= 2' | wc -l | tr -d ' ')
  crow "findings: $fn $( [ "$fn" = 1 ] && echo needs || echo need) a look" "findings: ${B}$fn${X} $( [ "$fn" = 1 ] && echo needs || echo need) a look"
  crow "" ""
  local v; while IFS= read -r v; do v=${v%"${v##*[! ]}"}; crow "$v" "$D$v$X"; done <<< "$(vibe | fold -s -w "$w")"
  printf '%s%s%s\n' "$D" "$bot" "$X"
  card_share
}
# Sharing is the one thing that uses the network, and only when you press s or o under the card in a terminal:
# it uploads the numbers on the card (no names, paths or commands) and gets back a short link like /c/k3T9xQ2a.
card_share() {
  if ! { [ -t 0 ] && [ -t 1 ] && [ -z "$FROM_FILE" ]; }; then
    printf '%sTo share this card as a picture, run yare-doctor card in a terminal and press s.%s\n' "$D" "$X"
    return 0
  fi
  local k="" url
  printf '%sPress s to share: it uploads only the numbers on this card and gives you a short link. Nothing is sent otherwise.%s\n' "$D" "$X"
  printf '\n  %s%ss%s share and copy the link   %s%so%s share and open it   %sany other key: done%s ' "$B" "$C" "$X" "$B" "$C" "$X" "$D" "$X"
  IFS= read -rsn1 -t 60 k || true
  case $k in
    s|S|o|O) ;;
    *) printf '\r\033[K'; return 0 ;;
  esac
  printf '\r\033[K  %sUploading the card...%s' "$D" "$X"
  if ! url=$(card_upload); then
    printf '\r\033[K  Could not upload the card (no network, or the site is down). Nothing was shared.\n'
    return 0
  fi
  printf '\r\033[K  %s%sYour card:%s \033]8;;%s\033\\%s\033[4m%s%s\033]8;;\033\\\n' "$G" "$B" "$X" "$url" "$C" "$url" "$X"
  case $k in
    s|S) if printf '%s' "$url" | to_clipboard; then printf '  %sCopied. Paste it into a post and it shows as a picture of the card.%s\n' "$D" "$X"; fi ;;
    o|O) open_link "$url" 2>/dev/null || printf '  Could not open a browser. The link is above.\n' ;;
  esac
}
# The clipboard and the browser, by whatever this system has
to_clipboard() {
  if command -v pbcopy >/dev/null 2>&1; then pbcopy 2>/dev/null
  elif command -v clip.exe >/dev/null 2>&1; then clip.exe 2>/dev/null
  elif [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-copy >/dev/null 2>&1; then wl-copy 2>/dev/null
  elif [ -n "${DISPLAY:-}" ] && command -v xclip >/dev/null 2>&1; then xclip -selection clipboard 2>/dev/null
  elif [ -n "${DISPLAY:-}" ] && command -v xsel >/dev/null 2>&1; then xsel -ib 2>/dev/null
  else cat >/dev/null; return 1; fi
}
open_link() {
  if [ "$OS" = mac ]; then open "$1"
  elif [ "$OS" = win ] || (( WSL )); then explorer.exe "$1" || true   # explorer reports 1 even when it worked
  else xdg-open "$1" >/dev/null 2>&1; fi
}
# The numbers on the card, as the JSON body the site expects (the same keys as the old long link).
card_json() {
  local chip findings
  chip=$(printf '%s' "${OSINFO#*, }" | sed 's/^Apple //' | tr ' ' '-' | tr -cd 'A-Za-z0-9-' | cut -c1-24)
  findings=$(printf '%s' "$NOTES" | awk -F'\t' '$1 <= 2' | wc -l | tr -d ' ')
  printf '{"s":%d,"g":"%s","a":%d,"m":%d,"l":%d,"f":%d,"r":%d,"c":"%s","v":"%s"}' \
    "$HSCORE" "$HGRADE" "$SESS_N" "${AG_MB:-0}" "${LEFT_N:-0}" "$findings" "${MEM_GB:-0}" "$chip" "$VERSION"
}
# Upload the card; prints its short link. Fails (non-zero) on any network or server error.
card_upload() {
  local res url
  # -L with --proto-redir: follow the site's redirects (a 308 keeps the POST), but only to https
  res=$(curl -fsSL --proto-redir '=https' --max-time 15 -X POST -H 'Content-Type: application/json' --data "$(card_json)" \
    "${YARE_DOCTOR_SITE:-https://meetyare.dev}/api/cards?utm_source=card" 2>/dev/null) || return 1
  url=$(printf '%s' "$res" | sed -n 's/.*"url":"\([^"]*\)".*/\1/p')
  case $url in https://*|http://localhost*) printf '%s\n' "$url" ;; *) return 1 ;; esac
}

# ---- --awards: fun superlatives for the sessions ----
awards() {
  prepare
  banner "awards"
  section "HALL OF FAME" "who is doing what, with a straight face"
  if (( SESS_N == 0 )); then printf '  %sNo agents running, so nobody gets a trophy. Everyone gets a participation sticker.%s\n' "$D" "$X"; return; fi
  uawk -F'\t' "$AWKLIB"'
    FNR == 1 { fi++ }
    fi == 1 { nt[$1] = $2 + $3; next }
    $1 == "MCPS" { mc[$2] = $3; next }
    $1 == "SESS" { n++; l[n] = $2; net[n] = nt[$2] + 0; mcn[n] = mc[$2] + 0; age[n] = $19; procs[n] = $5; cpu[n] = $6; mem[n] = $7; cm[n] = $8; idm[n] = $10; bld[n] = $11; quiet[n] = $16; host[n] = $15; spawn[n] = $17 }
    function best(arr, dir,   i, b) { b = 1; for (i = 2; i <= n; i++) if ((dir > 0 && arr[i] > arr[b]) || (dir < 0 && arr[i] < arr[b])) b = i; return b }
    function award(title, who, what) { printf "  %-17s %s%s%s  %s%s%s\n", title, scol(who), pad(who, 14), RST, DIM, what, RST }
    END {
      i = best(mem, 1);   award("The Heavyweight", l[i], sprintf("holds %s", mb(mem[i])))
      i = best(cpu, 1);   if (cpu[i] >= 1) award("The Sprinter", l[i], sprintf("%s of the CPU right now", cpu_of(cpu[i])))
      i = best(cm, 1);    if (cm[i] >= 1) award("The Workhorse", l[i], sprintf("%d CPU-%s used so far", cm[i], (cm[i] == 1 ? "minute" : "minutes")))
      i = best(age, 1);   award("The Marathoner", l[i], sprintf("open for %s", human2(age[i])))
      i = best(procs, 1); award("The Crowd", l[i], sprintf("%d processes in one session", procs[i]))
      i = best(idm, 1);   if (idm[i] >= 20) award("The Packrat", l[i], sprintf("%s of helpers sitting idle", mb(idm[i])))
      i = best(spawn, 1); if (spawn[i] >= 20) award("The Spawner", l[i], sprintf("%d processes started in the last minute", spawn[i]))
      i = best(mcn, 1);   if (mcn[i] >= 2) award("The Toolbelt", l[i], sprintf("%d MCP servers running", mcn[i]))
      i = best(net, 1);   if (net[i] >= 5242880) award("The Chatterbox", l[i], sprintf("%s over the network", mb(net[i] / 1048576)))
      i = best(bld, 1);   if (bld[i] >= 1) award("The Builder", l[i], sprintf("%s running", pl(bld[i], "build or test", "builds and tests")))
      i = best(quiet, 1); if (quiet[i] > 3600) award("The Sleeper", l[i], sprintf("nothing started for %s", human2(quiet[i])))
      if (n >= 2) { i = best(mem, -1); award("The Minimalist", l[i], sprintf("only %s", mb(mem[i]))) }
    }
    function human2(s,   d, h, m) { d = int(s / 86400); h = int((s % 86400) / 3600); m = int((s % 3600) / 60); if (d > 0) return d "d " h "h"; if (h > 0) return h "h " m "m"; return m "m" }' <(printf '%s\n' "$NETSESS") <(echo "$SCAN")
  local trouble; trouble=$(echo "$SCAN" | awk -F'\t' '$1 == "TOP" && $3 == "-" { k = $6; c[k]++; cpu[k] += $4 } END { for (k in c) printf "%s\t%.0f\t%d\n", k, cpu[k], c[k] }' | sort -t"$TAB" -k2 -nr | head -1)
  if [ -n "$trouble" ]; then
    printf '  %-17s %-14s  %s%s%% of the CPU, and it is not even an agent%s\n' "The Troublemaker" "$(echo "$trouble" | cut -f1)" "$D" "$(pct "$(echo "$trouble" | cut -f2)")" "$X"
  fi
  printf '\n  %s%s%s\n' "$D" "$(vibe)" "$X"
}

# ---- --rules: every rule and threshold this tool uses, so nothing is a black box ----
rules_mode() {
  banner "rules"
  section "WHAT COUNTS AS A CODING AGENT" "by program name, or by the script an interpreter runs"
  agent_labels | awk '{ if (length(l) + length($0) > 96) { print "  " l; l = "" } l = l (l == "" ? "" : "  ") $0 } END { print "  " l }'
  printf '\n'
  cat <<'EOF'
  - antigravity is the program agy, mistral-vibe is vibe, amazon-q is q chat, rovo-dev is acli rovodev.
  - Names that other programs use too (coder, snow, duo, forge, cmd) need more proof, such as the package they run from.
  - Not in the list? A program that starts MCP servers, speaks the Agent Client Protocol or takes agent-style flags is shown
    as "looks like a coding agent". YARE_DOCTOR_AGENTS=name counts it from then on.
  - Also found when launched through node, bun, deno, python, ruby, uv, uvx, npx, bunx or pnpm,
    for example `node .../@google/gemini-cli/...` or `python -m aider`. Only the script or module the interpreter
    runs counts; its arguments never do (`node server.js --name claude` is not a Claude session).
  - Desktop apps (the Contents/MacOS binary of Claude.app, Codex.app, Cursor.app ...) are hosts, not agents.
    An agent inside an app bundle still counts: Contents/Resources/.../codex, the `agy --hub` that
    Antigravity runs, and the claude.app that the Claude desktop app runs for its Code tab.
  - Not a session: --version, --help, login, logout, update, upgrade, doctor, config, completion, install,
    mcp, auth, plugin. `goose` counts only for session / run / web / acp; `hermes` only for the Hermes agent.
  - openclaw, nanobot, zeroclaw and picoclaw count only for a chat you have open. Their gateway is a background service.
  - Helper processes of apps (--type=, "helper") are never agents. This script and its own tools are ignored.
EOF
  section "SESSIONS" "everything below an agent is one session"
  cat <<'EOF'
  - The topmost agent above a process is its session. An agent inside another agent is part of the outer session.
  - Labels (claude#1, claude#2 ...) go oldest first, so they stay put while sessions come and go.
  - The host is the app or program the session runs in: a terminal, an editor, an agent app, tmux or ssh.
EOF
  section "THRESHOLDS" "what makes a finding"
  cat <<'EOF'
  looks forgotten      open over 12 hours and under 0.5% CPU in total
  idle helper          alive over 30 minutes, under 1% CPU, almost no CPU time used (MCP servers look like this)
  possible runaway     a process in a session at 70%+ CPU for 10+ minutes
  hung build           a compiler or linker running 15+ minutes at under 0.5% CPU
  leftover             no parent, alive over 30 minutes, and an agent helper, MCP server, headless browser,
                       language server or dev server
  same helper repeated started 3+ times inside agent sessions
  big memory holder    300 MB or more
  many open files      2,000+ in one session, 60% of the system limit overall
  busy background      25%+ CPU, started by something that has already exited
  CPU measure          two samples of cumulative CPU time about 0.7 s apart (not ps's lifetime average)
  overloaded           load average at or above the number of cores AND half the CPU in use (a high load with a quiet CPU is only noted)
  collided (week)      builds or tests of two different sessions that overlapped by a second or more; commands over
                       30 minutes are left out, since they mostly sat waiting for your OK
  health score         100, minus 20 per "act on it" and 7 per "worth a look" (A 90, B 80, C 70, D 55)
EOF
  printf '\n%sAll of this is read-only. On a Mac: ps, sysctl, pmset, vm_stat, ioreg, tmutil (status), lsof (listing). On Linux: ps and /proc. On Windows: one PowerShell query. week, history and disk also read the folders the agents keep in your home folder. No files written; no network (sharing a card is the one exception, and only when you press s).%s\n' "$D" "$X"
}

# ---- --tree [LABEL]: every process a session started, as a tree ----
tree_mode() {
  WANT_TREE=1; prepare
  banner "process tree"
  tree_body
}
tree_body() {
  if (( SESS_N == 0 )); then printf '\n  %sNo coding agent found running.%s\n' "$D" "$X"; return; fi
  uawk -F'\t' -v want="$TREE_LABEL" -v redact="$REDACT" -v uni="$([ "$DOT" = "●" ] && echo 1 || echo 0)" "$AWKLIB$DOINGLIB"'
    FNR == 1 { fi++ }
    fi == 1 { if (NF == 2) { n = split($2, a, "/"); fold[$1] = a[n] } next }
    fi == 2 { br[$1] = $2; next }
    $1 == "SESS" { sl[++ns] = $2; sroot[$2] = $3; sage[$2] = $4; sproc[$2] = $5; scpu[$2] = $6; smem[$2] = $7; idn[$2] = $9; idm[$2] = $10; forgot[$2] = $12; stp[$2] = $13; nest[$2] = $14; shost[$2] = $15; quiet[$2] = $16; last[$2] = $18; next }
    $1 == "MCPS" { mcp[$2] = $3; next }
    $1 == "PROC" { pid = $2; ppid[pid] = $3; own[pid] = $4; pcpu[pid] = $5; pmem[pid] = $6; page[pid] = $7; pname[pid] = $8; np++; byparent[$3] = byparent[$3] " " pid; next }
    { doing_read() }
    function sorted(par, out,   a, n, i, j, t) {
      n = split(byparent[par], a, " ")
      for (i = 2; i <= n; i++) { t = a[i]; j = i - 1; while (j > 0 && pmem[a[j]] < pmem[t]) { a[j + 1] = a[j]; j-- } a[j + 1] = t }
      for (i = 1; i <= n; i++) out[i] = a[i]
      return n
    }
    function label(pid,   x) { x = pname[pid]; if (redact + 0) sub(/ .*/, "", x); return x }
    function line(g, name, c, m, a,   k) { k = NW - 2 - ulen(g); if (k < 12) k = 12; print "    " DIM g RST pad(name, k) "  " rp(c, 6) "  " rp(m, 9) "  " DIM rp(a, 8) RST }
    function leaf(p) { return !(byparent[p] ~ /[0-9]/) }
    function show(pid, prefix, tail, depth,   kids, n, i, h, j, k, m, item, times, tot, used) {
      line(prefix (depth ? (tail ? END_ : TEE) : ""), label(pid), cpu_of(pcpu[pid]), mb(pmem[pid]), page[pid])
      n = sorted(pid, kids); m = 0
      # three or more identical leaf siblings collapse into one line
      for (i = 1; i <= n; i++) {
        k = kids[i]; if (k in used) continue
        item[++m] = k; times[m] = 1; tot[m] = pmem[k]
        if (!leaf(k)) continue
        j = 0; for (h = i + 1; h <= n; h++) if (pname[kids[h]] == pname[k] && leaf(kids[h])) j++
        if (j < 2) continue
        for (h = i + 1; h <= n; h++) if (pname[kids[h]] == pname[k] && leaf(kids[h])) { used[kids[h]] = 1; times[m]++; tot[m] += pmem[kids[h]] }
      }
      for (i = 1; i <= m; i++) {
        j = prefix (depth ? (tail ? "   " : BAR) : "")
        if (times[i] > 1) line(j (i == m ? END_ : TEE), label(item[i]) "  x" times[i], "", mb(tot[i]), "")
        else show(item[i], j, i == m, depth + 1)
      }
    }
    END {
      TEE = uni ? "├─ " : "|- "; END_ = uni ? "└─ " : "`- "; BAR = uni ? "│  " : "|  "
      NW = W - 31; if (NW > 58) NW = 58
      print "  " DIM pad("Agent", 14) "  " pad("Doing", NW - 16) "  " rp("CPU", 6) "  " rp("Memory", 9) "  " rp("Open", 8) RST
      for (s = 1; s <= ns; s++) {
        l = sl[s]; if (want != "" && l != want) continue
        if (printed++) print ""
        d = doing(l, forgot[l], quiet[l], last[l], 0)
        print "  " MAG BLD pad(l, 14) RST "  " DC pad(d, NW - 16) RST "  " BLD rp(cpu_of(scpu[l]), 6) "  " rp(mb(smem[l]), 9) "  " rp(sage[l], 8) RST
        x = details(l, (sroot[l] in fold) ? fold[sroot[l]] : "", (sroot[l] in br) ? br[sroot[l]] : "", mcp[l], nest[l], stp[l], idn[l], idm[l], shost[l])
        if (x != "") print "    " DIM fit(x, W - 6) RST
        # the session root is the process whose parent is not part of the session; an agent with nothing under it needs no tree
        if (sproc[l] > 1) for (pid in own) if (own[pid] == l && !(ppid[pid] in own && own[ppid[pid]] == l)) show(pid, "", 1, 0)
      }
      if (want == "" && yn != "") print "\n  " YEL BLD pad("You", 14) RST "  " pad("building: " yn " " yt, NW - 16) "  " rp(cpu_of(yc), 6)
      if (want != "" && !(want in sroot)) { printf "\n  %sNo session called %s. Labels: ", DIM, want; for (s = 1; s <= ns; s++) printf "%s ", sl[s]; printf "%s\n", RST }
    }' <(printf '%s\n' "$FOLDERS") <(printf '%s\n' "$BRANCHES") <(echo "$SCAN")
}

# ---- week, history [DAYS]: did agents' builds run at the same time? Read from the logs the agents already keep ----
# Claude Code and Codex write every command they run, with its time, to files in your home folder. This reads only the start and
# end time of each command and which program it ran, keeps the builds and tests, and lines the sessions up next to each other.
# One row per build: start, end, agent, session number, "npm test", folder (or "bg" as the end for one started in the background).
history_runs() { # $1 = days
  local dirs=() d
  for d in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" "${CODEX_HOME:-$HOME/.codex}/sessions" "${CODEX_HOME:-$HOME/.codex}/archived_sessions"; do [ -d "$d" ] && dirs+=("$d"); done
  (( ${#dirs[@]} )) || return 0
  find "${dirs[@]}" -name '*.jsonl' -type f -mtime "-$1" -print0 2>/dev/null \
    | LC_ALL=C xargs -0 grep -HF -e '"name":"Bash"' -e '"tool_use_id":"' -e '"type":"function_call' /dev/null 2>/dev/null \
    | LC_ALL=C awk -v since="$(( $(date +%s) - $1 * 86400 ))" "$BUILDLIB"'
    function epoch(s,   y, m, d, e, yoe, doy) { # 2026-12-22T03:07:34.123Z as seconds
      y = substr(s, 1, 4) + 0; m = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
      if (m <= 2) y--; e = int(y / 400); yoe = y - e * 400; doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
      return sprintf("%.3f", (e * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468) * 86400 + substr(s, 12, 2) * 3600 + substr(s, 15, 2) * 60 + substr(s, 18, 6))   # as text: awk would shorten a number this long
    }
    function stamp(s,   i) { i = index(s, "\"timestamp\":\"2"); return i ? epoch(substr(s, i + 13, 24)) : "" }
    # the text of a JSON string that starts at the beginning of s (after its opening quote)
    function str(s) { s = substr(s, 1, 20000); match(s, /^([^"\\]|\\.)*/); return substr(s, 1, RLENGTH) }
    function plain(s) { gsub(/\\\\/, "\001", s); gsub(/\\n/, "\n", s); gsub(/\\t/, " ", s); gsub(/\\"/, "\"", s); gsub(/\001/, "\\\\", s); return s }
    function value(s, key,   i, r, o) { # a string, or a list of strings joined by spaces
      i = index(s, "\"" key "\":"); if (!i) return ""
      r = substr(s, i + length(key) + 3); sub(/^ +/, "", r)
      if (substr(r, 1, 1) == "\"") return plain(str(substr(r, 2)))
      if (substr(r, 1, 1) != "[") return ""
      r = substr(r, 2); o = ""
      while (r ~ /^[ ,]*"/) { sub(/^[ ,]*"/, "", r); i = str(r); r = substr(r, length(i) + 2); o = o (o == "" ? "" : " ") plain(i) }
      return o
    }
    # the first build or test in a command line, as a short name: "cd app && CI=1 npm test | tail" is "npm test"
    function build(c,   n, L, i, out, stop, seg, k, w, t, m) {
      n = split(c, L, "\n"); out = ""; stop = ""
      for (i = 1; i <= n; i++) { # what a here-document contains is text, not commands
        if (stop != "") { t = L[i]; gsub(/^[ \t]+/, "", t); if (t == stop) stop = ""; continue }
        if (L[i] ~ /^[ \t]*#/) continue
        out = out ";" L[i]
        if (match(L[i], /<<-?[ ]*["\047\\]?[A-Za-z_][A-Za-z0-9_]*/)) { stop = substr(L[i], RSTART, RLENGTH); gsub(/[^A-Za-z0-9_]/, "", stop) }
      }
      sub(/^;(\/[a-z\/]*)?(ba|z)?sh -l?c +/, ";", out)
      gsub(/\\\\?;/, " ", out); gsub(/\047[^\047]*\047/, "Q", out); gsub(/"[^"]*"/, "Q", out); gsub(/[0-9]*>+&?[0-9]*/, " ", out)
      gsub(/&&|\|\||[|&()`{}]|\$\(/, ";", out); m = split(out, seg, ";")
      for (i = 1; i <= m; i++) {
        t = seg[i]; gsub(/^[ \t]+|[ \t]+$/, "", t)
        for (k = 0; k < 8; k++) if (!sub(/^([A-Za-z_][A-Za-z0-9_]*=[^ ]*|time|sudo|nice|nohup|command|exec|env|then|do|else|if|!|timeout( -[^ ]+)* [0-9.]+[smh]?|stdbuf( -[^ ]+)*|caffeinate( -[^ ]+)*|npx( -y)?|bunx|pnpx|(pnpm|yarn) (exec|dlx))[ \t]+/, "", t)) break
        if (t == "" || t ~ / (--version|-v|--help|-h|help)$/) continue
        if (isbuild(tolower(t))) { split(t, w, /[ \t]+/); return name(w, t) }
      }
      return ""
    }
    function name(w, t,   r, i) {
      r = stripext(base(w[1]))
      if (r ~ /^(python|python3|node|ruby|uv|poetry|pipenv|xcrun)$/ || r ~ /^python3\.[0-9]+$/) return progname(tolower(t)) == r ? stripext(base(w[3])) : progname(tolower(t))
      for (i = 2; i in w; i++) if (w[i] ~ /^[a-z][a-z0-9:_-]*$/) { r = r " " w[i]; if (w[i] !~ /^(run|run-script|task|compose|buildx)$/) break } else if (w[i] !~ /^-/) break
      return substr(r, 1, 30)
    }
    function agent(f) { return (f ~ /\/(archived_)?sessions\//) ? "codex" : "claude" }
    {
      i = index($0, ":{"); if (!i) next
      f = substr($0, 1, i - 1); s = substr($0, i + 1)
      # a subagent belongs to the session that started it, unlike a second session
      g = f; if (match(g, /\/subagents\/[^\/]*$/)) g = substr(g, 1, RSTART - 1); sub(/\.jsonl$/, "", g)
      t = stamp(s); if (t == "" || t + 0 < since + 0) next
      if (index(s, "\"name\":\"Bash\"")) {
        dir = value(s, "cwd"); r = s
        while ((i = index(r, "\"type\":\"tool_use\",\"id\":\"")) > 0) {
          r = substr(r, i + 24); id = str(r); if (r !~ /^[^"]*","name":"Bash"/) continue
          e = index(r, "\"type\":\"tool_use\""); one = e ? substr(r, 1, e - 1) : r
          b = build(value(one, "command")); if (b == "") continue
          if (one ~ /"run_in_background":true/) { print t "\tbg\tclaude\t" g "\t" b "\t" dir; continue }
          st[id] = t; nm[id] = b; dr[id] = dir
        }
      }
      r = s
      while ((i = index(r, "\"tool_use_id\":\"")) > 0) { r = substr(r, i + 15); id = str(r); if (id in st) { print st[id] "\t" t "\tclaude\t" g "\t" nm[id] "\t" dr[id]; delete st[id] } }
      if (index(s, "\"type\":\"function_call\"")) {
        id = value(s, "call_id"); a = value(s, "arguments"); c = value(a, "cmd"); if (c == "") c = value(a, "command")
        b = build(c); if (b != "") { st[id] = t; nm[id] = b; dr[id] = value(a, "workdir"); if (dr[id] == "") dr[id] = g }
      } else if (index(s, "\"type\":\"function_call_output\"")) {
        id = value(s, "call_id"); if (id in st) { print st[id] "\t" t "\t" agent(f) "\t" g "\t" nm[id] "\t" dr[id]; delete st[id] }
      }
    }' | sort -u | sort -n
}
# The rows above, added up:  SUM builds collided sessions secondsTogether mostAtOnce when what background | CELL day hour builds collided
#   | TOP name count seconds typical collided | CMP name folder typicalAlone countAlone typicalTogether countTogether
history_sum() { # $1 = days
  awk -F'\t' -v now="$(date +%s)" -v tz="$(date +%z)" -v days="$1" '
    function sortn(a, n,   g, i, j, t) { for (g = int(n / 2); g > 0; g = int(g / 2)) for (i = g + 1; i <= n; i++) { t = a[i]; for (j = i; j > g && a[j - g] > t; j -= g) a[j] = a[j - g]; a[j] = t } }
    function median(list,   a, n) { n = split(list, a, " "); if (!n) return 0; for (i0 = 1; i0 <= n; i0++) a[i0] += 0; sortn(a, n); return (n % 2) ? a[(n + 1) / 2] : (a[n / 2] + a[n / 2 + 1]) / 2 }
    BEGIN { off = (substr(tz, 2, 2) * 3600 + substr(tz, 4, 2) * 60) * (substr(tz, 1, 1) == "-" ? -1 : 1); today = int((now + off) / 86400) }
    $2 == "bg" { bg++; next }
    # over half an hour is nearly always a command that sat waiting for your OK
    $2 - $1 > 1800 || $2 < $1 { next }
    { n++; s[n] = $1 + 0; e[n] = $2 + 0; se[n] = $4; nm[n] = $5; dir[n] = $6; if (!($4 in seen)) { seen[$4] = 1; ns++ } }
    END {
      for (i = 1; i <= n; i++) {
        # what was still running when this one started (kept as a short list)
        m = 0; for (k = 1; k <= na; k++) if (e[act[k]] > s[i]) act[++m] = act[k]; na = m
        for (k in who) delete who[k]; c = 1; who[se[i]] = 1; what = nm[i]
        for (k = 1; k <= na; k++) { j = act[k]; if (se[j] == se[i]) continue
          if ((e[i] < e[j] ? e[i] : e[j]) - s[i] >= 1) { hit[i] = hit[j] = 1; if (!(se[j] in who)) { who[se[j]] = 1; c++; what = what ", " nm[j] } } }
        act[++na] = i; if (c > most) { most = c; when = s[i]; mwhat = what }
      }
      # seconds with builds of two or more sessions running: walk the starts and ends in order
      for (i = 1; i <= n; i++) { ev[2 * i - 1] = sprintf("%013.2f 1 %d", s[i], i); ev[2 * i] = sprintf("%013.2f 0 %d", e[i], i) }
      sortn(ev, 2 * n); live = 0
      for (i = 1; i <= 2 * n; i++) { split(ev[i], x, " "); if (live >= 2) tog += x[1] - last; last = x[1] + 0; j = x[3] + 0
        if (x[2] == 1) { if (!open[se[j]]++) live++ } else if (!--open[se[j]]) live-- }
      for (i = 1; i <= n; i++) {
        coll += hit[i]; h = int((s[i] + off) / 3600); d = today - int(h / 24); if (d < days) { cn[d, h % 24]++; cc[d, h % 24] += hit[i]; cell[d, h % 24] = d "\t" h % 24 }
        l = nm[i]; tn[l]++; ts[l] += e[i] - s[i]; tc[l] += hit[i]; td[l] = td[l] " " sprintf("%.2f", e[i] - s[i])
        if (e[i] - s[i] >= 2) { k = l "\t" dir[i]; ks[k] = 1; if (hit[i]) { dt[k] = dt[k] " " sprintf("%.2f", e[i] - s[i]); nt[k]++ } else { da[k] = da[k] " " sprintf("%.2f", e[i] - s[i]); nl[k]++ } }
      }
      printf "SUM\t%d\t%d\t%d\t%d\t%d\t%s\t%s\t%d\n", n, coll, ns, tog, most, (when ? when + off : 0), mwhat, bg
      for (k in cell) printf "CELL\t%s\t%d\t%d\n", cell[k], cn[k], cc[k]
      for (l in tn) printf "TOP\t%s\t%d\t%d\t%.1f\t%d\n", l, tn[l], ts[l], median(td[l]), tc[l]
      for (k in ks) if (nt[k] >= 5 && nl[k] >= 5) printf "CMP\t%s\t%.1f\t%d\t%.1f\t%d\n", k, median(da[k]), nl[k], median(dt[k]), nt[k]
    }' | sort -t"$TAB" -k1,1 -k3,3nr
}
history_mode() {
  if (( ! JSON )); then banner "$(pl "$HIST_DAYS" "last day" "last $HIST_DAYS days" | sed 's/^[0-9]* //')"; history_body "$HIST_DAYS"; return 0; fi
  local h; h=$(history_runs "$HIST_DAYS" | history_sum "$HIST_DAYS")
  echo "$h" | awk -F'\t' -v d="$HIST_DAYS" -v v="$VERSION" '
    function q(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return "\"" s "\"" }
    $1 == "SUM" { printf "{\"version\":%s,\"days\":%d,\"builds\":%d,\"collided\":%d,\"sessions\":%d,\"seconds_together\":%d,\"most_at_once\":%d,\"started_in_background\":%d", q(v), d, $2, $3, $4, $5, $6, $9 }
    $1 == "TOP" { t = t (t == "" ? "" : ",") sprintf("{\"command\":%s,\"count\":%d,\"seconds\":%d,\"typical_seconds\":%s,\"collided\":%d}", q($2), $3, $4, $5, $6) }
    END { printf ",\"commands\":[%s]}\n", t }'
}
# the look back at $1 days, without the title: used by `week` and by the Week tab
history_body() {
  local h; h=$(history_runs "$1" | history_sum "$1")
  echo "$h" | uawk -F'\t' -v days="$1" -v now="$(date +%s)" -v tz="$(date +%z)" -v share="$SHARE" -v link="$LINK" -v site="${YARE_DOCTOR_SITE:-https://meetyare.dev}" -v redact="$REDACT" "$AWKLIB"'
    function dur(v) { if (v < 59.5) return (v < 9.95 ? sprintf("%.1f", v) : sprintf("%d", v + 0.5)) "s"; if (v < 599.5) { v = int(v + 0.5); return int(v / 60) "m " sprintf("%02d", v % 60) "s" } if (v < 3570) return int(v / 60 + 0.5) " min"; return sprintf("%.1f h", v / 3600) }
    function dayname(z,   e, doe, yoe, doy, mp, d, m) { # days since 1970 as "Tue 22 Dec"
      split("Thu Fri Sat Sun Mon Tue Wed", DN, " "); split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", MN, " ")
      e = z % 7; z += 719468; doe = z - int(z / 146097) * 146097; yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
      doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100)); mp = int((5 * doy + 2) / 153); d = doy - int((153 * mp + 2) / 5) + 1; m = mp + (mp < 10 ? 3 : -9)
      return DN[e + 1] " " d " " MN[m]
    }
    function head(t, sub_) { printf "\n  %s%s%s  %s%s%s\n", BLD, t, RST, DIM, sub_, RST }
    $1 == "SUM" { n = $2; coll = $3; ns = $4; tog = $5; most = $6; when = $7; what = $8; bg = $9 }
    $1 == "CELL" { cn[$2, $3] = $4; cc[$2, $3] = $5 }
    $1 == "TOP" { if (++nt <= 6) top[nt] = $0 }
    $1 == "CMP" { d = $6 / ($4 > 0 ? $4 : 1); if (d > best) { best = d; cmp = $0 } }
    END {
      off = (substr(tz, 2, 2) * 3600 + substr(tz, 4, 2) * 60) * (substr(tz, 1, 1) == "-" ? -1 : 1); today = int((now + off) / 86400)
      span = (days == 1) ? "day" : days " days"
      if (!n) {
        printf "\n  No builds or tests by Claude Code or Codex in the last %s.\n  %sIt looks in the logs those two keep in your home folder.\n  For any other agent, use: yare-doctor watch%s\n", span, DIM, RST; exit
      }
      if (coll) {
        printf "\n  %sYes, they got in each other%ss way.%s %d of %d builds and tests overlapped.\n", YEL BLD, sprintf("%c", 39), RST, coll, n
        d = int(when / 86400); m = int((when % 86400) / 60)
        printf "  %s%s with two or more at once. The worst: %d at once, %s at %02d:%02d.%s\n", DIM, dur(tog), most, dayname(d), int(m / 60), m % 60, RST
      } else printf "\n  %sNo, they kept out of each other%ss way.%s None of the %d builds and tests overlapped.\n", BLD, sprintf("%c", 39), RST, n
      k = (W >= 13 + 48) ? 2 : 1; rows = (days < 14) ? days : 14
      printf "\n  %s%-11s", DIM, ""; for (i = 0; i < 24; i += 6) printf "%-*s", 6 * k, sprintf("%02d:00", i); printf "%s\n", RST
      for (d = rows - 1; d >= 0; d--) {
        printf "  %s%-10s%s ", DIM, dayname(today - d), RST
        for (i = 0; i < 24; i++) { c = cc[d, i] ? YEL (ON ? FULL : "X") : cn[d, i] ? MAG (ON ? FULL : "o") : emp() EMPTY; printf "%s%s%s", c, (k == 2 ? " " : ""), RST }
        printf "\n"
      }
      printf "  %-10s %s%s%s %sone agent building%s   %s%s%s %stwo or more at once%s\n", "", MAG, (ON ? FULL : "o"), RST, DIM, RST, YEL, (ON ? FULL : "X"), RST, DIM, RST
      head("What they ran most", ns (ns == 1 ? " session" : " sessions") (bg ? "; " bg " more ran in the background, not counted" : ""))
      printf "  %s%-26s %6s %9s %9s  %s%s\n", DIM, "Command", "Runs", "Typical", "Total", "Overlapped", RST
      for (i = 1; i <= (nt < 6 ? nt : 6); i++) { split(top[i], a, "\t"); printf "  %s%s%s %6d %9s %9s  %s%s%s\n", "", pad(a[2], 26), "", a[3], dur(a[5]), dur(a[4]), (a[6] ? YEL : DIM), (a[6] ? a[6] : "-"), RST }
      if (best >= 1.1) {
        split(cmp, a, "\t"); f = a[3]; sub(/.*\//, "", f)
        head("Did it cost time?", "the same command in the same folder")
        printf "  %s%s%s%s took about %s%s%s on its own (%d runs),\n  and %s%s%s next to another build (%d runs).\n", BLD, fit(a[2], 26), RST, (redact + 0 || a[3] ~ /\.codex\// ? "" : " in " fit(f, 16)), BLD, dur(a[4]), RST, a[5], YEL BLD, dur(a[6]), RST, a[7]
        printf "  %sA hint, not proof: the code changed between runs too.%s\n", DIM, RST
      }
      printf "\n  %sFrom the logs of Claude Code and Codex. For your builds: yare-doctor watch%s\n", DIM, RST
      if (share + 0) { head("Paste-able summary", "counts only"); printf "%s\n%s\n", wrap("In the last " span " my coding agents ran " n " builds and tests. " coll " of them ran at the same time as another agent" sprintf("%c", 39) "s build, up to " most " at once. Checked with yare-doctor week:", W - 4, ""), sprintf("%s/w/%d-%d-%d-%d-%d-%d", site, days, n, coll, ns, coll ? tog / 60 + 0.5 : 0, most); printf "\n  %sPosted, the link shows as a picture. It holds these counts and nothing else;\n  nothing was uploaded.%s\n", DIM, RST }
      else printf "  %sTo post it: yare-doctor week share%s\n", DIM, RST
      printf "\n  %sYare, an early prototype Mac app so agents take turns:\n  %s%s\n", DIM, link, RST
    }'
}

# ---- today: one lane per agent session, from the first build of the last DAYS days (default: since midnight) until now ----
clock_lib='function hm(v) { v = int((v % 86400) / 60); return sprintf("%02d:%02d", int(v / 60), v % 60) }
  function tzoff(tz) { return (substr(tz, 2, 2) * 3600 + substr(tz, 4, 2) * 60) * (substr(tz, 1, 1) == "-" ? -1 : 1) }
  function dur(v) { return v < 59.5 ? int(v + 0.5) "s" : v < 3570 ? int(v / 60 + 0.5) "m" : sprintf("%.1fh", v / 3600) }'
today_mode() {
  banner "today"
  history_runs 1 | uawk -F'\t' -v now="$(date +%s)" -v tz="$(date +%z)" -v redact="$REDACT" "$AWKLIB$clock_lib"'
    BEGIN { one = ON ? FULL : "o"; two = ON ? FULL : "X"; off = tzoff(tz); mid = int((now + off) / 86400) * 86400 - off }
    $2 == "bg" || $2 - $1 > 1800 || $2 < $1 || $2 < mid { next }
    { n++; s[n] = ($1 < mid ? mid : $1 + 0); e[n] = $2 + 0; g = $4
      if (!(g in id)) { id[g] = ++m; f = $6; if (f ~ /\.codex\//) f = ""; if (sub(/\/\.claude\/worktrees\//, "@", f)) {}; sub(/.*\//, "", f); sub(/@.*/, "", f); c[$3]++; nm[m] = $3 " " c[$3]; dirn[m] = (redact + 0 ? "" : f) }
      l[n] = id[g]; tot[l[n]] += e[n] - s[n]; runs[l[n]]++ }
    END {
      if (!n) { printf "\n  No builds or tests by Claude Code or Codex since midnight.\n  %sFor the last 7 days: yare-doctor week%s\n", DIM, RST; exit }
      a = s[1]; for (i = 2; i <= n; i++) if (s[i] < a) a = s[i]
      a = int(a / 900) * 900; w = W - 46; step = (now - a) / w; if (step < 60) { step = 60; w = int((now - a) / step) + 1 }
      for (i = 1; i <= n; i++) for (k = int((s[i] - a) / step); k <= int((e[i] - a) / step) && k < w; k++) if (!((l[i], k) in on)) { on[l[i], k] = 1; cnt[k]++ }
      for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (l[i] != l[j]) { x = (e[i] < e[j] ? e[i] : e[j]) - (s[i] > s[j] ? s[i] : s[j]); if (x >= 1) { hit[i] = hit[j] = 1 } }
      for (i = 1; i <= n; i++) if (hit[i]) { h++; for (k = int((s[i] - a) / step); k <= int((e[i] - a) / step) && k < w; k++) if (cnt[k] > 1) both[l[i], k] = 1 }
      if (h) printf "\n  %s%d of %d builds and tests ran next to another agent%ss.%s\n", YEL BLD, h, n, sprintf("%c", 39), RST
      else printf "\n  %sNo two agents built at the same time.%s %s so far.\n", BLD, RST, pl(n, "build or test", "builds and tests")
      left_ = hm(a + off); right_ = "now"; printf "\n  %s%s  %s%*s%s\n", DIM, pad("", 28), left_, w - length(left_), (w > 12 ? right_ : ""), RST
      for (i = 1; i <= m && i <= 16; i++) {
        o = ""; for (k = 0; k < w; k++) o = o (((i, k) in both) ? YEL two RST : ((i, k) in on) ? MAG one RST : emp() EMPTY RST)
        printf "  %s%s%s %s  %s  %s\n", MAG, pad(nm[i], 10), RST, pad(dirn[i], 17), o, DIM dur(tot[i]) RST
      }
      if (m > 16) printf "  %sand %d more%s\n", DIM, m - 16, RST
      printf "  %s  %s%s%s %sbuilding or testing%s   %s%s%s %snext to another agent%s\n", pad("", 28), MAG, one, RST, DIM, RST, YEL, two, RST, DIM, RST
    }'
}

# ---- edits: did two agents change the same file? Read from the same logs, from what they edited (not from the files) ----
edit_runs() { # time<TAB>agent<TAB>session<TAB>file, for the last $1 days
  local dirs=() d since; since=$(( $(date +%s) - $1 * 86400 ))
  if [ "$OS" = mac ]; then since=$(date -u -r "$since" +%Y-%m-%dT%H:%M:%S); else since=$(date -u -d "@$since" +%Y-%m-%dT%H:%M:%S); fi
  for d in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" "${CODEX_HOME:-$HOME/.codex}/sessions" "${CODEX_HOME:-$HOME/.codex}/archived_sessions"; do [ -d "$d" ] && dirs+=("$d"); done
  (( ${#dirs[@]} )) || return 0
  find "${dirs[@]}" -name '*.jsonl' -type f -mtime "-$1" -print0 2>/dev/null \
    | LC_ALL=C xargs -0 grep -HE -e '"name":"(Edit|Write|MultiEdit|NotebookEdit)"' -e '[*]{3} (Update|Add) File: ' -e '"type":"turn_context"' /dev/null 2>/dev/null \
    | LC_ALL=C awk -v since="$since" '
      function str(s) { s = substr(s, 1, 4000); match(s, /^([^"\\]|\\.)*/); return substr(s, 1, RLENGTH) }
      { i = index($0, ":{"); if (!i) next; f = substr($0, 1, i - 1); s = substr($0, i + 1); g = f; sub(/\/subagents\/[^\/]*$/, "", g); sub(/\.jsonl$/, "", g)
        if (index(s, "\"type\":\"turn_context\"")) { if ((i = index(s, "\"cwd\":\"")) > 0) cwd[f] = str(substr(s, i + 7)); next }
        i = index(s, "\"timestamp\":\"2"); if (!i) next; t = substr(s, i + 13, 19); if (t < since) next
        if (f !~ /\/(archived_)?sessions\//) { r = s
          while (match(r, /"type":"tool_use","id":"[^"]*","name":"(Edit|Write|MultiEdit|NotebookEdit)"/)) { r = substr(r, RSTART + RLENGTH); i = index(r, "_path\":\""); if (i && i < 200000) { p = str(substr(r, i + 8)); if (p != "") print t "\tclaude\t" g "\t" p } }
        } else if (s ~ /"type":"(custom_tool_call|function_call)"/) { r = s
          while (match(r, /[*][*][*] (Update|Add) File: /)) { r = substr(r, RSTART + RLENGTH); match(r, /^([^"\\]|\\[^n])*/); p = substr(r, 1, RLENGTH); if (p == "") continue; if (p !~ /^(\/|[A-Za-z]:)/ && (f in cwd)) p = cwd[f] "/" p; print t "\tcodex\t" g "\t" p } } }' | LC_ALL=C sort
}
edits_mode() {
  banner "$( (( HIST_DAYS == 1 )) && echo "last 24 hours" || echo "last $HIST_DAYS days")"
  edit_runs "$HIST_DAYS" | uawk -F'\t' -v days="$HIST_DAYS" -v home="$HOME" -v tz="$(date +%z)" -v redact="$REDACT" "$AWKLIB$clock_lib"'
    { n++; p = $4; t = substr($1, 9, 2) * 86400 + substr($1, 12, 2) * 3600 + substr($1, 15, 2) * 60 + substr($1, 18, 2)
      if (!(p in c)) { ord[++m] = p }; if (!($3 in id)) id[$3] = $2 " " (++na[$2])
      # it only counts when another session changed the same file less than an hour earlier
      if ((p in who) && who[p] != $3 && (d = t - lt[p]) >= 0 && d < 3600) { sw[p]++; if (!(p in mn) || d < mn[p]) mn[p] = d; at[p] = t }
      if (!((p, $3) in s)) { s[p, $3] = 1; c[p]++; ag[p] = ag[p] ", " id[$3] }
      who[p] = $3; lt[p] = t; ed[p]++ }
    END {
      if (!n) { printf "\n  No edits by Claude Code or Codex in the last %s.\n", (days == 1 ? "24 hours" : days " days"); exit }
      for (i = 1; i <= m; i++) if (sw[ord[i]]) hot[++h] = ord[i]
      if (!h) { printf "\n  %sNo two agents changed the same file within an hour.%s %s, %s.\n", BLD, RST, pl(n, "edit", "edits"), pl(m, "file", "files"); exit }
      for (i = 2; i <= h; i++) { x = hot[i]; for (j = i - 1; j > 0 && sw[hot[j]] < sw[x]; j--) hot[j + 1] = hot[j]; hot[j + 1] = x }
      printf "\n  %s%s changed by more than one agent within an hour.%s\n  One may have undone the other: check git diff, or use a worktree each.\n\n", YEL BLD, pl(h, "file was", "files were"), RST
      FW = W - 56; printf "  %s%s  %6s  %9s  %7s  %s%s\n", DIM, pad("File", FW), "Edits", "Handovers", "Closest", "Agents", RST
      for (i = 1; i <= h && i <= 15; i++) { p = hot[i]; q = p; if (index(q, home) == 1) q = "~" substr(q, length(home) + 1); if (ulen(q) > FW) q = ELL substr(q, length(q) - FW + 2); if (redact + 0) q = "file " i
        printf "  %s  %6d  %9d  %7s  %s%s%s\n", pad(q, FW), ed[p], sw[p], dur(mn[p]), MAG, fit(substr(ag[p], 3), W - FW - 32), RST }
      if (h > 15) printf "  %sand %d more%s\n", DIM, h - 15, RST
    }'
}

# ---- worktrees: which agent worktrees can go? Asks git, changes nothing (no optional locks, no hooks) ----
gitq() { GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor=false -C "$@" 2>/dev/null; }
worktree_rows() { # state<TAB>MB<TAB>days since it was made<TAB>detail<TAB>path<TAB>repo; state: go, look, busy, gone
  local repo main base seen="|" p used
  used=$(printf '%s\n' "$FOLDERS" | cut -f2)
  { history_dirs; printf '%s\n' "$used"; } | awk 'NF && !s[$0]++' | while IFS= read -r repo; do
    main=$(gitq "$repo" worktree list --porcelain | sed -n '1s/^worktree //p'); [ -n "$main" ] || continue
    case $seen in *"|$main|"*) continue ;; esac; seen="$seen$main|"
    base=$(gitq "$main" symbolic-ref -q --short refs/remotes/origin/HEAD); [ -n "$base" ] || for p in main master; do gitq "$main" rev-parse -q --verify "refs/heads/$p" >/dev/null && { base=$p; break; }; done
    gitq "$main" worktree list --porcelain | sed -n 's/^worktree //p' | sed 1d | while IFS= read -r p; do
      if [ ! -d "$p" ]; then printf 'gone\t0\t0\tthe folder is gone, git still lists it\t%s\t%s\n' "$p" "$main"; continue; fi
      local dirty ahead when mb_ state=go why_="merged, nothing unsaved"
      dirty=$(gitq "$p" status --porcelain | awk 'END { print NR }'); when=$(mtime "$p/.git" 2>/dev/null); mb_=$(du -sk "$p" 2>/dev/null | awk '{ printf "%d", $1 / 1024 }')
      ahead=$( [ -n "$base" ] && gitq "$p" rev-list --count "$base..HEAD")
      if [ -z "$ahead" ]; then state=look; why_="could not compare it with the main branch"; elif (( ahead > 0 )); then state=look; why_="$(pl "$ahead" commit) not in $base"; fi
      if (( dirty > 0 )); then state=look; why_="$(pl "$dirty" "unsaved change")$( [ "${ahead:-0}" != 0 ] && [ -n "$ahead" ] && echo ", $why_")"; fi
      if [ $state = go ] && (( $(date +%s) - ${when:-0} < 86400 )); then state=look; why_="made in the last day"; fi
      if printf '%s\n' "$used" | awk -v p="$p" '$0 == p || index($0, p "/") == 1 { f = 1 } END { exit !f }'; then state=busy; why_="an agent is working in it"; fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$state" "${mb_:-0}" "$(( ( $(date +%s) - ${when:-$(date +%s)} ) / 86400 ))" "$why_" "$p" "$main"
    done
  done
}
worktrees_mode() {
  command -v git >/dev/null 2>&1 || { echo "yare-doctor worktrees needs git." >&2; return 2; }
  banner "worktrees"; SCAN=$(scan); gather
  [ -t 2 ] && printf '  %sLooking...%s\r' "$D" "$X" >&2
  local rows; rows=$(worktree_rows | awk '!s[$0]++' | sort -t"$TAB" -k2,2nr)
  [ -t 2 ] && printf '\r\033[K' >&2
  if [ -z "$rows" ]; then printf '\n  No extra worktrees in the folders your agents worked in over the last 30 days.\n'; return 0; fi
  # Windows does not say which folder a program works in, so there the person has to look
  local inside="no agent inside"; if (( SESS_N > 0 )) && [ -z "$FOLDERS" ]; then inside="but check that no agent is inside"; fi
  echo "$rows" | uawk -F'\t' -v home="$HOME" -v redact="$REDACT" -v inside="$inside" "$AWKLIB"'
    function show(k, title, sub_, col,   i, q) { if (!cn[k]) return; printf "\n  %s%s%s  %s%s%s\n", BLD, title, RST, DIM, sub_, RST
      for (i = 1; i <= NR; i++) if (st[i] == k) { q = pa[i]; if (index(q, home) == 1) q = "~" substr(q, length(home) + 1); if (ulen(q) > W - 62) q = ELL substr(q, length(q) - (W - 62) + 2); if (redact + 0) q = "worktree " i
        printf "  %s %8s  %s%5s  %s%s\n", pad(q, W - 62), (sz[i] ? mb(sz[i]) : "-"), DIM, (k == "gone" ? "" : da[i] "d"), (k == "go" ? "" : fit(wh[i], 40)), RST } }
    { st[NR] = $1; sz[NR] = $2; da[NR] = $3; wh[NR] = $4; pa[NR] = $5; re[NR] = $6; cn[$1]++; if ($1 == "go") free += $2; tot += $2 }
    END {
      if (cn["go"]) printf "\n  %s%s can go, which frees %s.%s\n", BLD, pl(cn["go"], "worktree", "worktrees"), mb(free), RST
      else printf "\n  %sNone of the %s can go yet.%s They take %s.\n", BLD, pl(NR, "worktree", "worktrees"), RST, mb(tot)
      show("go", "Can go", "merged, nothing unsaved, " inside); show("look", "Look first", "holds work that exists nowhere else, or was squash-merged"); show("busy", "In use"); show("gone", "Already deleted", "git still lists them")
      if (!(redact + 0) && (cn["go"] || cn["gone"])) { printf "\n  %sTo remove them yourself (ignored files, such as .env, go with them):%s\n", DIM, RST
        for (i = 1; i <= NR; i++) if (st[i] == "go") printf "  git -C %s worktree remove %s\n", quote(re[i]), quote(pa[i]); else if (st[i] == "gone" && !pr[re[i]]++) printf "  git -C %s worktree prune\n", quote(re[i]) }
    }
    function quote(s,   q) { q = sprintf("%c", 39); if (s ~ /^[A-Za-z0-9_.\/:@+-]+$/) return s; gsub(q, q "\\" q q, s); return q s q }'
}

# ---- ping: tell me when an agent finishes its turn. Reads the end of the logs that changed; rings the bell and shows a notification ----
turn_states() { # state<TAB>stamp<TAB>agent<TAB>folder<TAB>log, for the logs written to in the last $1 minutes
  local dirs=() d f
  for d in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" "${CODEX_HOME:-$HOME/.codex}/sessions"; do [ -d "$d" ] && dirs+=("$d"); done
  (( ${#dirs[@]} )) || return 0
  find "${dirs[@]}" -name '*.jsonl' -type f ! -path '*/subagents/*' -mmin "-$1" 2>/dev/null | while IFS= read -r f; do
    tail -c 400000 "$f" | LC_ALL=C grep -E -e '"type":"(assistant|user|task_started|task_complete|turn_aborted)"' | tail -n 1 | LC_ALL=C awk -v f="$f" '
      { i = index($0, "\"timestamp\":\"2"); t = i ? substr($0, i + 13, 23) : ""; c = ""; if ((i = index($0, "\"cwd\":\"")) > 0) { c = substr($0, i + 7); sub(/".*/, "", c); sub(/\/\.claude\/worktrees\/.*/, "", c); n = split(c, a, /[\/\\]+/); c = a[n] }
        a_ = (f ~ /\/sessions\//) ? "codex" : "claude"; done = (index($0, "\"stop_reason\":\"end_turn\"") || index($0, "\"type\":\"task_complete\"") || index($0, "\"type\":\"turn_aborted\"") || index($0, "[Request interrupted by user"))
        print (done ? "done" : "working") "\t" t "\t" a_ "\t" c "\t" f }'
  done
}
# compares two rounds of turn_states and prints the turns that ended in between
turns_ended() { awk -F'\t' 'NR == FNR { s[$5] = $1; t[$5] = $2; next } $1 == "done" && ($5 in s) && (s[$5] == "working" || t[$5] != $2) { print $3 "\t" $4 }' <(printf '%s\n' "$1") <(printf '%s\n' "$2"); }
ping_mode() {
  NOTIFY=1; banner "ping"
  local old new a f n
  old=$(turn_states 600); n=$(printf '%s\n' "$old" | awk -F'\t' '$1 == "working" { n++ } END { print n + 0 }')
  printf '\n  You will hear a bell when Claude Code or Codex finishes. %s%s working now. Ctrl-C stops.%s\n\n' "$D" "$(pl "$n" agent "agents")" "$X"
  trap 'printf "\n"; exit 0' INT TERM
  while true; do
    sleep 2; new=$(turn_states 600)
    while IFS=$'\t' read -r a f; do
      [ -n "$a" ] || continue; if (( REDACT )) || [ -z "$f" ]; then f=""; else f=" in $f"; fi
      printf '  %s%s%s  %s%s%s%s finished\n' "$D" "$(date +%H:%M:%S)" "$X" "$CM" "$a" "$X" "$f"; [ -t 1 ] && printf '\a'
      notify_mac "$a is done" "$a$f finished its turn"
    done <<< "$(turns_ended "$old" "$new")"
    old=$new
  done
}

# ---- disk: how much space the agents' own files take (chats, logs, worktrees, caches). It only measures ----
disk_mode() {
  banner "disk space"
  [ -t 2 ] && printf '  %sMeasuring... (big folders can take a minute)%s\r' "$D" "$X" >&2
  local c="${CLAUDE_CONFIG_DIR:-$HOME/.claude}" o="${CODEX_HOME:-$HOME/.codex}" as="$HOME/Library/Application Support" ca="$HOME/Library/Caches"
  if [ "$OS" = linux ]; then as="${XDG_CONFIG_HOME:-$HOME/.config}"; ca="${XDG_CACHE_HOME:-$HOME/.cache}"; fi
  if [ "$OS" = win ]; then as="${APPDATA:-}"; ca="${LOCALAPPDATA:-}"; fi
  local rows; rows=$(
    { printf '%s\t%s\t%s\n' "Claude Code" "chats and logs" "$c/projects" "Claude Code" "undo copies of files" "$c/file-history" "Claude Code" "debug logs" "$c/debug" "Claude Code" "installed versions" "$HOME/.local/share/claude" "Claude Code" "plugins" "$c/plugins" "Claude Code" "cache" "$ca/claude-cli-nodejs" \
        "Claude app" "app data" "$as/Claude" "Codex" "chats and logs" "$o/sessions" "Codex" "archived chats" "$o/archived_sessions" "Codex" "worktrees" "$o/worktrees" "Codex" "logs" "$o/log" "Codex" "packages and caches" "$o/packages" \
        "Cursor" "chats and extensions" "$HOME/.cursor" "Cursor" "app data" "$as/Cursor" "Gemini" "chats and logs" "$HOME/.gemini" "OpenCode" "chats and logs" "$HOME/.local/share/opencode" "Goose" "chats and logs" "$HOME/.local/share/goose" "Copilot" "chats and logs" "$HOME/.copilot" "Windsurf" "chats and logs" "$HOME/.codeium" "Playwright" "test browsers" "$ca/ms-playwright" "Playwright" "test browsers" "$HOME/.cache/ms-playwright"
      history_dirs | while IFS= read -r p; do [ -d "$p/.claude/worktrees" ] && printf 'Claude Code\tworktrees in %s\t%s\n' "${p##*/}" "$p/.claude/worktrees"; done
    } | awk -F'\t' '!seen[$3]++' | while IFS=$'\t' read -r who what p; do
      [ -d "$p" ] && [ ! -L "$p" ] && { du -sk "$p" 2>/dev/null | awk -v w="$who" -v t="$what" -v p="$p" '{ printf "%d\t%s\t%s\t%s\n", $1 / 1024, w, t, p }' & }
      if (( $(jobs -rp | wc -l) >= 4 )); then wait; fi
    done; wait)
  [ -t 2 ] && printf '\r\033[K' >&2
  section "WHAT YOUR AGENTS KEEP ON DISK" "$(disk_free_gb) GB is free"
  if [ -z "$rows" ]; then printf '  No agent folders found in your home folder.\n'; return 0; fi
  echo "$rows" | sort -nr | uawk -F'\t' -v home="$HOME" -v redact="$REDACT" "$AWKLIB"'
    { tot += $1; if (NR == 1) mx = ($1 > 0 ? $1 : 1); if (redact + 0) { sub(/ in .*/, "", $3) }; p = $4; if (index(p, home) == 1) p = "~" substr(p, length(home) + 1)
      if ($3 ~ /^worktrees/) wt += $1
      if ($1 >= 1 && NR <= 14) printf "  %s%s%s %s %s%9s%s  %s%s%s\n", BLD, pad($2 " " $3, 40), RST, gbar($1 / mx * 0.7, 10), "", mb($1), RST, DIM, (redact + 0 ? "" : fit(p, W - 68)), RST }
    END { printf "  %s%s %9s%s\n", BLD, pad("In total", 51), mb(tot), RST
      printf "\n  %sYours to keep or remove: chats are what lets you resume an old session. For worktrees: yare-doctor worktrees%s\n", DIM, RST }'
}
# folders Claude Code worked in during the last 30 days, from its logs
history_dirs() {
  [ -d "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" ] || return 0
  find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" -maxdepth 2 -name '*.jsonl' -type f -mtime -30 2>/dev/null | head -400 | while IFS= read -r f; do
    LC_ALL=C grep -m1 -o '"cwd":"[^"]*"' "$f" 2>/dev/null; done | sed 's/^"cwd":"//; s/"$//; s#\\\\#/#g; s#/\.claude/worktrees/.*##' | sort -u
}

# ---- port N: what is holding this port, and which agent started it. ports: every port agents hold ----
port_pids() {
  case $OS in
    mac) lsof -nP -iTCP:"$1" -sTCP:LISTEN -Fp 2>/dev/null | sed -n 's/^p//p' ;;
    linux) listening | awk -v p="$1" '$2 == p { print $1 }' ;;
    win) echo "$WINB" | awk -v p="$1" '$1 == "@port" && $3 == p { print $2 }' ;;
  esac | sort -un
}
port_mode() {
  if [ "$OS" = win ]; then WINB=$(win_bundle); fi
  local pids p; pids=$(port_pids "$PORT_NO")
  if [ -z "$pids" ]; then
    banner "port $PORT_NO"
    printf '\n  Nothing you can see is listening on port %s.%s\n' "$PORT_NO" "$([ "$OS" = linux ] && [ "$(id -u)" != 0 ] && echo " (Another user's program would need sudo to show.)")"; return 1
  fi
  for p in $pids; do WHY_PID=$p; why; printf '\n  %sTo free port %s: %s %s   (this script never runs it)%s\n' "$D" "$PORT_NO" "$KILL" "$p" "$X"; done
}
ports_mode() {
  prepare; banner "ports"
  if (( PORT_N == 0 )); then printf '\n  No agent session is holding a port open.\n  %sTo look up any port: yare-doctor port 3000%s\n' "$D" "$X"; return 0; fi
  sec_ports; printf '\n  %sWho started one: yare-doctor port NUMBER%s\n' "$D" "$X"
}

# ---- mcp: the MCP servers your sessions started, counted by name ----
mcp_mode() {
  WANT_TREE=1; prepare; banner "MCP servers"
  section "MCP SERVERS RUNNING NOW" "each session starts its own copies"
  echo "$SCAN" | uawk -F'\t' -v left="$(echo "$SCAN" | awk -F'\t' '$1 == "LEFT" && tolower($6) ~ /mcp|context7/ { n++; m += $4 } END { print n + 0, m + 0 }')" "$AWKLIB"'
    $1 == "MCPX" { par[$2] = $3; own[$2] = $4; mem[$2] = $5; nm[$2] = $6 }
    END {
      # "uvx some-mcp" and the python it starts are one server: count the outermost, add up the memory
      for (p in nm) { q = p; while (par[q] in nm) q = par[q]; k = nm[q]; tm[k] += mem[p]; tot += mem[p]
        if (q == p) { c[k]++; n++; if (!((k, own[p]) in s)) { s[k, own[p]] = 1; sc[k]++ } } }
      split(left, l, " ")
      if (!n) printf "  No MCP servers inside agent sessions.\n"
      for (k in c) ord[++m] = k
      for (i = 2; i <= m; i++) { t = ord[i]; for (j = i - 1; j > 0 && tm[ord[j]] < tm[t]; j--) ord[j + 1] = ord[j]; ord[j + 1] = t }
      for (i = 1; i <= m && i <= 15; i++) { k = ord[i]; printf "  %s%3d x%s  %s %s%9s%s  %sin %s%s\n", (c[k] > 2 ? YEL : "") BLD, c[k], RST, pad(k, 38), heat(tm[k], 500, 2000), mb(tm[k]), RST, DIM, pl(sc[k], "session", "sessions"), RST }
      if (n) printf "\n  %s%s%s, %s in total.%s\n", BLD, pl(n, "server", "servers"), RST, mb(tot), (n > m ? " " DIM (n - m) " of them " (n - m == 1 ? "is a copy" : "are copies") " of one already running." RST : "")
      if (l[1] > 0) printf "  %s%s left behind (%s).%s See: yare-doctor cleanup\n", YEL, pl(l[1], "more server is", "more servers are"), mb(l[2]), RST
    }'
}

# ---- --cleanup: what could be closed, with the commands. It only prints; nothing is ever run ----
cleanup_mode() { prepare; banner "clean up"; cleanup_body; }
cleanup_body() {
  local safe look both cw ww
  # rows are: command, what it is, memory, how long it has run
  safe=$(echo "$SCAN" | awk -F'\t' -v redact="$REDACT" -v k="$KILL" '
    function age(t,   d, x, p, n, i, s) { if (index(t, "-")) { split(t, x, "-"); d = x[1]; t = x[2] } n = split(t, p, ":"); for (i = 1; i <= n; i++) s = s * 60 + p[i]; s += d * 86400
      if (s >= 86400) return int(s / 86400) "d " int(s % 86400 / 3600) "h"; if (s >= 3600) return int(s / 3600) "h " int(s % 3600 / 60) "m"; return int(s / 60) "m" }
    function brief(c,   n, a, i, p, m, o) { n = split(c, a, " "); for (i = 1; i <= n; i++) { m = split(a[i], p, "/"); o = o (i > 1 ? " " : "") ((m > 1 && p[m] != "") ? p[m] : a[i]) } return o }
    $1 == "LEFT" { printf "%s %s\t%s\t%s\t%s\n", k, $2, ((redact + 0) ? "helper" : brief($6)), ($4 >= 1024 ? sprintf("%.1f GB", $4 / 1024) : $4 " MB"), age($5) }')
  look=$(echo "$SCAN" | awk -F'\t' -v k="$KILL" '
    function mb(v) { return (v >= 1024) ? sprintf("%.1f GB", v / 1024) : sprintf("%d MB", v) }
    $1 == "SESS" && $12 == 1 { printf "%s %s\t%s, better closed in %s\t%s\t%s\n", k, $3, $2, ($15 == "-" ? "its window" : $15), mb($7), $4 }
    $1 == "STUCK" { printf "kill -9 %s\t%s in %s, %s\t\t\n", $2, $5, $3, ($4 == "Z" ? "a zombie: its parent collects it" : "suspended (kill -CONT resumes it)") }
    $1 == "DETACH" { printf "%s %s\t%s at %.0f%% of a core, from %s: yours?\t\t\n", k, $2, $4, $3, $5 }')
  if [ -n "$LOCKS" ]; then
    look="${look:+$look$'\n'}$(echo "$LOCKS" | awk -F'\t' -v r="$REDACT" '{ m = int($3 / 60); printf "rm %s\tstale git lock\t\t%s\n", (r + 0 ? "<lock file>" : "\"" $1 "\""), (m >= 60 ? int(m / 60) "h " m % 60 "m" : m "m") }')"
  fi
  if [ -z "$safe$look" ]; then printf '\n  %sNothing to clean up.%s No leftovers, forgotten sessions or stuck processes.\n' "$B" "$X"
  else
    printf '\n  %sClosing these frees about %s of memory.%s\n' "$B" "$(fmt_size "${RECLAIM_MB}M")" "$X"
    both="$safe"$'\n'"$look"
    cw=$(printf '%s\n' "$both" | awk -F'\t' 'length($1) <= 32 && length($1) > w { w = length($1) } END { print (w > 9 ? w : 9) }')
    ww=$((COLS - cw - 25)); if (( ww > 48 )); then ww=48; fi
    printf '\n  %s%-*s  %-*s  %8s  %7s%s\n' "$D" "$cw" "Command" "$ww" "What it is" "Memory" "Running" "$X"
    if [ -n "$safe" ]; then printf '  %sSafe to close%s  %sleft behind by agents that ended%s\n' "$B" "$X" "$D" "$X"; cleanup_rows "$safe" "$cw" "$ww"; fi
    if [ -n "$look" ]; then if [ -n "$safe" ]; then echo; fi; printf '  %sCheck first%s  %smay still be wanted%s\n' "$B" "$X" "$D" "$X"; cleanup_rows "$look" "$cw" "$ww"; fi
    printf '\n  %sThe doctor never runs these: copy the command you want. %s%s\n' "$D" "$( [ "$OS" = win ] && echo "Save your work first." )" "$X"
  fi
  printf '\n  %sTo free disk space: yare-doctor worktrees, yare-doctor disk%s\n' "$D" "$X"
}
cleanup_rows() { # $1 = rows, $2 and $3 = widths of the command and description columns
  printf '%s\n' "$1" | uawk -F'\t' -v CW="$2" -v WW="$3" "$AWKLIB"'NF {
    c = $1; if (ulen(c) > CW) { print "  " c; c = "" }
    print "  " pad(c, CW) "  " DIM pad($2, WW) RST "  " rp($3, 8) "  " DIM rp($4, 7) RST }'
}

# ---- --prom: Prometheus text format, for node_exporter's textfile collector ----
prom_mode() {
  COLOR=0; setup_ui; prepare
  echo "# HELP yare_doctor_info yare-doctor version"; echo "# TYPE yare_doctor_info gauge"
  printf 'yare_doctor_info{version="%s"} 1\n' "$VERSION"
  echo "# TYPE yare_doctor_agent_sessions gauge"; printf 'yare_doctor_agent_sessions %s\n' "$SESS_N"
  echo "# TYPE yare_doctor_agent_memory_bytes gauge"; printf 'yare_doctor_agent_memory_bytes %s\n' "$(( AG_MB * 1048576 ))"
  echo "# TYPE yare_doctor_agent_cpu_cores gauge"; printf 'yare_doctor_agent_cpu_cores %s\n' "$(awk -v p="$UN_PTS" 'BEGIN { printf "%.3f", p / 100 }')"
  echo "# TYPE yare_doctor_health_score gauge"; printf 'yare_doctor_health_score %s\n' "$HSCORE"
  echo "# TYPE yare_doctor_reclaimable_bytes gauge"; printf 'yare_doctor_reclaimable_bytes %s\n' "$(( RECLAIM_MB * 1048576 ))"
  echo "# TYPE yare_doctor_findings gauge"
  local lv; for lv in 1 2 3; do printf 'yare_doctor_findings{level="%s"} %s\n' "$( [ $lv = 1 ] && echo act || { [ $lv = 2 ] && echo look || echo info; } )" "$(printf '%s' "$NOTES" | awk -F'\t' -v l="$lv" '$1 == l' | wc -l | tr -d ' ')"; done
  echo "# TYPE yare_doctor_leftover_processes gauge"; printf 'yare_doctor_leftover_processes %s\n' "$LEFT_N"
  echo "# TYPE yare_doctor_forgotten_sessions gauge"; printf 'yare_doctor_forgotten_sessions %s\n' "$FORGOT_N"
  echo "# TYPE yare_doctor_session_memory_bytes gauge"
  echo "$SCAN" | awk -F'\t' '$1 == "SESS" { printf "yare_doctor_session_memory_bytes{session=\"%s\",host=\"%s\"} %d\n", $2, $15, $7 * 1048576 }'
  echo "# TYPE yare_doctor_session_cpu_percent gauge"
  echo "$SCAN" | awk -F'\t' '$1 == "SESS" { printf "yare_doctor_session_cpu_percent{session=\"%s\"} %s\n", $2, $6 }'
  echo "# TYPE yare_doctor_session_network_bytes gauge"
  echo "$NETSESS" | awk -F'\t' 'NF { printf "yare_doctor_session_network_bytes{session=\"%s\",direction=\"in\"} %d\nyare_doctor_session_network_bytes{session=\"%s\",direction=\"out\"} %d\n", $1, $2, $1, $3 }'
  echo "# TYPE yare_doctor_stale_git_locks gauge"; printf 'yare_doctor_stale_git_locks %s\n' "$(echo "$LOCKS" | awk 'NF { n++ } END { print n + 0 }')"
  echo "# TYPE yare_doctor_session_processes gauge"
  echo "$SCAN" | awk -F'\t' '$1 == "SESS" { printf "yare_doctor_session_processes{session=\"%s\"} %s\n", $2, $5 }'
}

# ---- --installed: which coding agents are installed on this Mac (nothing is run, only looked for) ----
# Prints one line per agent found, by name in PATH and the usual install folders: name<TAB>path (or "-")<TAB>sessions running now
installed_scan() {
  local dirs d a f found run runs name seen=" "
  dirs="${PATH//:/ } $HOME/.local/bin $HOME/.claude/local $HOME/.npm-global/bin $HOME/.bun/bin $HOME/.cargo/bin $HOME/.opencode/bin $HOME/.amp/bin $HOME/.cursor/bin $HOME/.volta/bin $HOME/go/bin /opt/homebrew/bin /usr/local/bin"
  runs=$(echo "$SCAN" | awk -F'\t' '$1 == "SESS" { split($2, p, "#"); c[p[1]]++ } END { for (k in c) printf " %s=%d ", k, c[k] }')
  for a in $AGENT_BINS $AGENT_BINJS; do
    name="${a#*=}"; name="${name%%:*}"; f=1
    case "$a" in q=*|forge=*|acli=*|oz=*|*:?) f=0;; esac   # other tools use these names, so a file called that proves nothing
    a="${a%%=*}"; found=""
    case "$seen" in *" $name "*) continue;; esac
    if (( f )); then
      for d in $dirs; do
        if [ -x "$d/$a" ] && [ ! -d "$d/$a" ]; then found="$d/$a"; break; fi
      done
    fi
    run=0; case "$runs" in *" $name="*) run="${runs#* "$name="}"; run="${run%% *}";; esac
    if [ -n "$found" ] || [ "$run" -gt 0 ]; then printf '%s\t%s\t%s\n' "$a" "${found:--}" "$run"; seen="$seen$name "; fi
  done
}

installed_mode() {
  prepare
  banner "installed agents"
  installed_body
}
installed_body() {
  section "CODING AGENTS ON THIS $(echo "$MACH" | tr a-z A-Z)" "looked for by name in your PATH and the usual install folders"
  local n=0 a where run state
  while IFS=$'\t' read -r a where run; do
    [ -n "$a" ] || continue
    n=$((n + 1))
    if [ "$where" = "-" ]; then where="(running, not found in PATH)"; else where="${where/#$HOME/~}"; fi
    if [ "$run" -gt 0 ]; then state="$run running now"; else state="installed, not running"; fi
    printf '  %s%-14s%s %-48s %s\n' "$B" "$a" "$X" "$where" "$state"
  done <<< "$(installed_scan)"
  if (( n == 0 )); then printf '  %sNo coding agent found in PATH or the usual install folders.%s\n' "$D" "$X"; fi
  section "APPS THAT RUN AGENTS" "installed in /Applications or ~/Applications"
  local app m=0 d
  for app in "Claude" "Codex" "ChatGPT" "Cursor" "Windsurf" "Antigravity" "Zed" "Conductor" "Warp" "Ghostty" "iTerm" "Visual Studio Code" "T3 Code" "T3 Code (Beta)" "Xcode"; do
    for d in /Applications "$HOME/Applications"; do
      if [ -d "$d/$app.app" ]; then printf '  %s%-20s%s %s\n' "$B" "$app" "$X" "${d/#$HOME/~}/$app.app"; m=$((m + 1)); break; fi
    done
  done
  if (( m == 0 )); then printf '  %sNone of the common ones found.%s\n' "$D" "$X"; fi
}

# ---- --sessions: just the sessions table ----
sessions_mode() { prepare; banner "agents"; echo; sessions_table 999 1; }

# ---- --snippet launchd|cron|tmux|zsh|statusline: config you can paste to run the doctor automatically (printed, nothing is installed) ----
snippet_mode() {
  local me; me=$(command -v yare-doctor 2>/dev/null || true)
  [ -n "$me" ] || me="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/$(basename "${BASH_SOURCE[0]:-$0}")"
  case ${SNIP:-} in
    launchd) cat <<EOF2
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.yare.doctor</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$me</string><string>--check</string><string>--notify</string></array>
  <key>StartInterval</key><integer>600</integer>
  <key>RunAtLoad</key><false/>
</dict></plist>
<!-- Save everything above as ~/Library/LaunchAgents/com.yare.doctor.plist and run:
       launchctl load ~/Library/LaunchAgents/com.yare.doctor.plist
     Every 10 minutes it shows a macOS notification when something needs a look. Remove it with launchctl unload (same file). -->
EOF2
    ;;
    cron) printf '# crontab -e   (cron cannot show notifications; use launchd or systemd for those). Writes one line to a log every 10 minutes:
*/10 * * * * /bin/bash %s --oneline >> $HOME/yare-doctor.log 2>&1
' "$me" ;;
    systemd) cat <<EOF2
# ~/.config/systemd/user/yare-doctor.service
[Service]
Type=oneshot
ExecStart=/bin/bash $me --check --notify
SuccessExitStatus=1 2

# ~/.config/systemd/user/yare-doctor.timer
[Timer]
OnBootSec=10min
OnUnitActiveSec=10min
[Install]
WantedBy=timers.target

# Save the two parts as those files, then: systemctl --user enable --now yare-doctor.timer
# Every 10 minutes it shows a notification when something needs a look. Stop it with: systemctl --user disable --now yare-doctor.timer
EOF2
    ;;
    tmux) printf '# ~/.tmux.conf: the one-line status on the right of the tmux bar, refreshed every 15 seconds
set -g status-interval 15
set -g status-right "#(/bin/bash %s --oneline) %%H:%%M"
' "$me" ;;
    zsh) printf '# ~/.zshrc: a command that prints the one-line status when you want it (about a second per call, so not in your prompt)
agents() { /bin/bash %s --oneline; }
alias doctor="/bin/bash %s"
' "$me" "$me" ;;
    statusline) printf '# ~/.claude/settings.json: the Claude Code status line shows the one-line status
{
  "statusLine": { "type": "command", "command": "/bin/bash %s --oneline" }
}
' "$me" ;;
    *) echo "usage: yare-doctor.sh --snippet launchd|systemd|cron|tmux|zsh|statusline   (prints configuration to paste; installs nothing)" >&2; return 2 ;;
  esac
}

# ---- --html: the report as one self-contained web page (redirect it to a file; it is printed, not saved) ----
html_wrap() {
  local body; body=$(sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')
  cat <<EOF2
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>yare-doctor report</title>
<style>
:root { --bg:#fbfbfa; --fg:#1d1f24; --dim:#6b7280; }
@media (prefers-color-scheme: dark) { :root { --bg:#0f1117; --fg:#e6e8ee; --dim:#8b93a5; } }
body { margin:0; background:var(--bg); color:var(--fg); font:14px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace; }
main { max-width:110ch; margin:0 auto; padding:24px 16px; }
pre { white-space:pre-wrap; word-break:break-word; margin:0; }
footer { color:var(--dim); margin-top:16px; font-size:12px; }
</style></head><body><main><pre>
$body
</pre><footer>Made with yare-doctor $VERSION, a read-only script: https://github.com/Yare-Org/yare-doctor</footer></main></body></html>
EOF2
}

# ---- the tabbed screen: what plain `yare-doctor` opens in a terminal (clickable tabs, scrolling, refresh) ----
TAB_NAMES=(Now Agents Processes Week "Clean up" Help)
tab_para() { printf '%s\n' "$1" | fold -s -w $((COLS - 4)) | sed "s/^/  ${D}/;s/\$/${X}/"; }
sec_services() {
  (( SVC_N > 0 )) || return 0
  section "BACKGROUND SERVICES" "agents waiting for messages or jobs; not counted as sessions"
  echo "$SCAN" | uawk -F'\t' "$AWKLIB"'$1 == "SVC" { print "  " YEL DOT RST " " BLD pad($2, 14) RST "  " DIM "open " RST rp($4, 8) "   " rp(mb($5), 8) }'
}
sec_unknown() {
  (( UNK_N > 0 )) || return 0
  section "NOT RECOGNISED" "look like coding agents, but are not on the list"
  echo "$SCAN" | uawk -F'\t' "$AWKLIB"'$1 == "UNK" { print "  " MAG DOT RST " " BLD pad($2, 22) RST "  " DIM "pid " $3 ", open " $4 RST }'
  tab_para "Run YARE_DOCTOR_AGENTS=NAME yare-doctor to include one, and send the output of: yare-doctor capture"
}
# The five tabs of the screen
tab_now() {
  verdict; echo; dash
  if (( SESS_N > 0 )); then echo; sessions_table 12 0 1; fi
  if has_notes; then echo; print_notes; fi
}
tab_agents() {
  if (( SESS_N > 0 )); then echo; tree_body; else printf '\n  %sNo coding agent is running.%s\n' "$D" "$X"; fi
  sec_services; sec_unknown; installed_line
}
tab_processes() { echo; procs_table; sec_helpers; sec_ports; sec_awake; }
tab_cleanup() { cleanup_body; }
# the agents that are installed but have no session open, on one line
installed_line() {
  local idle; idle=$(installed_scan | awk -F'\t' '$3 == 0 { printf "%s%s", (n++ ? ", " : ""), $1 }')
  if [ -n "$idle" ]; then printf '\n'; tab_para "Installed, not running: $idle"; fi
}
tab_help() {
  section "KEYS"
  help_row "left, right, 1 to 5" "switch tabs (or click one)"; help_row "?" "this help"; help_row "up, down, wheel" "scroll; g and G jump to the top and the end"
  help_row "r" "refresh"; help_row "a" "refresh by itself every 5 seconds"; help_row "q" "quit"
  section "COMMANDS"
  help_row "yare-doctor week" "did your agents get in each other's way?"; help_row "yare-doctor today" "who was building when, one lane per agent"
  help_row "yare-doctor watch" "do their builds collide with yours?"; help_row "yare-doctor worktrees" "which agent worktrees can go"
  help_row "yare-doctor port 3000" "what holds a port"; help_row "yare-doctor why 1234" "who started a process"
  help_row "yare-doctor help all" "everything else"
  printf '\n'; tab_para "Read-only: nothing is written, stopped or sent."
}
help_row() { printf '  %s%-22s%s  %s\n' "$B" "$1" "$X" "$2"; }
tab_week() { if [ -z "${WEEK_TXT:-}" ]; then WEEK_TXT=$(history_body 7); fi; printf '%s\n' "$WEEK_TXT"; }
# TAB_TXT holds each tab as text. The week reads the agents' logs, so it is only filled in once you open it.
tabs_put() { TAB_TXT[$1]=$(printf '%s\n' "$2" | sed '1{/^[[:space:]]*$/d;}'); TAB_N[$1]=$(printf '%s\n' "${TAB_TXT[$1]}" | wc -l | tr -d ' '); }
tabs_render() {
  tabs_put 0 "$(tab_now)"; tabs_put 1 "$(tab_agents)"; tabs_put 2 "$(tab_processes)"; tabs_put 4 "$(tab_cleanup)"; tabs_put 5 "$(tab_help)"
  if [ -n "${WEEK_TXT:-}" ]; then tabs_put 3 "$WEEK_TXT"; else tabs_put 3 "  Reading the logs of the last 7 days..."; fi
}
tabs_week() {
  if (( TAB_CUR == 3 )) && [ -z "${WEEK_TXT:-}" ]; then tabs_draw; WEEK_TXT=$(history_body 7); tabs_put 3 "$WEEK_TXT"; fi
}
tabs_draw() {
  local out i x vis h total maxs lines shown n hint auto_t row=4 left right gap foot
  h=$((TROWS - 4))
  total=${TAB_N[$TAB_CUR]}; maxs=$((total - h)); (( maxs < 0 )) && maxs=0
  (( TAB_SCROLL > maxs )) && TAB_SCROLL=$maxs; (( TAB_SCROLL < 0 )) && TAB_SCROLL=0
  foot=$D
  # every row is placed by its row number and line wrapping is off, so nothing can push the title and the tab bar off the screen
  left="  yare-doctor"; right="$(machine_line)  "; if (( ${#right} > TCOLS - 20 )); then right=""; fi
  gap=$(( TCOLS - ${#left} - ${#right} )); (( gap < 1 )) && gap=1
  out=$'\033[1;1H'"  ${B}yare-doctor${X}$(printf '%*s' "$gap" '')${D}${right}${X}"$'\033[K'
  out="$out"$'\033[2;1H '; x=2
  for i in 0 1 2 3 4; do
    vis=" ${TAB_NAMES[$i]} "
    TAB_X0[$i]=$x; TAB_X1[$i]=$((x + ${#vis} - 1))
    if (( i == TAB_CUR )); then out="$out$B"$'\033[7m'"$vis"$'\033[0m'; else out="$out$D$vis$X"; fi
    x=$((x + ${#vis} + 1)); out="$out "
  done
  out="$out"$'\033[K\033[3;1H\033[K'
  lines=$(printf '%s\n' "${TAB_TXT[$TAB_CUR]}" | sed -n "$((TAB_SCROLL + 1)),$((TAB_SCROLL + h))p")
  shown=0
  while IFS= read -r line; do out="$out"$'\033['"$row"';1H'"$line"$'\033[K'; row=$((row + 1)); shown=$((shown + 1)); done <<< "$lines"
  while (( shown < h )); do out="$out"$'\033['"$row"$';1H\033[K'; row=$((row + 1)); shown=$((shown + 1)); done
  if (( TAB_AUTO )); then auto_t="refreshing every 5 s"; else auto_t="r refresh"; fi
  if [ "$DOT" = "●" ]; then hint="  ←/→ tabs  ↑/↓ scroll  $auto_t  ? help  q quit"; else hint="  arrows: tabs, scroll  $auto_t  ?: help  q: quit"; fi
  n=""; (( total > h )) && n="  $((TAB_SCROLL + 1))-$((TAB_SCROLL + h > total ? total : TAB_SCROLL + h)) of $total"
  out="$out"$'\033['"$TROWS"';1H'"$foot$hint$n  ${TAB_STATUS:-${TAB_STAMP:+updated $TAB_STAMP}}"$'\033[0m\033[K'
  printf '%s' "$out"
}
tabs_size() {
  local sz; sz=$(stty size 2>/dev/null) || sz=""
  TROWS=${sz%% *}; TCOLS=${sz##* }
  [[ $TROWS =~ ^[0-9]+$ ]] && (( TROWS > 0 )) || TROWS=$(tput lines 2>/dev/null || echo 30)
  [[ $TCOLS =~ ^[0-9]+$ ]] && (( TCOLS > 0 )) || TCOLS=$(tput cols 2>/dev/null || echo 100)
  [[ $TROWS =~ ^[0-9]+$ ]] || TROWS=30; [[ $TCOLS =~ ^[0-9]+$ ]] || TCOLS=100
}
tabs_refresh() {
  TAB_STATUS="refreshing..."; tabs_draw
  prepare; if (( ! TAB_AUTO )); then WEEK_TXT=""; fi; tabs_render; tabs_week
  TAB_STATUS=""; TAB_STAMP=$(date +%H:%M); TAB_LAST=$(date +%s)
}
tabs_key() { # reads one key; sets KEY (TIMEOUT, ESC, UP DOWN LEFT RIGHT PGUP PGDN HOME END BTAB TAB ENTER, MOUSE:<seq> or the character)
  local c c2 seq=""
  KEY=""
  IFS= read -rsn1 -t 1 c || { KEY=TIMEOUT; return; }
  if [ -z "$c" ]; then KEY=ENTER; return; fi
  if [ "$c" = $'\033' ]; then
    IFS= read -rsn1 -t 1 c2 || { KEY=ESC; return; }
    if [ "$c2" = "[" ]; then
      while IFS= read -rsn1 -t 1 c; do
        seq="$seq$c"
        case $c in [A-Za-z~]) break ;; esac
      done
      case $seq in
        A) KEY=UP ;; B) KEY=DOWN ;; C) KEY=RIGHT ;; D) KEY=LEFT ;; Z) KEY=BTAB ;; H|1~) KEY=HOME ;; F|4~) KEY=END ;; 5~) KEY=PGUP ;; 6~) KEY=PGDN ;;
        "<"*) KEY="MOUSE:$seq" ;;
        *) KEY=OTHER ;;
      esac
    elif [ "$c2" = "O" ]; then
      IFS= read -rsn1 -t 1 c || true
      case $c in A) KEY=UP ;; B) KEY=DOWN ;; C) KEY=RIGHT ;; D) KEY=LEFT ;; *) KEY=OTHER ;; esac
    else KEY=OTHER; fi
    return
  fi
  if [ "$c" = $'\t' ]; then KEY=TAB; return; fi
  KEY=$c
}
tabs_mode() {
  tabs_size
  if (( TROWS < 14 || TCOLS < 80 )); then
    printf 'The terminal is too small for the tabbed view (%dx%d, needs 80x14). Showing the plain report.\n' "$TCOLS" "$TROWS" >&2
    snapshot; return
  fi
  local saved_stty dirty=1 mb mx my fin m now
  TAB_CUR=0; TAB_SCROLL=0; TAB_AUTO=0; TAB_STAMP=""; TAB_STATUS=""; TAB_LAST=$(date +%s); RESIZED=0
  TAB_TXT=(); TAB_N=(); TAB_X0=(); TAB_X1=()
  WANT_TREE=1
  saved_stty=$(stty -g 2>/dev/null || true)
  tabs_cleanup() { printf '\033[?7h\033[?1006l\033[?1000l\033[?25h\033[?1049l'; [ -n "$saved_stty" ] && stty "$saved_stty" 2>/dev/null; return 0; }
  trap 'tabs_cleanup; exit 0' EXIT
  trap 'exit 130' INT TERM
  trap 'RESIZED=1' WINCH
  stty -echo 2>/dev/null || true
  printf '\033[?1049h\033[?25l\033[?7l\033[?1000h\033[?1006h\033[2J\033[H'
  TABMODE=1
  COLUMNS=$TCOLS; setup_ui
  printf '\033[H  %sReading the process list...%s\033[J' "$D" "$X"
  prepare; tabs_render; TAB_STAMP=$(date +%H:%M); TAB_LAST=$(date +%s)
  while true; do
    if (( RESIZED )); then RESIZED=0; tabs_size; COLUMNS=$TCOLS; setup_ui; tabs_render; printf '\033[2J'; dirty=1; fi
    if (( dirty )); then tabs_week; tabs_draw; dirty=0; fi
    tabs_key
    case $KEY in
      TIMEOUT) local osz="$TROWS $TCOLS"; tabs_size; if [ "$osz" != "$TROWS $TCOLS" ]; then RESIZED=1; fi
               now=$(date +%s); if (( TAB_AUTO )) && (( now - TAB_LAST >= 5 )); then tabs_refresh; dirty=1; fi ;;
      q|Q) break ;;
      RIGHT|TAB|l) TAB_CUR=$(( TAB_CUR == 5 ? 0 : (TAB_CUR + 1) % 5 )); TAB_SCROLL=0; dirty=1 ;;
      LEFT|BTAB|h) TAB_CUR=$(( TAB_CUR == 5 ? 4 : (TAB_CUR + 4) % 5 )); TAB_SCROLL=0; dirty=1 ;;
      [1-6]) TAB_CUR=$((KEY - 1)); TAB_SCROLL=0; dirty=1 ;;
      "?") TAB_CUR=5; TAB_SCROLL=0; dirty=1 ;;
      DOWN|j|ENTER) TAB_SCROLL=$((TAB_SCROLL + 1)); dirty=1 ;;
      UP|k) TAB_SCROLL=$((TAB_SCROLL - 1)); dirty=1 ;;
      PGDN|" "|f) TAB_SCROLL=$((TAB_SCROLL + TROWS - 5)); dirty=1 ;;
      PGUP|b) TAB_SCROLL=$((TAB_SCROLL - TROWS + 5)); dirty=1 ;;
      HOME|g) TAB_SCROLL=0; dirty=1 ;;
      END|G) TAB_SCROLL=99999; dirty=1 ;;
      r|R) tabs_refresh; dirty=1 ;;
      a|A) TAB_AUTO=$((1 - TAB_AUTO)); dirty=1 ;;
      MOUSE:*)
        m=${KEY#MOUSE:<}; fin=${m: -1}; m=${m%?}
        IFS=';' read -r mb mx my <<< "$m"
        case $mb in
          64) TAB_SCROLL=$((TAB_SCROLL - 3)); dirty=1 ;;
          65) TAB_SCROLL=$((TAB_SCROLL + 3)); dirty=1 ;;
          0) if [ "$fin" = M ] && [ "${my:-0}" = 2 ]; then
               for m in 0 1 2 3 4; do
                 if (( mx >= TAB_X0[m] && mx <= TAB_X1[m] )); then TAB_CUR=$m; TAB_SCROLL=0; dirty=1; fi
               done
             fi ;;
        esac ;;
    esac
  done
  exit 0
}

# ---- --completions bash|zsh ----
completions_mode() {
  local opts="week today edits worktrees ping processes history disk port ports mcp watch live tree why cleanup share redact json sessions installed check plain tabs help --watch --live --why --oneline --check --card --awards --vibe --tree --cleanup --installed --sessions --notify --html --snippet --rules --prom --share --redact --json --selftest --checksum --no-color --color --version --help --limit-mem --limit-cpu --limit-sessions --completions --capture --from --md --ascii --light --slow --compare --zoo"
  case ${COMPL_SHELL:-} in
    bash) printf '_yare_doctor() { COMPREPLY=( $(compgen -W "%s" -- "${COMP_WORDS[COMP_CWORD]}") ); }\ncomplete -F _yare_doctor yare-doctor yare-doctor.sh\n' "$opts" ;;
    zsh) printf '#compdef yare-doctor yare-doctor.sh\n_arguments "*: :(%s)"\n' "$opts" ;;
    *) echo "usage: yare-doctor.sh --completions bash|zsh   (for example: eval \"\$(bash yare-doctor.sh --completions bash)\")" >&2; return 2 ;;
  esac
}

setup_ui
run_mode() {
  case $MODE in rules|completions|checksum) ;; *) if [ "$OS" = other ]; then echo "yare-doctor runs on macOS, Linux and Windows (in Git Bash). This is $(uname -s)." >&2; return 2; fi
    if [ "$OS" = linux ] && ! ps -o pid= -p $$ >/dev/null 2>&1; then echo "yare-doctor needs the usual ps. On a small system, install the package called procps." >&2; return 2; fi ;; esac
  case $MODE in
    watch) watch_mode ;; selftest) selftest ;; live) live ;; why) why ;; checksum) checksum ;; oneline) oneline ;;
    check) check ;; card) card ;; awards) awards ;; vibe) vibe_mode ;; cleanup) cleanup_mode ;; rules) rules_mode ;;
    prom) prom_mode ;; zoo) zoo_mode ;; slow) slow_mode ;; compare) compare_mode ;; capture) capture_mode ;; tree) tree_mode ;; completions) completions_mode ;; snippet) snippet_mode ;; tabs) tabs_mode ;; installed) installed_mode ;; history) history_mode ;; today) today_mode ;; edits) edits_mode ;; worktrees) worktrees_mode ;; ping) ping_mode ;; processes) processes_mode ;; disk) disk_mode ;; port) port_mode ;; ports) ports_mode ;; mcp) mcp_mode ;; sessions) sessions_mode ;; *) snapshot ;;
  esac
}
if (( MD )) && (( ! JSON )); then echo '```'; run_mode; rc=$?; echo '```'; exit "$rc"; fi
if (( HTML )) && (( ! JSON )); then run_mode 2>&1 | html_wrap; exit "${PIPESTATUS[0]}"; fi
run_mode
exit $?

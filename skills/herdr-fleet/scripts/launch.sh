#!/bin/zsh
# usage: [MODEL=<id>] [EFFORT=<level>] R=<run dir> launch.sh <name> <pane> <agent|kind> [extra agent args...]
# <agent> is a key in .herdr-fleet.config.json in the project root (git top level of the current directory). No config there: it stops and creates nothing.
# If it is not a key but is a herdr agent kind (see `herdr agent start --help`) or command-code, that CLI starts with its own defaults.
# The model is optional: MODEL=<id> overrides the config, and with no model at all the CLI picks its default.
# EFFORT=<low|medium|high|xhigh|max> overrides the reasoning/effort flag for claude (--effort), codex (-c model_reasoning_effort=...), and grok (--effort).
# Find current ids with models.sh. Starts: <kind> [--model <model>] <config args> <extra args>. Send the task with prompt.sh.
# Herdr app (FLEET_BACKEND=hc): <pane> is the placeholder grid.py prints and is not used. The agent gets a terminal named
# <name> and starts through your interactive login shell, so it has the environment a pane shell has. With the app window
# open, the terminal gets its own tab in the orchestrator's space, named <name>, and outlives the orchestrator like a pane.
# Without a window (plain herdr-core) it has no tab and ends with the orchestrator.
: ${R:?set R to the run dir}; R=${R:a}  # absolute: panes and command-code-run.sh resolve it from another cwd
E=$(${0:A:h}/session.py) || exit 1; eval "$E"  # this agent's own herdr session, pinned in $R/herdr.env
source ${0:A:h}/backend.sh
set -o pipefail  # a failed herdr start must fail the script, not just print ERR
TOP=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "run launch.sh from inside the project repo (the config lives at its top level)" >&2; exit 1; }
CFG=$TOP/.herdr-fleet.config.json
[ -f $CFG ] || { echo "no fleet config at $CFG. Run launch.sh from the repo that holds the config. Only for a new project: copy ${0:A:h:h}/herdr-fleet.config.example.json there and keep the agents you have." >&2; exit 1; }
N=$1; PANE=$2; AGENT=$3; shift 3
if [ $BE = hc ]; then KINDS=$HC_KINDS; else KINDS=$(herdr agent start --help 2>/dev/null | sed -n 's/.*possible values: //p' | tr -d '[],'); fi
A=(${(f)"$(python3 -c 'import json,sys,os
c=json.load(open(sys.argv[1]))["agents"]; n=sys.argv[2]
a=c.get(n) or ({"kind": n} if n in sys.argv[3].split() else None)
a or sys.exit("unknown agent " + n + "; configured: " + ", ".join(c) + "; or use a herdr kind: " + sys.argv[3])
kind=a["kind"]; model=os.environ.get("MODEL") or a.get("model")
flag=a.get("model_flag") or ("-m" if kind in ("command-code", "opencode", "gemini") else "--model")
args=list(a.get("args", []))
effort=os.environ.get("EFFORT", "").strip()
if effort:
    if kind in ("claude", "grok"):
        cleaned=[]; i=0
        while i < len(args):
            if args[i] in ("--effort", "--reasoning-effort") and i + 1 < len(args):
                i += 2; continue
            if args[i].startswith(("--effort=", "--reasoning-effort=")):
                i += 1; continue
            cleaned.append(args[i]); i += 1
        args = cleaned + ["--effort", effort]
    elif kind == "codex":
        cleaned=[]; i=0
        while i < len(args):
            if args[i] == "-c" and i + 1 < len(args) and args[i + 1].startswith("model_reasoning_effort="):
                i += 2; continue
            cleaned.append(args[i]); i += 1
        args = cleaned + ["-c", f"model_reasoning_effort=\"{effort}\""]
    else:
        print(f"note: EFFORT={effort} is not mapped for kind {kind}", file=sys.stderr)
print(kind, *([flag, model] if model else []), *args, sep="\n")' $CFG $AGENT "$KINDS command-code")"}) || exit 1
[ $BE = hc ] || herdr pane get $PANE >/dev/null 2>&1 || { echo "pane $PANE does not exist; check the id from grid.py" >&2; exit 1; }
mkdir -p $R/briefs $R/reports $R/work/$N
if [ $BE = hc ]; then
  # the orchestrator's space, if the app window shows this terminal
  SPACE=$([ -n "${HC_TERMINAL_ID:-}" ] && hc get $HC_TERMINAL_ID --json 2>/dev/null | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["labels"]["herdr.space"])
except Exception: pass')
  TAB=fleet-$N-$(print -rn -- $R | cksum | cut -d' ' -f1)  # one tab per agent: a shared tab halves each new pane
  # hc_term [command line]: start terminal <name> in $R. No command line: a plain shell.
  hc_term() {
    local place=() cmd=()
    [ -n "$SPACE" ] && place=(--outlive-parent --label herdr.space=$SPACE --label herdr.tab=$TAB)
    [ $# -gt 0 ] && cmd=(-- ${SHELL:-/bin/zsh} -lic "$1")
    # --no-notify: watch.sh wakes the orchestrator, so hc types no notes of its own into it
    hc run --bg --json --no-notify --name $N --cwd $R --label fleet.run=$R $place $cmd >/dev/null
  }
  name_tab() { [ -z "$SPACE" ] || herdr-app do tab.rename --id $TAB --name $N >/dev/null 2>&1; }
else
  herdr pane run $PANE "cd ${(q)R}" >/dev/null 2>&1; sleep 1
fi
if [ $A[1] = command-code ]; then
  # herdr cannot classify command-code's TUI, so it runs headless: one `cmd -p` per task, in this pane (see command-code-run.sh)
  # Herdr app: the same, in a plain shell terminal named after the agent.
  [ $BE = hc ] && { hc_term || exit 1; PANE=$N; sleep 1; name_tab; }
  print -r -- command-code > $R/work/$N/kind && print -r -- $PANE > $R/work/$N/pane
  printf '%s\n' $A[2,-1] "$@" > $R/work/$N/args
  echo "start $N command-code (headless, no agent started). Send the task with prompt.sh."
  exit 0
fi
# codex asks "Trust this folder?" for a new git repo and blocks the start. Trust the run dir's repo for this session only (not saved).
[ $A[1] = codex ] && A+=(-c "projects={\"$(git -C $R rev-parse --show-toplevel 2>/dev/null || print -r -- ${R:A})\"={trust_level=\"trusted\"}}")
if [ $BE = hc ]; then
  # without --no-daemon codex runs its commands in a shared server, outside its hc terminal
  [ $A[1] = codex ] && A+=(--no-daemon)
  # Ready means idle or done. A CLI that reports no status to hc stays unknown: accept it after 15 s. Returns 3 if it exited.
  start() {
    local argv=($(be_bin $A[1]) $A[2,-1] "$@") s i
    hc_term "${(j: :)${(@q)argv}}" || return 1
    for i in {1..${START_WAIT_S:-90}}; do
      s=$(be_status $N)
      case $s in
        idle|done) break;;
        gone) return 3;;
        blocked) name_tab; echo "ERR agent is stuck in a startup dialog, see: hc read $N"; return 1;;
        unknown) [ $i -ge 15 ] && break;;
      esac
      sleep 1
    done
    name_tab
    [[ $s == (idle|done) ]] || echo "note: hc has status '$s' for $N, not idle. Check its screen: hc read $N"
    echo "start $N $argv"
  }
else
  # herdr prints errors as JSON on stderr, so read both streams.
  start() { herdr agent start $N --kind $A[1] --pane $PANE --timeout 90000 -- $A[2,-1] "$@" 2>&1 \
    | python3 -c 'import json,sys; s=sys.stdin.read(); r=json.loads(s).get("result") if s.startswith("{") else None
print("start", r["agent"]["name"], r["argv"]) if r else sys.exit("ERR " + s.strip() + ("\nagent is stuck in a startup dialog, see: herdr agent read " + sys.argv[1] if "agent_not_ready" in s else ""))' $N; }
fi
start "$@"; rc=$?
# An agent CLI can self-update on start and exit ("Please restart Codex"). Retry once if it is gone.
[ $rc = 0 ] && { sleep 8; [ "$(be_status $N)" = gone ] && rc=3; }
[ $rc = 3 ] && { echo "agent $N exited after start, restarting once"; start "$@"; rc=$?; }
[ $rc = 0 ] || { [ $rc = 3 ] && echo "ERR agent $N exited again${${BE:#herdr}:+; its output: hc read $N --lines 40}" >&2; exit 1; }

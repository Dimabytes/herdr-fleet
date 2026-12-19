#!/bin/zsh
# usage: R=<run dir> cleanup.sh [--close] [name...]
# Dry run by default: prints the processes and panes it would stop and close. --close acts.
# Stops only processes whose command line contains $R/work/<name>/, and closes only the pane of an agent named in
# this run. Never closes the orchestrator's own pane ($HERDR_PANE_ID). Re-tile the tab with grid.py afterwards.
# Herdr app: a pane is the agent's terminal. It is closed only if it carries this run's label (launch.sh sets
# fleet.run), so a terminal of the same name from another run stays. Never closes the orchestrator's own ($HC_TERMINAL_ID).
: ${R:?set R to the run dir}; R=${R:a}  # absolute: panes and command-code-run.sh resolve it from another cwd
E=$(${0:A:h}/session.py) || exit 1; eval "$E"  # this agent's own herdr session, pinned in $R/herdr.env
source ${0:A:h}/backend.sh
ACT=0; [ "$1" = --close ] && { ACT=1; shift; }
names=("$@")
if [ ${#names} -eq 0 ]; then for d in $R/work/*(/N); do [ ${d:t} = orchestrator ] || names+=(${d:t}); done; fi
if [ $BE = hc ]; then
  SELF=${HC_TERMINAL_ID:-}
else
  SELF=${HERDR_PANE_ID:-}
  live=$(herdr pane list 2>/dev/null | python3 -c 'import json,sys; print(" ".join(p["pane_id"] for p in json.load(sys.stdin)["result"]["panes"]))' 2>/dev/null)
fi
for n in $names; do
  if [ $BE = hc ]; then
    pane=$(hc get $n --json 2>/dev/null | python3 -c 'import json,sys
try:
    t = json.load(sys.stdin)
    if t["state"] == "live" and t["labels"].get("fleet.run") == sys.argv[1]: print(t["address"])
except Exception: pass' $R)
  else
    pane=$(herdr agent get $n 2>/dev/null | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["result"]["agent"]["pane_id"])
except Exception: pass')
    # command-code has no herdr agent: fall back to the pane recorded at launch, if it is still open
    if [ -z "$pane" ] && [ -f $R/work/$n/pane ]; then p=$(cat $R/work/$n/pane); [[ " $live " == *" $p "* ]] && pane=$p; fi
  fi
  pat=$(python3 -c 'import re,sys; print(re.escape(sys.argv[1]))' "$R/work/$n/")  # regex-escaped: a path must match only itself
  procs=$(pgrep -f "$pat" | wc -l | tr -d ' ')
  echo "$n: pane=${pane:-none} processes=$procs"
  [ $ACT = 1 ] || continue
  [ -n "$pane" ] && [ "$pane" = "$SELF" ] && { echo "  skip: that is this orchestrator's pane"; continue; }
  pkill -f "$pat" 2>/dev/null
  [ -n "$pane" ] && be_close $pane && echo "  closed $pane"
done
[ $ACT = 1 ] || echo "dry run: add --close to act"

# Terminal control for both Herdr programs, so every fleet script reads the same on each. Source it (zsh) after the
# session.py eval, which sets FLEET_BACKEND from the pin in $R/herdr.env:
#   herdr (default)  Herdr TUI: the `herdr` CLI. An agent is a named occupant of a pane.
#   hc               Herdr app: herdr-core's `hc` CLI. An agent is a terminal, addressed by the same name.
BE=${FLEET_BACKEND:-herdr}
[[ $BE == (herdr|hc) ]] || { echo "FLEET_BACKEND must be herdr or hc, got '$BE'" >&2; exit 1; }

# be_bin <kind>: the command of that agent CLI
be_bin() { case $1 in cursor) echo cursor-agent;; command-code) echo cmd;; *) echo $1;; esac; }
# bare kinds launch.sh accepts in the Herdr app, which has no kind list of its own (same names as `herdr agent start --kind`)
HC_KINDS="pi claude codex gemini cursor devin agy cline omp mastracode opencode copilot kimi kiro droid amp grok hermes kilo qodercli qwen letta maki muse"

# be_status <agent>: idle | working | blocked | done | unknown | gone
# hc: `error` also needs a person, so it reads as blocked; a CLI that reports no status to hc reads as unknown.
be_status() {
  if [ $BE = hc ]; then
    hc get $1 --json 2>/dev/null | python3 -c 'import json,sys
try:
    t = json.load(sys.stdin); s = t["status"]; s = s["state"] if isinstance(s, dict) else s
    print("gone" if t["state"] != "live" else {"error": "blocked"}.get(s, s or "unknown"))
except Exception: print("gone")'
  else
    herdr agent get $1 2>/dev/null | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["result"]["agent"]["agent_status"])
except Exception: print("gone")'
  fi
}

# be_screen <agent> <lines>: its visible screen as text
be_screen() { if [ $BE = hc ]; then hc read $1 --lines 0 2>/dev/null; else herdr agent read $1 --source visible --lines $2 2>/dev/null; fi; }

# be_keys <agent> <key>...: press keys (enter, ctrl+x, ...)
be_keys() { if [ $BE = hc ]; then hc keys "$@" >/dev/null; else herdr agent send-keys "$@" >/dev/null; fi; }

# be_wait <agent> <seconds>: block until the agent stops working, at most that long
be_wait() { if [ $BE = hc ]; then hc wait $1 --timeout $2 >/dev/null 2>&1; else herdr agent wait $1 --timeout $(($2 * 1000)) >/dev/null 2>&1; fi; }

# be_notify <title> <body>: a desktop notification. The Herdr app has none: it marks a done or blocked agent itself.
be_notify() { [ $BE = hc ] || herdr notification show "$1" --body "$2" --sound request >/dev/null 2>&1; }

# be_send <agent> <text>: paste the text and press Enter, no wait. Fails when the agent is gone or blocked.
be_send() { if [ $BE = hc ]; then hc send --json $1 "$2" >/dev/null; else herdr agent prompt $1 "$2" >/dev/null; fi; }

# be_send_started <agent> <text>: the same, and fails unless the agent took the text within 20 s (working or blocked).
be_send_started() {
  [ $BE = hc ] || { herdr agent prompt $1 "$2" --wait --until working --until blocked --timeout 20000 >/dev/null; return; }
  local out s i
  out=$(hc send --json $1 "$2") || return 1
  [[ $out == *'"started":true'* ]] && return 0
  # hc saw no new turn. A CLI that reports no status stays unknown: take the send as delivered.
  for i in {1..${SEND_WAIT_S:-20}}; do
    s=$(be_status $1)
    [[ $s == (working|blocked|unknown) ]] && return 0
    [ $s = gone ] && return 1
    sleep 1
  done
  return 1
}

# command-code runs headless in a plain shell, kept in work/<agent>/pane: a pane id (herdr) or a terminal name (hc)
be_shell_alive() { if [ $BE = hc ]; then [ "$(be_status $1)" != gone ]; else herdr pane get $1 >/dev/null 2>&1; fi; }
be_shell_run() { if [ $BE = hc ]; then hc send --json $1 "$2" >/dev/null; else herdr pane run $1 "$2" >/dev/null; fi; }

# be_close <pane id | terminal>: close it and end its program
be_close() { if [ $BE = hc ]; then hc kill $1 >/dev/null 2>&1; hc rm $1 >/dev/null 2>&1; else herdr pane close $1 >/dev/null 2>&1; fi; }

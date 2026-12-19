#!/usr/bin/env python3
# usage: [R=<run dir>] grid.py <tab-label> [--new]
# Re-tiles every pane of tab <tab-label> in $HERDR_WORKSPACE_ID into an even grid: max 3 per row, oldest pane first.
# --new first adds an empty shell pane (creates the tab in $R if it is missing) and prints its id for launch.sh.
# herdr has no re-tile command: panes are parked in a temp tab and moved back. Agents keep running.
# Herdr app (FLEET_BACKEND=hc): no panes to prepare. --new prints the placeholder `app`; without it nothing happens.
import fcntl, json, math, os, shlex, subprocess, sys, tempfile

label, new = sys.argv[1], "--new" in sys.argv[2:]
"R" in os.environ and os.environ.update(R=os.path.abspath(os.environ["R"]))  # herdr --cwd needs an absolute path
# this agent's own herdr session, pinned in $R/herdr.env: inherited HERDR_* can point to another session
env = subprocess.run([os.path.join(os.path.dirname(os.path.abspath(__file__)), "session.py")], capture_output=True, text=True)
sys.stderr.write(env.stderr)
env.returncode == 0 or sys.exit(env.returncode)
# parse like the shell scripts' eval: a hand-written pin may have several export lines, quotes or comments
os.environ.update(kv.split("=", 1) for kv in shlex.split(env.stdout, comments=True) if "=" in kv)
if os.environ.get("FLEET_BACKEND") == "hc":  # Herdr app: launch.sh gives each agent its own tab, so there is nothing to tile
    new and print("app")  # a placeholder for launch.sh's <pane> argument
    sys.exit()
ws, cwd = os.environ["HERDR_WORKSPACE_ID"], os.environ.get("R", os.getcwd())
lock = open(os.path.join(tempfile.gettempdir(), f"herdr-fleet-grid-{ws}-{label}.lock"), "w")
fcntl.flock(lock, fcntl.LOCK_EX)  # several watchers may close panes at once
h = lambda *a: json.loads(subprocess.check_output(["herdr", *a]))["result"]

tab = next((t["tab_id"] for t in h("tab", "list")["tabs"] if t.get("workspace_id") == ws and t.get("label") == label), None)
if tab is None:
    if new:
        print(h("tab", "create", "--workspace", ws, "--label", label, "--cwd", cwd, "--no-focus")["root_pane"]["pane_id"])
    sys.exit()
mine = [p for p in h("pane", "list")["panes"] if p.get("tab_id") == tab]
first = mine[0]["pane_id"]
if new:
    if len(mine) >= 10: sys.exit(f"tab {label} already has 10 panes: use another tab label")
    print(h("pane", "split", first, "--direction", "down", "--cwd", cwd, "--no-focus")["pane"]["pane_id"])
    mine = [p for p in h("pane", "list")["panes"] if p.get("tab_id") == tab]
ids = [p["pane_id"] for p in sorted(mine, key=lambda p: p["terminal_id"])]  # terminal ids grow with creation time
rows = math.ceil(len(ids) / 3)
grid, i = [], 0
for r in range(rows):
    n = len(ids) // rows + (r < len(ids) % rows)
    grid.append(ids[i:i + n]); i += n

if len(ids) > 1:  # ids[0] stays and fills the tab; the rest go back around it
    tmp = h("pane", "move", ids[1], "--new-tab", "--label", "grid-tmp", "--no-focus")["move_result"]["created_tab"]["tab_id"]
    for p in ids[2:]:
        h("pane", "move", p, "--tab", tmp, "--split", "right", "--target-pane", ids[1], "--no-focus")
put = lambda p, t, d, q: h("pane", "move", p, "--tab", tab, "--target-pane", t, "--split", d, "--ratio", str(q), "--no-focus")
for r in range(1, rows):  # --ratio is the share the target keeps: equal heights
    put(grid[r][0], grid[r - 1][0], "down", 1 / (rows - r + 1))
for row in grid:  # then equal widths inside each row
    for c in range(1, len(row)):
        put(row[c], row[c - 1], "right", 1 / (len(row) - c + 1))

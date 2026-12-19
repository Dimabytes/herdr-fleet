#!/bin/zsh
# usage: tests/test_completion.sh [herdr|hc]     no argument: both
# Task completion end to end, with no models and no Herdr: a fake `herdr` (Herdr TUI) or a fake `hc` (Herdr app) on PATH
# plays the agents, and the test writes reports and runs the exact finish.sh line from each prompt.
# One PASS/FAIL line per check.
set -u
[ $# -eq 0 ] && { $0 herdr; a=$?; $0 hc; b=$?; exit $((a || b)); }
BACKEND=$1; echo "== backend: $BACKEND"
S=${0:A:h}/../skills/herdr-fleet/scripts
TMP=$(mktemp -d); trap 'rm -rf $TMP' EXIT
export FAKE=$TMP/fake R=$TMP/run PATH=$TMP/bin:$PATH IDLE_S=2 POLL_S=0.2 PROMPT_SETTLE_S=0 SEND_WAIT_S=1
unset FLEET_BACKEND HERDR_ENV HC_TERMINAL_ID  # the pin decides, not the terminal this test runs in
mkdir -p $FAKE $TMP/bin $R/reports
cat > $TMP/bin/herdr <<'EOF'
#!/bin/zsh
# fake herdr: an agent exists while $FAKE/<name>.status exists; a pane while $FAKE/pane-<id> exists
case "$1 $2" in
  "agent get") [ -f $FAKE/$3.status ] || exit 1; printf '{"result":{"agent":{"agent_status":"%s"}}}\n' "$(cat $FAKE/$3.status)";;
  "agent wait") sleep 0.1;;
  "agent read") cat $FAKE/$3.screen 2>/dev/null;;
  "agent prompt") [ -f $FAKE/$3.hang ] && sleep 3; print -r -- "$4" >> $FAKE/$3.prompts; [ ! -f $FAKE/$3.stall ];;
  "agent send-keys") print -r -- "${@:4}" >> $FAKE/$3.keys; [ -f $FAKE/$3.stuck ] || rm -f $FAKE/$3.screen;;
  "notification show") ;;
  "pane get") [ -f "$FAKE/pane-$3" ];;
  "pane run") print -r -- "$4" >> "$FAKE/pane-$3.runs";;
  *) echo "fake herdr: unhandled: $*" >&2; exit 1;;
esac
EOF
cat > $TMP/bin/hc <<'EOF'
#!/bin/zsh
# fake hc: an agent is a live terminal while $FAKE/<name>.status exists; a plain shell terminal while $FAKE/pane-<name> exists
case $1 in
  get) if [ -f $FAKE/$2.status ]; then printf '{"state":"live","status":{"app":"x","state":"%s"}}\n' "$(cat $FAKE/$2.status)"
       elif [ -f "$FAKE/pane-$2" ]; then echo '{"state":"live","status":null}'; else exit 3; fi;;
  wait) sleep 0.1;;
  read) cat $FAKE/$2.screen 2>/dev/null;;
  send) # send --json <name> <text>
    if [ -f "$FAKE/pane-$3" ]; then print -r -- "$4" >> "$FAKE/pane-$3.runs"; echo '{"started":null}'; exit 0; fi
    [ -f $FAKE/$3.hang ] && sleep 3; print -r -- "$4" >> $FAKE/$3.prompts
    if [ -f $FAKE/$3.stall ]; then echo '{"started":false}'; else echo '{"started":true}'; fi;;
  keys) print -r -- "${@:3}" >> $FAKE/$2.keys; [ -f $FAKE/$2.stuck ] || rm -f $FAKE/$2.screen;;
  *) echo "fake hc: unhandled: $*" >&2; exit 1;;
esac
EOF
chmod +x $TMP/bin/herdr $TMP/bin/hc
if [ $BACKEND = hc ]; then echo 'export FLEET_BACKEND=hc' > $R/herdr.env
else echo 'export HERDR_SOCKET_PATH=/dev/null HERDR_WORKSPACE_ID=w1 HERDR_TAB_ID=w1:t1 HERDR_PANE_ID=w1:p0' > $R/herdr.env; fi

passed=0; failed=0
ok() { echo "PASS $1"; passed=$((passed+1)); }
bad() { echo "FAIL $1: $2"; failed=$((failed+1)); }
starts() { [[ $3 == $2* ]] && ok $1 || bad $1 "want '$2...', got '$3'"; }   # starts <check> <prefix> <output>
has() { grep -qF -- "$2" <<< "$3" && ok $1 || bad $1 "no '$2' in output"; }   # has <check> <text> <output>
agent() { mkdir -p $R/work/$1; echo ${2:-idle} > $FAKE/$1.status; }          # agent <name> [status]
send() { $S/prompt.sh "$@" >/dev/null; }
work() { echo "# report $1 #$2" > $(cat $R/work/$1/report-$2); }               # the agent writes its report
finish() { eval "$(grep '/finish.sh ' $R/work/$1/prompt-$2.txt)" >/dev/null; } # the exact line from the prompt
watch() { $S/watch.sh "$@"; }

echo "-- finished before the watcher started"
agent a1; send a1 "task one"; work a1 1; finish a1 1
starts done-before-watcher "DONE a1 #1" "$(watch a1 1 5)"

echo "-- watcher restarted while the agent works"
agent a2 working; send a2 "task"
starts keeps-waiting-while-working "TIMEOUT a2 #1" "$(watch a2 1 1)"
watch a2 1 20 > $TMP/w2 & p=$!
sleep 0.5; work a2 1; finish a2 1; wait $p
starts restarted-watcher-sees-finish "DONE a2 #1" "$(cat $TMP/w2)"

echo "-- #2 queued, then #1 finishes"
agent a3 working; send a3 "first"; send a3 "second, queued while the first runs"
watch a3 1 20 > $TMP/w31 & p1=$!
watch a3 2 3 > $TMP/w32 & p2=$!
sleep 0.5; work a3 1; finish a3 1; wait $p1
starts first-done-while-second-queued "DONE a3 #1" "$(cat $TMP/w31)"
wait $p2
starts second-still-open "TIMEOUT a3 #2" "$(cat $TMP/w32)"
work a3 2; finish a3 2
starts second-done-later "DONE a3 #2" "$(watch a3 2 5)"
c=$(R=$R $S/collect.sh)
has collect-first-final "| a3 | 1 | FINAL |" "$c"
has collect-second-final "| a3 | 2 | FINAL |" "$c"
[[ $(cat $R/work/a3/report-1) != $(cat $R/work/a3/report-2) ]] && ok own-report-per-task || bad own-report-per-task "same path"

echo "-- a late finish of #1 after #2 was sent"
agent a4 working; send a4 "one"; work a4 1; finish a4 1
send a4 "two"; finish a4 1
starts late-finish-does-not-close-next "TIMEOUT a4 #2" "$(watch a4 2 1)"
starts default-watches-latest "TIMEOUT a4 #2" "$(watch a4 '' 1)"

echo "-- report written, finish never run"
agent a5; send a5 "task"; work a5 1
starts no-finish-is-not-done "IDLE a5 #1" "$(watch a5 1 10)"
echo "busy: 1 command still running" > $FAKE/a5.screen
starts busy-marker-holds-idle "TIMEOUT a5 #1" "$(IDLE_S=0 watch a5 1 1)"
rm $FAKE/a5.screen

echo "-- finished, then the pane closed"
agent a6; send a6 "task"; work a6 1; finish a6 1; rm $FAKE/a6.status
starts done-survives-closed-pane "DONE a6 #1" "$(watch a6 1 5)"
agent a6b; send a6b "task"; rm $FAKE/a6b.status
starts gone-without-finish "GONE a6b #1" "$(watch a6b 1 5)"

echo "-- finish.sh refuses a missing report and a wrong number"
agent a7; send a7 "task"
finish a7 1 2>/dev/null; code=$?
[ $code = 1 ] && [ ! -f $R/work/a7/done-1 ] && ok finish-refuses-missing-report || bad finish-refuses-missing-report "exit $code"
$S/finish.sh $R a7 9 2>/dev/null; code=$?
[ $code = 2 ] && ok finish-refuses-unknown-task || bad finish-refuses-unknown-task "exit $code"
work a7 1; mkdir $R/work/a7/.done-1.tmp  # a directory in the way: the marker write fails
o=$(finish a7 1 2>&1); code=$?
[ $code = 1 ] && [ ! -f $R/work/a7/done-1 ] && [[ $o != *"done:"* ]] && ok finish-fails-on-write-error || bad finish-fails-on-write-error "exit $code: $o"
rmdir $R/work/a7/.done-1.tmp; rm $(cat $R/work/a7/report-1)

echo "-- --raw nudges the current task, --slug names the report"
agent a8; send a8 "task"; $S/prompt.sh a8 --raw "continue" >/dev/null
[ "$(cat $R/work/a8/run)" = 1 ] && ok raw-takes-no-number || bad raw-takes-no-number "run=$(cat $R/work/a8/run)"
[ "$(tail -1 $FAKE/a8.prompts)" = continue ] && ok raw-sends-text-as-is || bad raw-sends-text-as-is "$(tail -1 $FAKE/a8.prompts)"
send a8 --slug rule-data "task two"
[ "$(cat $R/work/a8/report-2)" = $R/reports/a8-2-rule-data.md ] && ok slug-in-report-name || bad slug-in-report-name "$(cat $R/work/a8/report-2)"

echo "-- a queued prompt is flushed with the key of its CLI"
agent q1 working; echo " ┌─ follow-ups ─────────┐" > $FAKE/q1.screen
o=$($S/prompt.sh q1 "task" 2>&1)
[ "$(cat $FAKE/q1.keys)" = enter ] && [[ $o != *QUEUED* ]] && ok cursor-queue-gets-enter || bad cursor-queue-gets-enter "keys=$(cat $FAKE/q1.keys 2>&1) out=$o"
agent q2 working; echo "  ⎿  Queued · ctrl+enter to send now" > $FAKE/q2.screen
send q2 "task"
[ "$(cat $FAKE/q2.keys)" = "ctrl+x ctrl+s" ] && ok claude-queue-gets-send-now || bad claude-queue-gets-send-now "keys=$(cat $FAKE/q2.keys 2>&1)"
agent q3; touch $FAKE/q3.stall; echo " │ enter steer · ↑ select/edit · esc cancel │" > $FAKE/q3.screen
$S/prompt.sh q3 "task" >/dev/null 2>&1; code=$?
[ $code = 0 ] && [ "$(grep -c 'Task #1' $FAKE/q3.prompts)" = 1 ] && [ "$(cat $FAKE/q3.keys)" = enter ] && ok queued-on-idle-agent-is-not-resent || bad queued-on-idle-agent-is-not-resent "exit $code, sent $(grep -c 'Task #1' $FAKE/q3.prompts)x"
agent q4 working; touch $FAKE/q4.stuck; echo "Press Enter to send queued messages now" > $FAKE/q4.screen
o=$($S/prompt.sh q4 "task" 2>&1)
[[ $o == *"QUEUED q4"* ]] && [ "$(wc -l < $FAKE/q4.keys | tr -d ' ')" = 4 ] && ok stuck-queue-is-reported || bad stuck-queue-is-reported "tries=$(wc -l < $FAKE/q4.keys) out=$o"
agent q5 working; echo "the agent wrote about follow-ups in its answer" > $FAKE/q5.screen; send q5 "task"
[ ! -f $FAKE/q5.keys ] && ok no-marker-no-keys || bad no-marker-no-keys "keys=$(cat $FAKE/q5.keys)"

echo "-- a killed sender leaves no stuck lock"
agent k1; touch $FAKE/k1.hang
$S/prompt.sh k1 "one" >/dev/null 2>&1 & p=$!
sleep 1; kill -9 $p; rm $FAKE/k1.hang
$S/prompt.sh k1 "two" >/dev/null 2>&1 & p=$!
for i in {1..25}; do kill -0 $p 2>/dev/null || break; sleep 0.2; done
if kill -0 $p 2>/dev/null; then kill $p; bad killed-sender-frees-lock "second sender stuck"
else wait $p; [ "$(cat $R/work/k1/run)" = 2 ] && ok killed-sender-frees-lock || bad killed-sender-frees-lock "run=$(cat $R/work/k1/run)"; fi

echo "-- command-code keeps its exit code"
mkdir -p $R/work/cc; echo command-code > $R/work/cc/kind; echo w1:p9 > $R/work/cc/pane; : > $R/work/cc/args; touch $FAKE/pane-w1:p9
send cc "task"; echo 0 > $R/work/cc/exit-1
starts cc-exit0-without-finish "EXITED cc #1 0-nofinish" "$(watch cc 1 5)"
send cc "task"; work cc 2; finish cc 2
starts cc-finish-before-exit-is-pending "TIMEOUT cc #2" "$(watch cc 2 1)"
echo 0 > $R/work/cc/exit-2
starts cc-exit0-with-finish "DONE cc #2" "$(watch cc 2 5)"
send cc "task"; work cc 3; finish cc 3; echo 3 > $R/work/cc/exit-3
starts cc-nonzero-exit "EXITED cc #3 3" "$(watch cc 3 5)"
$S/prompt.sh cc --raw "x" 2>/dev/null; code=$?
[ $code = 2 ] && ok cc-refuses-raw || bad cc-refuses-raw "exit $code"

echo "-- collect.sh: same states, the gate fails while a task is open"
echo "# old" > $R/reports/legacy.md
c=$(R=$R $S/collect.sh); code=$?
has collect-wip "| a5 | 1 | WIP |" "$c"
has collect-missing "| a7 | 1 | missing |" "$c"
has collect-cc-exited "| cc | 3 | EXITED 3 |" "$c"
has collect-untracked "| - | - | untracked | 6 | legacy.md |" "$c"
[ $code = 1 ] && ok collect-gate-fails-while-open || bad collect-gate-fails-while-open "exit $code"

echo "-- the gate counts every task; --replaces closes one explicitly (fresh run dir)"
R=$TMP/run2; mkdir -p $R/reports; cp $TMP/run/herdr.env $R/
agent g1 working; send g1 "one"; send g1 "two"; work g1 2; finish g1 2
R=$R $S/collect.sh >/dev/null; code=$?
[ $code = 1 ] && ok older-open-task-blocks-gate || bad older-open-task-blocks-gate "exit $code"
$S/prompt.sh g1 --replaces g1:7 "x" 2>/dev/null; code=$?
[ $code = 2 ] && [ "$(cat $R/work/g1/run)" = 2 ] && ok replaces-refuses-unknown-task || bad replaces-refuses-unknown-task "exit $code"
agent g2; send g2 --replaces g1:1 "continue task #1 of g1"
starts replaced-watcher-exits "REPLACED g1 #1 by g2#1" "$(watch g1 1 5)"
R=$R $S/collect.sh >/dev/null; code=$?
[ $code = 1 ] && ok open-replacement-keeps-gate || bad open-replacement-keeps-gate "exit $code"
work g2 1; finish g2 1
c=$(R=$R $S/collect.sh); code=$?
[ $code = 0 ] && ok done-replacement-opens-gate || bad done-replacement-opens-gate "exit $code"
has replaced-row-keeps-history "| g1 | 1 | replaced by g2#1 |" "$c"

echo "-- session.py picks the Herdr it runs in"
pick() { env -u R "$@" $S/session.py 2>/dev/null; }  # no R: nothing is pinned
[ "$(pick HC_TERMINAL_ID=t1)" = "export FLEET_BACKEND=hc" ] && ok app-terminal-picks-hc || bad app-terminal-picks-hc "$(pick HC_TERMINAL_ID=t1)"
[ "$(pick HERDR_ENV=1 HC_TERMINAL_ID=t1)" != "export FLEET_BACKEND=hc" ] && ok herdr-pane-in-app-picks-herdr || bad herdr-pane-in-app-picks-herdr "picked hc"
[ "$(pick HERDR_ENV=1 FLEET_BACKEND=hc)" = "export FLEET_BACKEND=hc" ] && ok env-forces-backend || bad env-forces-backend "$(pick HERDR_ENV=1 FLEET_BACKEND=hc)"

echo "$passed passed, $failed failed"
[ $failed = 0 ]

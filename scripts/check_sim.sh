#!/bin/sh
# check_sim.sh NAME COMMAND... - run a simulation and turn its output into an
# exit code. Fails if the command fails, prints FAIL/ERROR/TIMEOUT, or never
# prints PASS.
name=$1; shift
log=build/test_$name.log
mkdir -p build
if ! "$@" >"$log" 2>&1; then
    why="command failed"
elif grep -qE 'FAIL|ERROR|TIMEOUT' "$log"; then
    why="failure reported"
elif ! grep -q 'PASS' "$log"; then
    why="no PASS line"
else
    echo "ok    $name"
    exit 0
fi
echo "FAIL  $name ($why), see $log"
tail -20 "$log"
exit 1

#!/bin/sh
# run_vectors.sh SIMULATION FILE - run one part of the public vectors.
# ML-KEM records have 994 lines. The other benches ignore the case count.
lines=$(wc -l <"$2")
if "$1" "+vectors=$2" "+cases=$((lines / 994))" >"$2.log" 2>&1 && grep PASS "$2.log"; then
    exit 0
fi
tail -5 "$2.log"
exit 1

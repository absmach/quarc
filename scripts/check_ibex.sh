#!/bin/sh
# check_ibex.sh - fail unless every build uses the official Ibex release as is.
# --built also checks that a fresh build directory holds no other Ibex.
set -eu
release=38c070939183cc10940b66c8e9e04eeca6b65470 # v2.1.0
fail() { echo "FAIL: $*" >&2; exit 1; }

[ "$(git rev-parse :ibex)" = "$release" ] || fail "the recorded submodule is not Ibex v2.1.0"
[ "$(git -C ibex rev-parse --show-toplevel)" = "$(pwd -P)/ibex" ] || fail "run: git submodule update --init"
[ "$(git -C ibex rev-parse HEAD)" = "$release" ] || fail "the ibex checkout is not v2.1.0"
[ -z "$(git -C ibex status --porcelain --ignored)" ] || fail "the ibex checkout has local changes"

copies=$(git grep -lE '^[[:space:]]*(module|package)[[:space:]]+ibex_' || true)
[ -z "$copies" ] || fail "Ibex source outside the submodule: $copies"
changes=$(git grep -lE '^(---|[+]{3}) .*ibex_' || true)
[ -z "$changes" ] || fail "patch against Ibex: $changes"
if [ "${1:-}" = --built ]; then
    for f in $(grep -rlE --include='*.v' --include='*.sv' '^[[:space:]]*module[[:space:]]+ibex_' build); do
        cmp -s "$f" build/ibex.v || fail "$f is not the stock Ibex in build/ibex.v"
    done
fi
echo "ok    stock Ibex v2.1.0"

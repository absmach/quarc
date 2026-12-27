#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Standalone OpenRAM checks, independent of the ORFS standard-cell deck.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/rot_sram_tools.sh
export PDK_ROOT=$PWD/build/rot-sram-tools
export PATH="$PDK_ROOT/install/bin:$PATH"
export TOP=sky130_sram_2kbyte_1rw1r_32x512_8
work=$PWD/build/asic-rot-sram32
export GDS=$work/views/$TOP.gds
src=$PWD
export CHECK=$1
case $CHECK in
    drc|lvs) ;;
    *) exit 2 ;;
esac
out=$work/magic-$CHECK
mkdir -p "$out"
# Keep each comparison separate so interrupted runs cannot supply stale results.
run=$(mktemp -d "$out/run.XXXXXXXX")
echo "Verification logs in $run"
cd "$run"
magic -dnull -noconsole -rcfile "$PDK_ROOT/sky130A/libs.tech/magic/sky130A.magicrc" \
    <"$src/asic/rot/sram_magic.tcl" >magic.log 2>&1 || { tail -12 magic.log; exit 1; }
if [[ $CHECK == drc ]]; then
    tail -4 magic.log
    grep -qx 'DRC counts: 0' magic.log
else
    test -s layout.spice || { tail -12 magic.log; exit 1; }
    netgen -batch lvs "layout.spice $TOP" "$work/views/$TOP.lvs.sp $TOP" \
        "$PDK_ROOT/sky130A/libs.tech/netgen/setup.tcl" lvs.log -json >netgen.log 2>&1 ||
        { tail -12 netgen.log; exit 1; }
    python3 "$src/scripts/check_sram_netgen.py" lvs.log "$TOP"
fi

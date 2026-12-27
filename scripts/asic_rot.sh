#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
cd "$(dirname "$0")/.."
image=openroad/orfs@sha256:0f0315246fa640e7d2d68e0bb71e6b012e26dfe820889e035f6543870bae0dbe
work=build/asic-rot
config=config.mk
top=quarc_rot_v1
bench=tb_quarc_rot
case ${1:-} in
    managed|synth-managed|sta-managed)
        work=build/asic-rot-managed
        config=managed.mk
        top=quarc_rot_managed
        bench=tb_rot_managed ;;
    mc|sta-mc) work=build/asic-rot-mc; config=multicorner.mk ;;
    render)
        docker run --rm --cpus=1 --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
            -v "$PWD/build/asic-rot-mc/results:/src/build/asic-rot-mc/results:ro" \
            -v "$PWD/build/asic-rot-managed/results:/src/build/asic-rot-managed/results:ro" \
            -v "$PWD/scripts/render_rot.py:/src/render_rot.py:ro" \
            -v "$PWD/docs/assets:/src/docs/assets" -w /src "$image" \
            /opt/orfs-python/bin/python3 render_rot.py
        exit 0 ;;
    check|synth|sta|"") ;;
    *) echo "usage: $0 [synth|check|mc|sta|sta-mc|managed|synth-managed|sta-managed|render]" >&2; exit 2 ;;
esac
mkdir -p "$work"
run_orfs() {
    docker run --rm --cpus=1 --network none --user "$(id -u):$(id -g)" \
        -e CONFIG="$config" -e ROT_TOP="$top" -e OMP_NUM_THREADS=1 -e OMP_WAIT_POLICY=PASSIVE -e HOME=/tmp \
        -v "$PWD/rtl:/src/rtl:ro" -v "$PWD/asic/rot:/src/asic/rot:ro" \
        -v "$PWD/$work:/work" "$image" bash -ec "$@"
}
run_flow() {
    run_orfs 'source env.sh; cd flow; make -j1 DESIGN_CONFIG=/src/asic/rot/$CONFIG WORK_HOME=/work NUM_CORES=1 "$@"' bash "$@"
}
base=sky130hd/$top/base
netlists=$work/results/$base
prepare_corners() {
    local url=https://raw.githubusercontent.com/fossi-foundation/skywater-pdk-libs-sky130_fd_sc_hd
    local rev=9cb2d7cb8ed4619094263614039a61b6b2d22a88
    mkdir -p "$work/corners"
    while read -r hash file; do
        if [[ ! -f "$work/corners/$file" ]]; then
            curl -fsSL --retry 2 --max-time 120 "$url/$rev/timing/$file" -o "$work/corners/$file.part"
            echo "$hash  $work/corners/$file.part" | sha256sum -c -
            mv "$work/corners/$file.part" "$work/corners/$file"
        fi
    done < asic/rot/corners.sha256
    (cd "$work/corners"; sha256sum -c /dev/stdin) < asic/rot/corners.sha256
}
replay_corners() {
    rm -f "$work/corners/summary.csv"
    run_orfs 'source env.sh
        while read -r hash file; do
            export CORNER=${file#*__}
            export CORNER=${CORNER%.lib}
            export LIBERTY=/work/corners/$file
            log=/work/corners/$CORNER.log
            openroad -no_init -threads 1 -exit /src/asic/rot/corners.tcl </dev/null >"$log" 2>&1 ||
                { tail -20 "$log"; exit 1; }
        done < /src/asic/rot/corners.sha256
        openroad -no_init -threads 1 -exit /src/asic/rot/scenes.tcl >/work/corners/scenes.log 2>&1 ||
            { tail -20 /work/corners/scenes.log; exit 1; }'
    python3 scripts/check_rot_corners.py "$work/corners"
}
case ${1:-} in
    mc|managed|synth-managed) prepare_corners ;;
    sta|sta-mc|sta-managed) prepare_corners; replay_corners; exit 0 ;;
esac
run_flow synth
python3 scripts/check_rot_state.py "$netlists/1_2_yosys.v"
run_orfs 'source env.sh; yosys -q -p "read_liberty -ignore_miss_func -ignore_miss_dir -ignore_miss_data_latch flow/platforms/sky130hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib; write_verilog -noattr /work/cells.v"'
python3 scripts/rot_reset_miter.py "$netlists/1_2_yosys.v" > "$work/reset.v"
run_orfs 'source env.sh; cd /work; yosys -ql reset.log -p "read_verilog cells.v reset.v; hierarchy -check -top reset_miter; proc; flatten; opt_clean; sat -seq 2 -prove-skip 1 -prove same 1 -verify"'
grep 'SAT proof finished' "$work/reset.log"
# Use concrete opposing power-up patterns for zero-delay gate replay.
for init in 0 1; do
    sed "s/^  reg IQ;$/  reg IQ = $init;/" "$work/cells.v" > "$work/replay.v"
    grep -q "reg IQ = $init;" "$work/replay.v"
    iverilog -g2012 -DROT_MAPPED -s "$bench" -o "$work/mapped.vvp" \
        "$work/replay.v" "$netlists/1_2_yosys.v" "tb/$bench.sv"
    vvp "$work/mapped.vvp" +trace="$work/mapped.csv"
    if [[ $top == quarc_rot_v1 ]]; then
        diff -u tb/vectors/rot-handoff.csv "$work/mapped.csv"
    fi
done
if [[ ${1:-} == synth || ${1:-} == synth-managed ]]; then exit 0; fi
run_flow finish
python3 scripts/check_rot_state.py "$netlists/6_final.v"
python3 scripts/check_rot_route.py "$work/logs/$base"
if [[ ${1:-} == mc || ${1:-} == managed ]]; then replay_corners; fi
if [[ ${1:-} == check || ${1:-} == mc || ${1:-} == managed ]]; then
    run_flow drc lvs
    test "$(cat "$work/reports/$base/6_drc_count.rpt")" = 0
    grep -F "Netlists match." "$work/logs/$base/6_lvs.log"
fi

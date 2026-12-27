#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
cd "$(dirname "$0")/.."
image=openroad/orfs@sha256:0f0315246fa640e7d2d68e0bb71e6b012e26dfe820889e035f6543870bae0dbe
work=build/asic-rot
config=config.mk
top=quarc_rot_v1
bench=tb_quarc_rot
extra_tb=()
sweep=0
if [[ ${1:-} == sweep-* ]]; then
    sweep=1
    case "$1" in
        sweep-mc|sweep-managed|sweep-nor|sweep-boot|sweep-counter) set -- "${1#sweep-}" ;;
        *) echo "Unsupported clock sweep: $1" >&2; exit 2 ;;
    esac
fi
case ${1:-} in
    audit-sram|macro-drc-sram|macro-lvs-sram|check-sram|metal-sram|drc-sram|lvs-sram|grt-sram|cts-sram|place-sram|synth-sram|test-sram)
        work=build/asic-rot-sram32
        config=sram.mk
        bench=tb_rot_combined
        extra_tb=(tb/rot_nor_device.sv "$work/model.v")
        top=quarc_rot_boot ;;
    boot|synth-boot|sta-boot)
        work=build/asic-rot-boot
        config=boot.mk
        top=quarc_rot_boot
        bench=tb_rot_combined
        extra_tb=(tb/rot_nor_device.sv) ;;
    counter|synth-counter|sta-counter)
        work=build/asic-rot-counter
        config=counter.mk
        top=quarc_policy_counter
        bench=tb_policy_fram
        extra_tb=(-DPOLICY_COUNTER -f rtl/rot/quarc_rot_managed.f) ;;
    nor|synth-nor|sta-nor)
        work=build/asic-rot-nor
        config=nor.mk
        top=quarc_rot_nor_storage
        bench=tb_rot_nor
        extra_tb=(tb/rot_nor_device.sv) ;;
    managed|synth-managed|sta-managed)
        work=build/asic-rot-managed
        config=managed.mk
        top=quarc_rot_managed
        bench=tb_rot_managed ;;
    mc|sta-mc) work=build/asic-rot-mc; config=multicorner.mk ;;
    render-counter|render-sram)
        profile=counter
        if [[ $1 == render-sram ]]; then profile=sram32; fi
        docker run --rm --cpus=1 --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
            -v "$PWD/build/asic-rot-$profile/results:/src/build/asic-rot-$profile/results:ro" \
            -v "$PWD/scripts/render_rot.py:/src/render_rot.py:ro" \
            -v "$PWD/docs/assets:/src/docs/assets" -w /src "$image" \
            /opt/orfs-python/bin/python3 render_rot.py "--${1#render-}"
        exit 0 ;;
    render)
        docker run --rm --cpus=1 --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
            -v "$PWD/build/asic-rot-mc/results:/src/build/asic-rot-mc/results:ro" \
            -v "$PWD/build/asic-rot-managed/results:/src/build/asic-rot-managed/results:ro" \
            -v "$PWD/build/asic-rot-nor/results:/src/build/asic-rot-nor/results:ro" \
            -v "$PWD/build/asic-rot-boot/results:/src/build/asic-rot-boot/results:ro" \
            -v "$PWD/scripts/render_rot.py:/src/render_rot.py:ro" \
            -v "$PWD/docs/assets:/src/docs/assets" -w /src "$image" \
            /opt/orfs-python/bin/python3 render_rot.py
        exit 0 ;;
    check|synth|sta|"") ;;
    *) echo "usage: $0 [synth|check|mc|sta|sta-mc|managed|synth-managed|sta-managed|counter|synth-counter|sta-counter|nor|synth-nor|sta-nor|boot|synth-boot|sta-boot|audit-sram|macro-drc-sram|macro-lvs-sram|check-sram|metal-sram|drc-sram|lvs-sram|grt-sram|cts-sram|place-sram|synth-sram|test-sram|render-sram|render-counter|render]" >&2; exit 2 ;;
esac
mkdir -p "$work"
if [[ $config == sram.mk ]]; then
    name=sky130_sram_2kbyte_1rw1r_32x512_8
    rev=965df150c754fe2b3f93a0bd1f9883eb114279b2
    mkdir -p "$work/views"
    while read -r hash file; do
        dest=$work/views/$file
        if ! echo "$hash  $dest" | sha256sum --status -c - 2>/dev/null; then
            curl -fsSL --retry 3 "https://raw.githubusercontent.com/VLSIDA/sky130_sram_macros/$rev/$name/$file" -o "$dest.tmp"
            echo "$hash  $dest.tmp" | sha256sum -c -
            mv "$dest.tmp" "$dest"
        fi
    done < asic/rot/sram.sha256
fi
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
if ((sweep)); then
    prepare_corners
    run_orfs 'source env.sh
        mkdir -p /work/sweep
        for mhz in 25 32 40 50; do
            export SWEEP_MHZ=$mhz
            log=/work/sweep/$mhz.log
            openroad -no_init -threads 1 -exit /src/asic/rot/scenes.tcl </dev/null >"$log" 2>&1 ||
                { tail -20 "$log"; exit 1; }
            if grep -E "^(\[?(ERROR|WARNING)|Warning:)" "$log"; then exit 1; fi
            echo "$ROT_TOP $mhz MHz"
            grep "^worst slack" "$log"
        done'
    exit 0
fi
case ${1:-} in
    audit-sram|macro-drc-sram|macro-lvs-sram|check-sram|metal-sram|drc-sram|lvs-sram|grt-sram|cts-sram|place-sram)
        run_orfs "python3 /src/asic/rot/check_sram.py /work/views/$name"
        if [[ $1 == macro-drc-sram || $1 == macro-lvs-sram ]]; then
            action=${1#macro-}
            scripts/rot_sram_verify.sh "${action%-sram}"
        elif [[ $1 == metal-sram ]]; then
            run_orfs 'source env.sh; openroad -no_init -threads 1 -exit /src/asic/rot/metal_pins.tcl </dev/null
                python3 /src/asic/rot/check_metal.py /work --sram'
        elif [[ $1 == drc-sram ]]; then
            run_flow finish
            run_orfs 'source env.sh; cd flow
                python3 util/klayout_drc.py --deck=platforms/sky130hd/drc/sky130hd_drc.py \
                    --in-gds=/work/views/$1.gds --report-file=/work/macro.lyrdb
                python3 util/klayout_drc.py --deck=platforms/sky130hd/drc/sky130hd_drc.py \
                    --in-gds=/work/results/$2/6_final.gds --report-file=/work/merged.lyrdb' bash "$name" "$base"
            python3 scripts/compare_rot_drc.py "$work/macro.lyrdb" "$work/merged.lyrdb"
        elif [[ $1 == lvs-sram ]]; then
            run_orfs "python3 /src/asic/rot/check_sram_lvs.py /work/views/$name.lvs.sp"
            run_flow lvs
            grep -F "Netlists match." "$work/logs/$base/6_lvs.log"
        elif [[ $1 == check-sram ]]; then
            run_flow finish
            python3 scripts/check_rot_state.py "$netlists/6_final.v"
            test "$(grep -c "^[[:space:]]*$name " "$netlists/6_final.v")" = 1
            run_orfs 'source env.sh; export STAGE=finish; openroad -no_init -threads 1 -exit /src/asic/rot/sram_check.tcl </dev/null'
            status=0
            grep -F "No difference was found." "$work/logs/$base/6_final_lec.log" || status=1
            python3 scripts/check_rot_route.py "$work/logs/$base" --sram || status=1
            for check in metal-sram drc-sram lvs-sram; do
                "$0" "$check" || status=1
            done
            exit "$status"
        elif [[ $1 != audit-sram ]]; then
            run_flow "${1%-sram}"
            if [[ $1 == cts-sram ]]; then
                python3 scripts/check_rot_stage.py "$work/logs/$base/4_1_cts.json"
            elif [[ $1 == grt-sram ]]; then
                python3 scripts/check_rot_stage.py "$work/logs/$base/5_1_grt.json"
            fi
            run_orfs 'source env.sh; export STAGE=$1; openroad -no_init -threads 1 -exit /src/asic/rot/sram_check.tcl </dev/null' bash "${1%-sram}"
        fi
        exit 0 ;;
    test-sram|synth-sram)
        cp "$work/views/$name.v" "$work/model.v"
        # Icarus requires the memory declaration before OpenRAM's diagnostic reads.
        python3 - "$work/model.v" <<'PYTHON'
from pathlib import Path
import sys
model = Path(sys.argv[1])
lines = model.read_text().splitlines()
decl, = [line for line in lines if "mem [0:RAM_DEPTH-1]" in line]
lines.remove(decl)
lines.insert(lines.index("  // All inputs are registers"), decl)
model.write_text("\n".join(lines) + "\n")
PYTHON
        ;;
esac
case ${1:-} in
    test-sram)
        for bench in tb_rot_image tb_rot_combined; do
            iverilog -g2012 -DQUARC_ROT_STAGING_MACRO -s "$bench" -o "$work/$bench.vvp" \
                -f rtl/rot/quarc_rot_boot.f asic/rot/sky130_staging.sv "$work/model.v" \
                tb/rot_nor_device.sv "tb/$bench.sv"
            vvp "$work/$bench.vvp" > "$work/$bench.log" ||
                { tail -8 "$work/$bench.log"; exit 1; }
            grep '^PASS:' "$work/$bench.log"
        done
        exit 0 ;;
    mc|counter|synth-counter|managed|synth-managed|nor|synth-nor|boot|synth-boot) prepare_corners ;;
    sta|sta-mc|sta-counter|sta-managed|sta-nor|sta-boot) prepare_corners; replay_corners; exit 0 ;;
esac
run_flow synth
if [[ $top != quarc_rot_nor_storage && $top != quarc_policy_counter ]]; then
    python3 scripts/check_rot_state.py "$netlists/1_2_yosys.v"
fi
run_orfs 'source env.sh; yosys -q -p "read_liberty -ignore_miss_func -ignore_miss_dir -ignore_miss_data_latch flow/platforms/sky130hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib; write_verilog -noattr /work/cells.v"'
if [[ $config == sram.mk ]]; then
    test "$(grep -c "^[[:space:]]*$name " "$netlists/1_2_yosys.v")" = 1
else
    python3 scripts/rot_reset_miter.py "$netlists/1_2_yosys.v" > "$work/reset.v"
    run_orfs 'source env.sh; cd /work; yosys -ql reset.log -p "read_verilog cells.v reset.v; hierarchy -check -top reset_miter; proc; flatten; opt_clean; sat -seq 2 -prove-skip 1 -prove same 1 -verify"'
    grep 'SAT proof finished' "$work/reset.log"
fi
# Use concrete opposing power-up patterns for zero-delay gate replay.
for init in 0 1; do
    sed "s/^  reg IQ;$/  reg IQ = $init;/" "$work/cells.v" > "$work/replay.v"
    grep -q "reg IQ = $init;" "$work/replay.v"
    iverilog -g2012 -DROT_MAPPED -s "$bench" -o "$work/mapped.vvp" \
        "$work/replay.v" "$netlists/1_2_yosys.v" "${extra_tb[@]}" "tb/$bench.sv"
    vvp "$work/mapped.vvp" +trace="$work/mapped.csv"
    if [[ $top == quarc_rot_v1 ]]; then
        diff -u tb/vectors/rot-handoff.csv "$work/mapped.csv"
    fi
done
if [[ ${1:-} == synth || ${1:-} == synth-counter || ${1:-} == synth-managed || ${1:-} == synth-nor || ${1:-} == synth-boot || ${1:-} == synth-sram ]]; then exit 0; fi
run_flow finish
if [[ $top == quarc_policy_counter ]]; then
    grep -F "No difference was found." "$work/logs/$base/6_final_lec.log"
fi
if [[ $top != quarc_rot_nor_storage && $top != quarc_policy_counter ]]; then
    python3 scripts/check_rot_state.py "$netlists/6_final.v"
fi
python3 scripts/check_rot_route.py "$work/logs/$base"
if [[ ${1:-} == mc || ${1:-} == counter || ${1:-} == managed || ${1:-} == nor || ${1:-} == boot ]]; then replay_corners; fi
if [[ ${1:-} == check || ${1:-} == mc || ${1:-} == counter || ${1:-} == managed || ${1:-} == nor || ${1:-} == boot ]]; then
    run_flow drc lvs
    test "$(cat "$work/reports/$base/6_drc_count.rpt")" = 0
    grep -F "Netlists match." "$work/logs/$base/6_lvs.log"
fi

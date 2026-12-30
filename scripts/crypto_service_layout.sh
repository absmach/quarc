#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Physical evaluation of the complete APB service, separate from the channel.
set -euo pipefail
cd "$(dirname "$0")/.."
image=openroad/orfs@sha256:0f0315246fa640e7d2d68e0bb71e6b012e26dfe820889e035f6543870bae0dbe
work=build/asic-crypto/service
if (( $# == 0 )); then
    make -j1 -f asic/crypto/service.mk service
    set -- floorplan power audit place legalize cts hold route render
fi
run=(docker run --rm --cpus=2 --network none --user "$(id -u):$(id -g)"
    -e OMP_NUM_THREADS=2 -e HOME=/tmp -v "$PWD/$work:/work"
    -v "$PWD/build/asic-rot-sram32/views:/large:ro" -v "$PWD/build/se-ntt:/small:ro"
    -v "$PWD/asic/se:/src:ro" -v "$PWD/asic/crypto:/crypto:ro")
for stage in "$@"; do
    case "$stage" in
        floorplan) script=/crypto/service.tcl ;;
        audit) script=/crypto/audit.tcl ;;
        power|place|legalize|cts|hold|route) script=/src/$stage.tcl ;;
        render)
            name=sky130_sram_1kbyte_1rw1r_32x256_8
            rev=965df150c754fe2b3f93a0bd1f9883eb114279b2
            hash=f05100d51cca469d8832f6494680e30ee9df3e38baca0e086deda4fb2b8edf21
            file=build/se-ntt/$name.gds
            if [[ ! -f $file ]]; then
                curl -fsSL --retry 3 "https://raw.githubusercontent.com/VLSIDA/sky130_sram_macros/$rev/$name/$name.gds" -o "$file.tmp"
                echo "$hash  $file.tmp" | sha256sum -c -
                mv "$file.tmp" "$file"
            fi
            echo "$hash  $file" | sha256sum -c -
            "${run[@]}" -v "$PWD/scripts:/scripts:ro" -v "$PWD/docs/assets:/assets" "$image" bash /crypto/render.sh
            continue ;;
        *) echo "Unknown stage $stage" >&2; exit 2 ;;
    esac
    "${run[@]}" -e STAGE="$stage" "$image" bash -ec '
        source env.sh
        openroad -no_init -threads 2 -exit "$1" </dev/null' bash "$script" 2>&1 | tee "$work/$stage.log"
done

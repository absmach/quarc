#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
cd "$(dirname "$0")/.."
image=openroad/orfs@sha256:0f0315246fa640e7d2d68e0bb71e6b012e26dfe820889e035f6543870bae0dbe
stage=${1:-floorplan}
case "$stage" in floorplan|power|audit|place|legalize|cts|verify|hold|route|address_distance) ;; *) exit 2 ;; esac
case "${SE_LAYOUT:-base}" in
    base) work=build/se-area-sram ;;
    channels|drivers|edges)
        work=build/se-$SE_LAYOUT
        if [[ $stage == floorplan ]]; then
            mkdir -p "$work"
            cp build/se-area-sram/digital.v "$work/"
        fi ;;
    *) echo "Unknown SE_LAYOUT" >&2; exit 2 ;;
esac
docker run --rm --cpus=1 --network none --user "$(id -u):$(id -g)" \
    -e SE_LAYOUT="${SE_LAYOUT:-base}" -e STAGE="$stage" -e OMP_NUM_THREADS=1 -e HOME=/tmp -v "$PWD/$work:/work" \
    -v "$PWD/build/asic-rot-sram32/views:/large:ro" -v "$PWD/build/se-ntt:/small:ro" \
    -v "$PWD/asic/se:/src:ro" "$image" bash -ec \
    'set -o pipefail; source env.sh
     openroad -no_init -threads 1 -exit /src/${STAGE}.tcl </dev/null 2>&1 | tee /work/${STAGE}.log'

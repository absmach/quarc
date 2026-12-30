#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Render the standalone ML-KEM datapath blocks in the same process as RoT.
set -euo pipefail
cd "$(dirname "$0")/.."
image=openroad/orfs@sha256:0f0315246fa640e7d2d68e0bb71e6b012e26dfe820889e035f6543870bae0dbe
render_only=0
if [[ ${1:-} == render ]]; then render_only=1; shift; fi
if (( $# == 0 )); then set -- ntt_mulmod cbd_masked mask_prng; fi
for top in "$@"; do
    case "$top" in
        ntt_mulmod|cbd_masked|mask_prng) ;;
        *) echo "Unsupported Crypto block: $top" >&2; exit 2 ;;
    esac
    work=build/asic-crypto/$top
    mkdir -p "$work"
    container=(docker run --rm --cpus=1 --network none --user "$(id -u):$(id -g)" -e HOME=/tmp)
    if (( !render_only )); then
        "${container[@]}" -e CRYPTO_TOP="$top" -e OMP_NUM_THREADS=1 -e OMP_WAIT_POLICY=PASSIVE \
            -v "$PWD/rtl:/src/rtl:ro" -v "$PWD/asic/crypto:/src/asic/crypto:ro" \
            -v "$PWD/$work:/work" "$image" bash -ec '
                source env.sh
                cd flow
                make -j1 DESIGN_CONFIG=/src/asic/crypto/config.mk WORK_HOME=/work NUM_CORES=1 finish drc lvs'
    fi
    base=sky130hd/$top/base
    python3 scripts/check_rot_route.py "$work/logs/$base"
    test "$(cat "$work/reports/$base/6_drc_count.rpt")" = 0
    grep -F "Netlists match." "$work/logs/$base/6_lvs.log"
    "${container[@]}" -v "$PWD/$work:/work:ro" -v "$PWD/scripts/render_rot.py:/src/render_rot.py:ro" \
        -v "$PWD/docs/assets:/src/docs/assets" -w /src "$image" \
        /opt/orfs-python/bin/python3 render_rot.py --crypto "$top"
done

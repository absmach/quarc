#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build the SKY130A SRAM verification tools locally. No system install.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD/build/rot-sram-tools
mkdir -p "$root"
cd "$root"

fetch() {
    local file=$1 digest=$2 url=$3
    if ! echo "$digest  $file" | sha256sum --status -c - 2>/dev/null; then
        curl -fsSL --retry 3 "$url" -o "$file.tmp"
        echo "$digest  $file.tmp" | sha256sum -c -
        mv "$file.tmp" "$file"
    fi
}
build_tool() {
    local tool=$1 rev=$2 hash=$3
    shift 3
    fetch "$tool.tar.gz" "$hash" "https://codeload.github.com/RTimothyEdwards/$tool/tar.gz/$rev"
    if [[ -x install/bin/$tool && -f $tool-$rev.ok ]]; then return; fi
    tar -xzf "$tool.tar.gz"
    (
        cd "$tool-$rev" &&
        ./configure --prefix="$root/install" "$@" &&
        make -j1 &&
        make install
    ) >"$tool.log" 2>&1 || { tail -30 "$tool.log"; exit 1; }
    test -x "install/bin/$tool"
    touch "$tool-$rev.ok"
}

pdk=sky130-fa87f8f4bbcc7255b6f0c0fb506960f531ae2392
fetch common.tar.zst c7c155596a1fd1fcf6d5414dfcffcbbcf4e35b2b33160af97f4340e763c97406 \
    "https://github.com/chipfoundry/volare/releases/download/$pdk/common.tar.zst"
tar xf common.tar.zst sky130A/libs.tech/magic sky130A/libs.tech/netgen
tcl=${TCL_CONFIG_DIR:-$(dirname "$(find /usr/lib -name tclConfig.sh -print -quit)")}
tk=${TK_CONFIG_DIR:-$(dirname "$(find /usr/lib -name tkConfig.sh -print -quit)")}
build_tool magic 7c19cebad89731b384e164719b67a4bebf465b46 \
    8c542b0931461932310dc8ad9bf34046331b9e2f72b4abcde8d935112fdec7e0 \
    --with-tcl="$tcl" --with-tk="$tk" --disable-cairo --disable-opengl
CC="${CC:-gcc} -std=gnu17" build_tool netgen 91972c787d8a581f8d1b3a2f193319de21b3b14b \
    e4fff0b36cbccfbadb50984d8cfa6d2804b97ccbd149bfecb36e69961c97f799 \
    --with-tcl="$tcl" --with-tk="$tk"

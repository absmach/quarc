#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
dir=build/se-ntt
rev=965df150c754fe2b3f93a0bd1f9883eb114279b2
name=sky130_sram_1kbyte_1rw1r_32x256_8
mkdir -p "$dir"
while read -r hash file; do
    dest=$dir/$file
    if ! echo "$hash  $dest" | sha256sum --status -c - 2>/dev/null; then
        curl -fsSL --retry 3 "https://raw.githubusercontent.com/VLSIDA/sky130_sram_macros/$rev/$name/$file" -o "$dest.tmp"
        echo "$hash  $dest.tmp" | sha256sum -c -
        mv "$dest.tmp" "$dest"
    fi
done < asic/se/ntt.sha256
# Icarus needs the array declaration above the diagnostic reads.
awk '/^reg .*mem \[0:RAM_DEPTH-1\]/ {next}
     /All inputs are registers/ && !seen++ {print "reg [DATA_WIDTH-1:0] mem [0:RAM_DEPTH-1];"}
     {print}' "$dir/$name.v" > "$dir/model.v"

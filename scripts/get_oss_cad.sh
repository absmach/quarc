#!/bin/sh
# get_oss_cad.sh DIR - install the pinned OSS CAD Suite (Linux x86-64) into DIR.
# Provides Verilator, Icarus, Yosys with the slang plugin, SymbiYosys and nextpnr.
# Some formal proofs need slang, which the 2026-12-24 release lacks.
set -eu
date=${OSS_CAD_DATE:-2026-12-20}
sha256=${OSS_CAD_SHA256:-0a72cf8a947889e1852a773f7ae357d2b493005781ddbae2eeda23849d35eb1c}
dir=$1
mkdir -p "$dir"
name=oss-cad-suite-linux-x64-$(echo "$date" | tr -d -).tgz
curl -fsSL --retry 3 -o "$dir/$name" "https://github.com/YosysHQ/oss-cad-suite-build/releases/download/$date/$name"
echo "$sha256  $dir/$name" | sha256sum -c -
tar xzf "$dir/$name" -C "$dir"
rm "$dir/$name"
test -e "$dir/oss-cad-suite/share/yosys/plugins/slang.so"
"$dir/oss-cad-suite/bin/verilator" --version

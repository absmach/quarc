#!/bin/sh
# get_sv2v.sh DIR - install the pinned sv2v release (Linux x86-64) into DIR
set -eu
version=${SV2V_VERSION:-v0.0.13}
sha256=${SV2V_SHA256:-552799a1d76cd177b9b4cc63a3e77823a3d2a6eb4ec006569288abeff28e1ff8}
dir=$1
mkdir -p "$dir"
curl -fsSL -o "$dir/sv2v.zip" "https://github.com/zachjs/sv2v/releases/download/$version/sv2v-Linux.zip"
echo "$sha256  $dir/sv2v.zip" | sha256sum -c -
unzip -qoj "$dir/sv2v.zip" sv2v-Linux/sv2v -d "$dir"
"$dir/sv2v" --version

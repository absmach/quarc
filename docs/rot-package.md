# Quarc RoT evaluation package

The first draft, `0.1.0-draft.1`, packages the CPU-independent policy core
and optional signing-anchor, policy NVM, factory, A/B storage, staging, health, recovery, fallback and repair modules.
[Flash and diagnostic interfaces](rot-platform.md) and the
[SPI NOR backend](rot-nor.md) are optional.
The [runtime OTP adapter](policy-counter.md#runtime-macro-adapter) connects the floor counter to a private macro port.
The [managed profile](rot-managed.md) and [combined boot controller](rot-combined.md)
have standalone compile lists.
The package includes the shared identity
snapshot and the first-boot recovery correction described in the
[design record](rot-design-record.md). This is an unsigned evaluation build.
No release tag has been issued.

## Build and verify

Run from the repository root with Git, Python 3.12 or newer, GNU Make,
Icarus Verilog, Verilator, GNU coreutils and diff. Substitute an available
core for CPU 0.

```sh
taskset -c 0 make -j1 test-rot-package
cd build/dist
sha256sum -c quarc-rot-0.1.0-draft.1.tar.gz.sha256
tar -xzf quarc-rot-0.1.0-draft.1.tar.gz
cd quarc-rot-0.1.0-draft.1
sha256sum -c SHA256SUMS
make -j1 check-rot
```

The CI packaging test builds twice with sorted paths and fixed archive
metadata, compares bytes and verifies an extracted tree in a temporary
directory. It runs the isolated core regression and trace comparison,
the anchor, storage and NVM recovery tests, and extended harness lint. Use
`make package-rot` for packaging alone. The producer uses Python and Git.
The extracted [consumer checks](../ip/rot/README.md) require neither.

For optional proofs, put SymbiYosys, Yosys and Yices on PATH and run
`make -j1 prove-rot` in the extracted directory. The package carries twelve
component proof targets, including their assumptions and coverage goals.
For the optional FPGA comparison see [ECP5 characterization](rot-ecp5.md).

## Contents and provenance

The [builder](../scripts/package_rot.py) reads only allowlisted source
files. The six RTL file lists must account for exactly the selected RTL.
The [package Makefile](../ip/rot/Makefile) is also included by the root
build. Test vectors are synthetic. Documentation links to excluded material
become plain text. The archive excludes firmware, external repositories,
bitstreams, simulation outputs, private keys and customer adapters.

`manifest.json` identifies the package version, base commit, input change
status, top modules, file lists, clock, resets and licenses. A working-tree
build with `modified_inputs` true includes changes beyond the recorded base
commit. Preserve the archive digest to identify that exact draft. For a
release, build from the reviewed clean revision and independently record
the commit, tools, checksums and test evidence. Distribute the digest over
a trusted channel. The bundled hashes detect corruption but provide no
publisher authentication.

# Quarc RoT evaluation package

The second draft, `0.1.0-draft.2`, packages the CPU-independent policy core
and optional signing-anchor, policy NVM, factory, A/B storage, staging, health, recovery, fallback and repair modules.
[Flash and diagnostic interfaces](rot-platform.md) and the
[SPI NOR backend](rot-nor.md) are optional.
The [runtime OTP adapter](policy-counter.md#runtime-macro-adapter) connects the floor counter to a private macro port.
The [managed profile](rot-managed.md) and [combined boot controller](rot-combined.md)
have standalone compile lists.
The [retirement supervisor and media interlock](rot-storage.md#retirement-supervisor)
accept an independent verifier decision. The optional [QMR1 verifier](mldsa-boot.md#qmr1-retirement-authorization) stays in Crypto.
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
sha256sum -c quarc-rot-0.1.0-draft.2.tar.gz.sha256
tar -xzf quarc-rot-0.1.0-draft.2.tar.gz
cd quarc-rot-0.1.0-draft.2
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
`make -j1 prove-rot` in the extracted directory. The package carries component proof targets, including their assumptions and coverage goals.
For the optional FPGA comparison see [ECP5 characterization](rot-ecp5.md).

## Contents and provenance

The [builder](../scripts/package_rot.py) reads only allowlisted source
files. The RTL file lists must account for exactly the selected RTL.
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

## Board-independent baseline and hardware handoff

The draft.2 baseline freezes the portable interface for the Crypto
integration. Keep correctness fixes in scope. This is a working-tree
evaluation build. The optional verifier and Ibex host have separate
repository tests and are absent from the source archive.

| Evidence | Reproduction from repository root |
|---|---|
| Deterministic archive, isolated tests, lint and reset sweeps | `make -j1 test-rot-package` |
| Component assertions and reachability | `make -j1 prove-rot` |
| Locked policy, RMA, fresh wipe reply and disabled debug | `make -j1 test-rot-isolated test-lifecycle` |
| Signed update and independent recovery | `make -j1 test-rot-update` |
| [Ibex and OTP reference profile](rot-boot.md#signed-boot-with-an-otp-floor) | `make -j1 test-rot-otp-boot` |
| [Signed retirement](mldsa-boot.md#qmr1-retirement-authorization) | `make -j1 test-mldsa-rotation SIM=verilator` and repeat with `SIM=icarus` |
| ECP5 synthesis of the optional verifier profile | `make -j1 build/mldsa-rotation.json` |

The isolated tests include 201 interrupted flash operations, 82 reset
points in slot installation, 19 across OTP publication and 17 retirement
cases. The formal suite covers individual modules. Integrated processor
confirmation ordering and an independently qualified host PMP signal
remain open. The [Ibex fixture](rot-boot.md#limits) uses internal CSR
observations. Its separate ROM verifier exercises a different signature
profile from QMR1.

### Physical acceptance procedure

1. Record the board, memory and OTP revisions, clocks, voltage,
   temperature, firmware, bitstream and exact package digest. Verify
   blank state and the intended provisioning authority on dedicated
   test parts. Budget irreversible writes before running the matrix.
2. Enroll and seal a test pair. Interrupt each operation before issue,
   during programming and after completion before reply. Restore power,
   sense from the devices and check exact resume or isolation. Confirm
   that factory access remains closed after sealing.
3. Install a signed update and independent recovery. Repeat the power
   cuts at policy bank, OTP and selector publication. Replay an old
   rewritable snapshot. Record bus traces, the durable floor and the
   executing slot. Require recovery at or above the floor or isolation.
4. Verify challenge freshness over resets. Exercise each writer and
   remapping path while frozen, including debug and DMA. Check that
   interrupted retirement never enables a retired signer. Confirm
   boot under the remaining key and a fresh RMA wipe acknowledgement.
5. Check the trusted protection signal, traps and bus isolation without
   hierarchical simulation probes. Archive timing, voltage and retention
   measurements alongside the traces. Keep the platform unqualified
   until each physical result has been reviewed.

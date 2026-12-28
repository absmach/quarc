# Quarc Crypto evaluation archive

Run `make -j1 test-crypto-package` from the Quarc root. The command creates
`build/dist/quarc-crypto-0.1.0-draft.1.tar.gz` and a SHA-256 sidecar. It
requires the pinned Ibex submodule, Git, Python 3.12 or later, GNU Make,
coreutils, sv2v, Icarus, Verilator and host C99 and C++ compilers. Use `make package-crypto` for assembly
alone. The version identifies an evaluation draft. It does not imply a
release tag, security certification or compatibility guarantee.

The [packager](../scripts/package_crypto.py) uses a reviewed file allowlist
and checks it against the [SystemVerilog file list](../rtl/crypto/quarc_crypto_v1.f).
It records the base commit, modified input flag, external Ibex revision,
clock and licenses. The test rebuilds twice, compares archive bytes,
extracts to a temporary directory, verifies every file, exercises the
mailbox, regenerates the software vectors and lints the integrated top
with the separately supplied processor. Checksums detect corruption.
Authenticate the release and the pinned dependency independently.

## What to integrate

Follow the [archive instructions](../ip/crypto/README.md). The reference
configuration builds the measured service ROM and its pin from source.
The archive contains no processor checkout, generated ROM, bitstream,
customer files or production credentials. Obtain lowRISC Ibex at the
commit in `IBEX_REVISION` and set `IBEX_DIR` to the clean checkout.
The file list expects the converted Ibex file as a separate input.
The integration example is [tb_crypto_soc.sv](../tb/tb_crypto_soc.sv).

| Target inside the extracted tree | Scope |
| --- | --- |
| `check-crypto` | Offline mailbox and driver tests, lint and local vector generation |
| `test-crypto-random` | [Private HMAC_DRBG](crypto-random.md) vectors, seed collection and fault tests |
| `test-crypto-random-soc` | Simulated noise, private generator, Ibex and ML-KEM |
| `timing-crypto-random` | Standalone ECP5 generator timing at 25 MHz |
| `test-crypto-driver` | [Portable C driver](crypto-mailbox.md#portable-c-driver) against the SystemVerilog mailbox with a simulated service |
| `lint-crypto` | Verilator elaboration of the integrated reference design with Ibex |
| `test-crypto-driver-soc` | C driver over APB with the private Ibex service, ML-KEM known answers, policy denials and recovery |
| `test-crypto-soc` | Service ROM build, private processor, APB loopback, known answers and recovery |
| `prove-crypto` | Focused proofs including lane scheduling, scratch cleanup, slot policy, CPU request capture, locked PMP map and CSR persistence, bus decoding, boot policy, mailbox and watchdog |
| `test-kem-acvp` | Optional [NIST engine samples](crypto-mailbox.md#nist-sample-coverage) |
| `crypto-soc-ecp5` | Out-of-context timing for selected placement seeds |

Read the [APB contract](crypto-mailbox.md) before connecting the platform.
Slots remain volatile. The fixed-ROM prototype requires trusted
configuration, caller authentication and an external lifecycle controller.
The private session stays internal. The archive omits the optional RoT
signing-anchor package, persistent production storage, a qualified physical
entropy source and a secure channel. Keep the system isolated until the
platform satisfies its production requirements.

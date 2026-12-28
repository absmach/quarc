# ML-DSA-65 public verification

The [SystemVerilog verifier](../rtl/crypto/quarc_mldsa_verify.sv) implements
pure ML-DSA-65 verification for byte strings, following
[FIPS 204](https://nvlpubs.nist.gov/nistpubs/fips/nist.fips.204.pdf),
Algorithms 3 and 8. This standalone profile accepts a context of up to
255 bytes. It has no signing path, private keys, entropy input or
HashML-DSA interface. The old `rtl/mldsa.v` bus stub remains disconnected.
The optional [QMB1 boot profile](mldsa-boot.md) consumes the verifier's
`signer_o` and verdict. The default SE image and Crypto evaluation
package remain unchanged.

## Interface

Use one clock. Hold `rst_n` low across a rising edge before use.
Pulse `start` when `idle` is high with `context_bytes` and `message_bytes`
stable. The core captures both lengths. Starting the following cycle,
transfer one `octet` per rising edge with `valid && ready`. Hold data
and `last` stable while stalled. The four fields have no intervening
length bytes.

| Field in wire order | Bytes |
|---|---:|
| Public key | 1,952 |
| Signature | 3,309 |
| Context | 0–255 |
| Message | 0–4,294,967,295 |

Assert `last` only with the final byte. If both variable fields are empty,
the last signature byte ends the packet. Early termination or a missing
final marker returns rejection. The caller must enforce both fixed field
lengths before concatenating them. A stopped producer needs an external
timeout. Ignore starts while busy. Only `done && verified` indicates
success. On success `signer_o` holds the first 32 bytes of the SHAKE256
public key hash, most significant byte first. It is zero otherwise.
A rejection pulses `done` with `verified` low. Both results
last one cycle. Reset or `abort_i` suppresses the verdict immediately
and returns to idle on a clock edge. Discard any remaining packet data.

All inputs and workspace are treated as public. Reset cancels the
transaction and leaves RAM contents in place. The next complete input
overwrites the data used for verification. The design has data-dependent
latency. Keep signing keys and confidential messages outside this profile.

## Datapath

* The [SHAKE adapter](../rtl/crypto/quarc_mldsa_xof.sv) reuses the
  [Keccak permutation](../rtl/keccak.v) for SHAKE128 and SHAKE256. It
  hashes the key and streams the domain prefix, context and message.
  Message length does not increase RAM usage.
* The decoder checks the response norm, hint boundaries, strict index
  order and zero padding. SampleInBall builds the challenge from the
  signature. The matrix is expanded one coefficient at a time.
* The [polynomial unit](../rtl/crypto/quarc_mldsa_poly.sv) uses a
  2,048-entry workspace for five transformed response polynomials, the
  challenge, one public key row and one accumulator. Its modulus is
  8,380,417. Multiplication folds the high bits three times using
  2²³ ≡ 8,191 modulo the modulus. The inverse transform halves each
  butterfly output modulo the field. The checked-in roots come from
  [the table generator](../scripts/gen_mldsa_zetas.py).
* After inverse transformation the controller applies the hints, packs
  the reconstructed high bits and compares all 48 challenge bytes.

## Reproduction

```sh
make -j1 test-mldsa-verify SIM=verilator
make -j1 test-mldsa-verify SIM=icarus
make -j1 test-mldsa-openssl
make -j1 timing-mldsa-verify
```

The [bench](../tb/tb_mldsa_verify.sv) uses an offline public fixture
from [NIST ACVP signature verification samples](https://github.com/usnistgov/ACVP-Server/tree/c719d09ba78c58c8a2083f0967c23fafb2e088bc/gen-val/json-files/ML-DSA-sigVer-FIPS204).
Group 3 contains cases 31–45, with three accepts and twelve rejections.
[The importer](../scripts/mldsa_acvp.py) pins the revision and checks
both JSON files before regenerating `tb/vectors/mldsa65.bin`. It needs
network access only for regeneration. Additional trials change a message,
context, signature or hint count, terminate a packet early and interrupt
a verification with reset or cancellation.

The optional [OpenSSL cross-check](../scripts/mldsa_openssl.py) requires
an OpenSSL build supporting ML-DSA-65. It generates an ephemeral key,
signs and verifies messages locally and writes only public cases to
`build/`. Message lengths of 0, 69, 70, 71 and 206 bytes exercise empty
input and SHAKE256 rate boundaries after the 66-byte prefix.

## Results

Icarus and Verilator matched all 15 ACVP verdicts. The valid cases took
327,804 to 329,968 clocks with the bench's input stalls, about 13.1 to
13.2 ms at 25 MHz. Both simulators accepted all five OpenSSL boundary
cases and rejected the altered public key.

The standalone ECP5-85K out-of-context route (CABGA381 speed grade 6,
seed 1, router1) met the 25 MHz constraint. The result excludes board
I/O, boot sequencing, signer policy and the rest of the SoC.

| Routed estimate | Slack at 25 MHz | COMB | FF | BRAM | Multipliers |
|---:|---:|---:|---:|---:|---:|
| 39.35 MHz | +14.59 ns | 10,171 | 3,778 | 8 | 4 |

## Integration limits

Before using a verdict for boot, the trusted platform must select an
authorized and unrevoked key, bind the authenticated bytes to the exact
image that executes, enforce version and lifecycle policy, and discard
stale responses after reset or timeout. Fault hardening, integration
testing and physical validation remain open. Passing published vectors
does not confer certification.

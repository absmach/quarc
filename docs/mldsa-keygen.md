# ML-DSA-65 key generation

[Key generation RTL](../rtl/crypto/quarc_mldsa_keygen.sv) implements the
seed-to-key operation in [FIPS 204, Algorithm 6](https://nvlpubs.nist.gov/nistpubs/fips/nist.fips.204.pdf).
This standalone component uses the same SHAKE and polynomial RTL as the
[verifier](mldsa-verify.md), with separate state. It has one volatile
expanded key slot. The SE and board builds do not instantiate it.

## Private subsystem contract

- Pulse `start` while `idle` is high. The engine consumes eight
  `random_valid && random_ready` words, least significant byte first.
  Drive them from a private generator. The integration test uses
  `quarc_random` with a deterministic raw input for reproducibility.
- Wait for `key_valid`. Generation includes a 2,048-cycle polynomial
  workspace clear. A new start cannot replace a live slot.
- Both byte reads have one cycle of latency. Public addresses 0 through
  1951 return the encoded public key. The internal `signer_read` port
  addresses bytes 0 through 4031 of the expanded private key. Invalid
  reads return zero. **This port exposes the full secret.** Only an
  on-chip signing engine may use it. Keep it off host, CPU, DMA, test
  and debug interfaces. The [signing wrapper](mldsa-sign.md)
  keeps this port internal.
- Assert active-low reset, `wipe_i` or `random_fail` through a rising
  edge to cancel or retire the key. Each immediately gates both outputs.
  After release, keep the clock running for 4,032 cycles to overwrite
  both key arrays and the polynomial memory. Wait for `idle` before
  reuse. Reset the entropy source separately under platform control.

The engine samples the five short vector polynomials first and retains
their transforms. It expands one matrix element at a time, accumulates
one row and samples the corresponding second short vector polynomial.
It packs the rounded components directly into key RAM and hashes the
public encoding to complete the private key.

## Reproduction

```sh
make -j1 test-mldsa-keygen SIM=icarus
make -j1 test-mldsa-keygen SIM=verilator
```

[The test](../tb/tb_mldsa_keygen.sv) compares every byte against
[three public test records](../tb/vectors/mldsa-keygen.bin). Each holds
32 seed bytes, then the public and expanded private encodings. Never
deploy these keys. To regenerate with an OpenSSL build supporting
ML-DSA seed import and private-only output, run
`python3 scripts/mldsa_keygen.py`. The third record uses the Python
conditioner and HMAC_DRBG reference with raw words 0 through 63.
The bench exercises stalls, interrupted generation, explicit erasure
and a health alarm after completion.

Rejection sampling has variable latency and the datapath is unmasked.
The simulations establish functional interoperability only. Physical
entropy qualification, leakage and fault testing, command authorization, FPGA timing and physical validation remain open.

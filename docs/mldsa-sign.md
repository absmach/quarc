# ML-DSA-65 private signing prototype

The [SystemVerilog wrapper](../rtl/crypto/quarc_mldsa_sign.sv) implements
pure ML-DSA-65 signing with an empty context, following
[FIPS 204, Algorithms 2 and 7](https://nvlpubs.nist.gov/nistpubs/fips/nist.fips.204.pdf).
Compile the [file list](../rtl/crypto/quarc_mldsa_sign.f) from the repository
root with the transform roots table available.

The wrapper contains one volatile [key generator and slot](mldsa-keygen.md).
The expanded private read port terminates inside the signer. External
logic can read the public key and request a signature. The wrapper has
no key import, secret read, key wrapping or decapsulation command.
The standalone signer has separate SHAKE and polynomial instances for
generation and signing. The [managed service](managed-sign.md) can share
SHAKE with its verifier and key generator.

## Controller contract

1. Hold reset low through a rising edge. Keep the clock running during
   erasure. Pulse `generate_i` when `generate_ready` is high. Supply
   eight private words via `random_valid && random_ready`, least
   significant byte first. After `key_valid`, use the synchronous
   public byte port for offsets 0 through 1951. Replacing a key requires
   wiping the slot.
2. Authorize the caller and message domain outside this block. Pulse
   `sign_i` when `sign_ready` is high with the exact `message_bytes`.
   Supply eight new private random words for each signature. The signer
   hashes the public key digest, the two zero domain bytes and the
   message internally. The host must never drive the random channel.
3. For nonempty messages, hold each byte until
   `message_valid && message_ready`. Assert `message_last` on exactly
   the final transfer. An empty message requires no message transfers.
   Apply a platform watchdog to stalled inputs and outputs.
4. Read exactly 3,309 bytes on `signature_valid && signature_ready`.
   The signer holds data under backpressure and marks the last byte
   with `signature_last`. Discard partial transfers after cancellation.
   A successful operation retains the key and clears the signature
   buffer before the next request.
5. A framing error or exhausted mask counter pulses `fault` and retires
   the key. Active-low reset, `wipe_i` or `random_fail` gates output
   immediately and must span a rising edge to clear the slot. Allow
   4,096 clocks after release for memory erasure. Wait for
   `generate_ready` before starting again.

## Computation and checks

Each attempt expands five mask polynomials and computes six matrix
rows. The signer hashes the high bits, samples a challenge, then
processes the secret polynomials in encoded key order. It checks all
response, low-part and correction bounds and the hint count. A rejected
attempt advances the mask counter by five. The counter cannot wrap.
Only an accepted signature can enter the output state, after the
polynomial and mask workspace has been cleared.

The S2 pass writes each adjusted coefficient to the existing workspace.
The T0 pass checks its low part when it reads that coefficient back for
hint generation. This separates the modular addition from the low-part
check without extra storage or cycles. The testbench compares each of
the 1,536 readbacks with its S2 write on every attempt.

## Reproduction

```sh
make -j1 test-mldsa-sign SIM=verilator
make -j1 test-mldsa-sign-openssl SIM=verilator
```

The [bench](../tb/tb_mldsa_sign.sv) uses a deliberately public test seed.
The first message is 70 bytes, reaching an exact SHAKE256 rate boundary
after the prefix. Zero test randomness allows byte comparison with
OpenSSL deterministic signing. Regenerate the fixture with
`python3 scripts/mldsa_sign.py`. The second message is empty and uses
fixed nonzero test randomness. The OpenSSL target checks both outputs
with an independently derived public key.

In Verilator, the first signature matched all 3,309 OpenSSL bytes on the
first attempt. The second needed seven attempts. Both signatures passed
OpenSSL and the [RTL verifier](mldsa-verify.md) using the corresponding
public key. The RTL bench reads the key from the wrapper and also checks
rejection of a changed message. Tests cover stalled output, invalid
framing, an entropy alarm during signing and memory erasure. The verifier
is part of this testbench only. The separate [managed service](managed-sign.md)
instantiates a verifier in hardware before the release port.

## Limits

This is standalone simulation RTL. The SE and board images do not expose
this operation. The arithmetic is unmasked and retry timing varies.
Production work includes authenticated command authorization, a qualified
random source, physical leakage and fault testing, independent signature
checks before release and FPGA integration. No routing or silicon result
is implied.

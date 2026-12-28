# Private Crypto random generator

The opt-in `QUARC_CRYPTO_DRBG` build connects the private noise adapter
to [quarc_random](../rtl/crypto/quarc_random.sv), then to the ML-KEM
consumer. Enable it alongside `QUARC_CRYPTO`. The default Crypto build
retains the original path for comparison. No raw seed, generator state
or output register is mapped to APB or private Ibex software. The older
standalone SHAKE generator remains a separate regression fixture.

## Construction and control

[HMAC_DRBG](../rtl/crypto/quarc_hmac_drbg.sv) implements the SHA-256
profile of [SP 800-90A Rev. 1, section 10.1.2](https://csrc.nist.gov/pubs/sp/800/90/a/r1/final).
The implementation fixes the request at 1,024 bits, uses a 256-bit
entropy input and a 128-bit nonce at startup, and uses a 256-bit
entropy input for a reseed. Personalization and additional input are
empty. Prediction resistance is disabled. A single iterative
[SHA-256 compressor](../rtl/crypto/quarc_sha256_block.sv) implements
the [FIPS 180-4](https://csrc.nist.gov/pubs/fips/180-4/upd1/final)
compression function for the conditioner and HMAC.

The collector hashes 32 consecutive accepted 32-bit raw words per
digest, most significant byte first. At instantiation a second,
disjoint batch supplies the first 128 digest bits for the nonce.
These lengths are experimental. A digest length does not establish
the entropy of its input or the independence of the two batches.
The KEM's own conditioning and masking stages remain in place.

After each request the core updates its key and value before releasing
the first output word. A stalled consumer retains the same word until
acceptance. The next request waits for the entire 32-word block to drain.
After 1,024 requests (128 KiB) the collector requires a fresh batch.
The interval counts generator requests, not APB transactions.

A raw health alarm suppresses output immediately and latches a fault.
The next rising edge clears the generator, buffered output and hash state.
A grant reset restarts collection. A lifecycle transition discards generator
state. The raw TRNG remains independently fault-latched until reset.
The Crypto service gates host access on entropy health. An alarm
invalidates a live KEM session and clears both result shares. Slot
retirement still follows the separate ownership and reset policy.

## Reproduction

Run these targets from the repository root or the Crypto archive with
its pinned Ibex dependency and RISC-V toolchain.

```sh
make -j1 test-crypto-random
make -j1 test-crypto-reseed SIM=icarus
make -j1 test-crypto-random-soc CROSS=riscv64-unknown-elf-
make -j1 timing-crypto-random
```

The [full-interval bench](../tb/tb_crypto_reseed.sv) runs the TRNG
controller and private adapter with simulated noise, the conditioner
and the default 1,024-request generator. It stalls the last word of the
128 KiB interval for 128 clocks. The generator must finish delivering
that word before requesting reseed data. The bench then checks a full
post-reseed block and holds another word while the source is forced
constant. The health alarm must immediately suppress output, clear the
generator and SHA-256 working state on the next clock, and survive
a generator grant reset while the source remains faulted.

The simulation-only file `build/crypto-reseed.trace` contains 64 startup
words, 32,768 output words, 32 reseed words and 32 further output words
in handshake order. The [reference script](../scripts/crypto_random_vectors.py)
checks this ordering and reconstructs every output from accepted input
using Python SHA-256 and HMAC. There is no added hardware trace port.
These tests check digital behavior only. They cannot establish the
entropy of physical samples.

The [core bench](../tb/tb_hmac_drbg.sv) checks the second 1,024-bit
response for 15 no-reseed and 15 reseeded cases from the
[NIST DRBG test vectors](https://csrc.nist.gov/projects/cryptographic-algorithm-validation-program/random-number-generators).
The [offline fixture](../tb/vectors/hmac_drbg.mem) uses counts 0–14 of
the first matching SHA-256 group in each HMAC_DRBG.rsp file, first
`drbgvectors_no_reseed.zip`, then `drbgvectors_pr_false.zip`.
Each line concatenates entropy, nonce, reseed entropy (zero fill if
absent) and returned bits. The outer archive SHA-256 is
`5f7e5658ebd5b4e6785a7b12fa32333511d2acc2f2d9c5ae1ffa16b699377769`.

The [adapter bench](../tb/tb_crypto_random.sv) uses an independent
[Python reference](../scripts/crypto_random_vectors.py) and a one-request
interval to check automatic reseeding, input stalls, health failure,
reset during hashing and clearing of private state. The integrated
simulation uses simulated noise and the actual firmware and KEM datapath.
The timing target covers the generator alone on ECP5-85K speed grade 6.

On 28 December 2026 the 30 CAVP cases and the adapter test passed.
The opt-in SoC simulation completed a private ML-KEM round trip and
then forced a stuck noise source with a live session. It checked
immediate isolation, clearing of the generator key and both session
shares on the next clock, denial until reset and successful reboot.
The standalone generator routed at 64.08 MHz against 25 MHz on ECP5-85K
(CABGA381, speed grade 6, seed 1, router1), with 6,465 TRELLIS_COMB
and 4,151 TRELLIS_FF. The ring source and SoC are outside this run.

The separate ULX3S Crypto loopback with this generator routed at
28.89 MHz (+5.38 ns at 25 MHz) for seed 1.

Physical noise measurements,
review of the entropy budget and conditioning, source independence,
side-channel and fault evaluation and physical
board tests remain open. No validation certificate is claimed.

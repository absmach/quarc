# Random tests

`make test-random` drives blocks with random traffic and compares every reply
with a Python model written from the documentation. The tests use cocotb on
Verilator. Both come with the OSS CAD Suite, so nothing else is needed.

| Test | What runs |
|---|---|
| `test-random-kue` | Key slot commands, transfers and bus reads. Aborts, early completions, stalls and resets arrive in every phase |
| `test-random-kue-compact` | The same without slot zero, as the SE uses it |
| `test-random-kue-full` | A short run with full-size keys |
| `test-random-channel` | Whole channel negotiations with a software peer, then application packets. Wrong evidence, lost permissions, alarms, resets and silence hit every phase. X25519 and the ML-DSA verifier are stand-ins that the test answers |
| `test-random-drbg` | Seed collection and HMAC_DRBG with raw word gaps, consumer stalls, health alarms and resets. Reseeds after three requests so that many happen |
| `test-random-rot` | Boot attempts through the RoT decision, with wrong evidence, lost trust or locks, storage faults and resets in every phase |
| `test-random-policy` | Policy updates from the policy store to the F-RAM pins. Power cuts, resets, aborts and lost access arrive at any clock, with flipped bits, lost writes and line noise |
| `test-random-mailbox` | The host mailbox between a random bus master, including illegal and altered transfers, and a service that stalls, fails, answers early or sends too much |
| `test-random-packets` | Sessions and encrypted packets, with forged, replayed, malformed and oversize ones. Aborts, closes, grant loss and both resets arrive in every phase |
| `test-random-bus` | Nine programs share the bus: RAM, ROM, SHA-3, NTT, UART, timer, boot and lifecycle registers, and illegal addresses. Requests arrive back to back. The platform policy and reset change at random |

Each test lists the situations it must reach and fails if one is missing. Set
`RANDOM_SEEDS="5 6"` to choose seeds. CI uses two fixed seeds and a new one on
every run. Seeds in `RANDOM_EXTRA` are compared in full, but missing a
situation only prints a note. The log names the seed, so a failure can be
repeated.

`tb/random/aesgcm.py` is the cipher model for packets. It is checked against
vectors from the Python `cryptography` package at the start of each run.

## Found

- **NTT reads on consecutive clocks returned a coefficient twice.** The read
  position moved one clock late. The bus allows such requests, but four adjacent
  loads on our Ibex never produced one in simulation, so existing firmware
  was not affected.
- **NTT accesses while busy moved the position**, although the data was
  ignored as documented.

`tb_ntt` now checks both directly.

## Bug injection

Each run changes one operator or constant in a block and repeats its random
test. Missed changes are then tried on the directed tests and proofs.

| Block | Changes | Caught by the random test |
|---|---|---|
| Key slots | 169 | 152 |
| Sessions, packets and AES-GCM | 115 | 101 |
| Host mailbox | 40 | 38 |
| Policy store and its three storage layers | 140 | 105 |
| RoT boot decision, rollback and lifecycle | 130 | 90 |
| DRBG and seed collection | 70 | 59 |
| Signing channel and handshake | 66 | 59 |
| Total | 730 | 604 |

Most of the other 126 are caught by directed tests or proofs. The rest are
reset values that are overwritten before use, conditions that are checked
twice, and states that only a flipped bit can reach. Fault injection in
phase 3 covers those states.

Two missed changes led to new checks. `tb_lifecycle` now proves that a fault
stays after the lifecycle code becomes valid again. The channel test now
starts packets on the clock where an old packet deadline would expire.

Open: four changes in `quarc_handshake.sv`. Three still have to be tried on
the directed tests. One weakens `exchange_clean`, and no test or proof
notices it yet.

## Public edge cases

`make test-wycheproof` runs the [Wycheproof](https://github.com/C2SP/wycheproof)
vectors on the hardware. It downloads pinned files once and checks their
digests. All cases pass.

| Bench | Cases | What they add to our own vectors |
|---|---|---|
| X25519 | 518 | Low-order, non-canonical and twist points, arithmetic corner cases |
| AES-256-GCM | 66 | Counter corner cases and modified tags |
| ML-KEM-768 | 506 | Keys that cause many sampling rejections, unreduced public keys |
| ML-DSA-65 verification | 198 | Malformed hints and values on each bound |
| ML-DSA-65 signing | 81 | Every rejection path, up to 44 attempts |

Cases that the interfaces cannot express are skipped: wrong lengths, other key
and nonce sizes, and signing with a context. The same files check the Python
models of the random tests.

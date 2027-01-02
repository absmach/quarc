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

`tb_ntt` now checks both directly. In the key slots, bug injection made 169
single-operator changes and the random test alone caught 152. The others are
reset values, redundant conditions and two checks that were added afterwards.

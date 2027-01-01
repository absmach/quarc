# Production plan

How Quarc moves from a simulated prototype to production-ready chips.
Quarc RoT and Quarc Crypto are cores without a CPU. Quarc SE is the only
product with one: an unmodified Ibex, configured through its official
parameters.

| Phase | Work | Done when |
|---|---|---|
| 0. Trustworthy baseline | Pinned tools, stock Ibex, every test runs even after a failure, correct docs | CI is green from a clean clone |
| 1. Block review | Line-by-line review against the specs: RoT and boot, keys, ML-KEM, ML-DSA, AES/X25519/DRBG, SE and bus | Every requirement maps to a test or proof |
| 2. Deeper verification | Random tests against independent models, coverage, edge-case vectors, larger bug-injection runs, random resets and aborts | Coverage targets are met and every missed bug is explained |
| 3. Security hardening | Fault injection, hardened state machines, duplicated critical checks, masking for ML-DSA, AES and X25519, SE on `SecureIbex` | No single fault bypasses boot or releases a key |
| 4. FPGA | Board bring-up, long soak tests, power cuts, entropy capture, power-trace measurements | Results match simulation and no leakage is found at an agreed trace count |
| 5. Chip readiness | Process, memory, OTP and entropy IP, scan and self-test, timing and routing, gate-level simulation | Full-chip signoff is clean |
| 6. Independent proof | Outside security review, test chip, lab evaluation | Measured silicon passes |

## Phase 1 progress

| Block | State |
|---|---|
| RoT and boot | Reviewed. See the [review record](rot-verification.md) |
| Keys | Reviewed. See the [review record](key-verification.md) |
| ML-KEM, ML-DSA, AES/X25519/DRBG | Reviewed. See the [review record](crypto-verification.md) |
| SE and bus | Reviewed. See the [review record](se-verification.md) |

## Phase 2 progress

Key slots, sessions, packets, the host mailbox, RoT policy storage and the SoC
bus have [random tests](random-tests.md). The RoT boot decision, the DRBG and
the signing channel are next.

## Open items

- **SE area with `SecureIbex`.** The SE host build now uses it, which doubles
  the processor. The SKY130 layouts predate this and must be repeated. Memory
  and bus data have no end-to-end integrity yet. That is phase 3.
- **Signing FPGA timing.** The signing board design meets 25 MHz with stock
  Ibex (26.98 MHz). The variant with request authentication is not routed yet.
- **Bugs that tests missed.** A random run injected 60 RTL bugs in 10
  modules and the tests caught 54. `tb_mldsa_edges` now covers the two in
  the ML-DSA verifier, and the TRNG and masked sampler tests cover theirs.
  The reset value of `pending` in `policy_store.sv` is harmless, since it is
  always written before use.
  The clear value in `quarc_x25519.sv` is in an unreachable default branch.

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

Work proceeds in this order.

| Step | Done when | State |
|---|---|---|
| Random tests per block | Key slots, sessions and packets, host mailbox, RoT boot decision, RoT policy storage, DRBG, SoC bus and signing channel each run against a model. See [random tests](random-tests.md) | Done |
| Bug injection | Every missed bug in these blocks is caught by another test or proof, or explained. See [results](random-tests.md#bug-injection) | Four handshake changes left |
| Coverage | Line and branch coverage is measured per block, targets are set and each gap is tested or explained. See [coverage](coverage.md) | Measured in part, gaps open |
| Edge-case vectors | Our vectors are compared with the public NIST and Wycheproof sets and missing cases are added. See [public vectors](random-tests.md#public-edge-cases) | Done |
| Whole-SE resets | Resets, aborts and alarms hit the complete SE with its processor at random times | Open |
| Closing report | This page links the results and lists what remains | Open |

## Next phases

**3. Security hardening.** Probably the largest design phase. The chip will grow.

- Inject faults into every security decision and duplicate the critical checks.
- Give state machines encodings that detect a flipped bit.
- Mask ML-DSA, AES and X25519. ML-KEM is masked already.
- Protect memory and bus data from end to end.
- Repeat the SE layouts with `SecureIbex`.
- Needed: agreement on the extra area.

**4. FPGA.** Both signing designs already route at 25 MHz.

- Bring up a board, then run long soak tests and real power cuts.
- Capture entropy from the real noise source.
- Measure power traces for leakage at an agreed trace count.
- Needed: a board and measurement equipment.

**5. Chip readiness.**

- Choose the process, memories, OTP and entropy source.
- Add scan and memory self-test.
- Close timing and routing, then run gate-level simulation and full signoff.
- Needed: foundry and IP choices, and a budget.

**6. Independent proof.**

- Outside security review, test chip and lab evaluation.
- Needed: a reviewer, a lab and funding.

Choosing the board and measurement equipment early avoids waiting before phase 4.

## Open items

- **SE area with `SecureIbex`.** The SE host build now uses it, which doubles
  the processor. The SKY130 layouts predate this and must be repeated. Memory
  and bus data have no end-to-end integrity yet. That is phase 3.
- **Signing FPGA timing.** The signing board design meets 25 MHz with stock
  Ibex (26.98 MHz). With request authentication it routes at 27.53 MHz.
- **Bugs that tests missed.** A random run injected 60 RTL bugs in 10
  modules and the tests caught 54. `tb_mldsa_edges` now covers the two in
  the ML-DSA verifier, and the TRNG and masked sampler tests cover theirs.
  The reset value of `pending` in `policy_store.sv` is harmless, since it is
  always written before use.
  The clear value in `quarc_x25519.sv` is in an unreachable default branch.

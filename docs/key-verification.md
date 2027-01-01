# Key storage review record

Phase 1 of the [production plan](production-plan.md). It covers the key
slots, the retained, F-RAM and OTP key paths, the noise source interface
and the masked helper blocks. Every source was read line by line. Each row
names the checks that fail when the requirement is broken. Names starting
with `formal-` are proofs, the others are simulations.

| Requirement | Checks |
|---|---|
| Key shares never reach the CPU bus | `formal-kue_policy`, `test-kue`, `test-bus` |
| Only the owner can write, use or erase a slot, and a locked slot cannot be replaced | `formal-kue_policy`, `test-kue` |
| A limited key is never read more often than its limit, including aborted attempts | `formal-kue_policy`, `test-kue` |
| An abort during an operation or its cleanup ends in a denial | `formal-kue_policy`, `test-kue` |
| Reset, abort and retirement erase the slot | `formal-kue_scrub`, `formal-kue_compact`, `test-retained-slot` |
| A session disappears in the cycle that access, health or grant is lost | `test-kem-gate`, `test-otp-kem`, `test-persistent-kem` |
| Each ciphertext is used once | `test-persistent-kem` |
| A stored key is authenticated completely before use | `test-key-record`, `test-persistent-kem`, `test-otp-kem` |
| The anchor must match for the whole restore and after each publication | `test-persistent-kem` |
| An interrupted publication keeps the old key, and a ticket is never used twice | `test-key-anchor`, `test-otp-kem` |
| A blank, torn, unsealed or trivial root is refused | `test-key-anchor` |
| The F-RAM erase reads back every block and a nonzero block blocks completion | `test-fram-cleanup` |
| No noise word leaves before the startup test or after a health failure | `formal-trng_health`, `formal-kem_entropy`, `test-trng` |
| Samples keep the configured distance | `test-trng` |
| Every masked SHA-3 state write uses fresh random bits | `test-sha3-masked` |

## Found and fixed

- **Aborted decapsulations were free.** The use counter advanced only after
  a successful operation. Repeated aborts gave unlimited observations of a
  key with a use limit. A use is now charged when the command is accepted.
- **A session outlived an entropy fault by one clock.** This affected builds
  with retained keys. The session output now closes at once, as it already
  did in the other builds.
- **Untested behavior.** New checks cover the sampling distance, writes that
  must not start the noise source, multiword and full-block private hashes,
  mask refresh, sums equal to q, reuse of a ciphertext, a false anchor
  acknowledgement and a failed F-RAM read back.

Bug injection made 273 single-operator changes in 20 blocks. The tests caught
225 at first and 252 with the new checks. The other 21 are reset values that
are written before use, unreachable default branches, and conditions that a
second block checks again. For example, the slot controller and the key record
both compare the anchor, so breaking one of them changes nothing.

## Open

- OTP, F-RAM and the noise source are simulation models. Phases 4 and 5
  replace them with measured parts.
- The health test limits assume 0.5 bit of entropy for each sample. Measure
  the real source before relying on them.

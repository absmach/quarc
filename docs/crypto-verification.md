# Crypto review record

Phase 1 of the [production plan](production-plan.md). It covers ML-KEM,
ML-DSA, AES-GCM, X25519, the random generator, the secure channel and the
signing service. Every source was read line by line. Each row names the
checks that fail when the requirement is broken. Names starting with
`formal-` are proofs, the others are simulations.

| Requirement | Checks |
|---|---|
| ML-KEM matches NIST, including implicit rejection | `test-kem-acvp`, `test-mlkem`, `test-kem-private` |
| The NTT gives the exact product and ignores a start while busy | `test-ntt`, `test-ntt-rand`, `test-ntt-c` |
| ML-DSA keys and signatures match OpenSSL | `test-mldsa-keygen`, `test-mldsa-sign-openssl`, `test-managed-sign-openssl` |
| Matrix sampling accepts q-1 and rejects q | `test-mldsa-keygen`, `test-mldsa-sign`, `test-mldsa-edges` |
| Hint rounding is exact at each boundary | `test-mldsa-edges` |
| A verifier verdict, abort or reset erases the workspace | `test-mldsa-edges`, `test-mldsa-verify` |
| AES-GCM matches an independent library and a wrong tag releases nothing | `test-gcm-random`, `test-gcm`, `formal-gcm` |
| An IV is never used twice and a full counter closes the session | `formal-session`, `formal-session_packets`, `test-packets` |
| X25519 matches RFC 7748 and refuses a zero result | `test-x25519`, `formal-x25519` |
| The random generator matches NIST CAVP and stops at its reseed limit | `test-crypto-random`, `test-crypto-reseed` |
| A channel opens only after both identities and the transcript agree | `test-handshake`, `test-channel`, `formal-handshake`, `formal-channel` |
| A lost permission hides the key and signature in the same cycle | `test-managed-sign` |
| A signature leaves only after it has been verified | `test-managed-sign`, `test-crypto-sign-soc` |
| Signing needs access, a grant, a locked lifecycle and a confirmed boot | `test-crypto-sign-soc`, `test-sign-policy-fault` |
| A signing request is bound to its owner, anchor, challenge and payload | `test-sign-supervisor`, `formal-sign-authority` |
| A stalled command ends at its deadline and is erased | `formal-crypto_watchdog`, `formal-crypto_service`, `test-sign-supervisor` |

Random comparisons against independent software also match: 4,000 AES-GCM
packets, 98 X25519 cases, and 4,000 random generator cases, half of them with
a reseed. The AES-GCM cases run in CI. The others were run once.

## Found and fixed

- No fault was found in the crypto blocks. The watchdog and UART faults in the
  [SE record](se-verification.md) also affected the crypto system builds.
- **Tests that could not fail.** The check that signing needs access ran when
  the signer was not ready anyway. It now withdraws access from a ready signer.
- **Tests that CI never ran.** The signing system, its supervisor, the lane
  hash and the signed boot tests ran only by hand. They now have CI jobs.
- **Untested behavior.** New checks cover sampling, sums and products at
  exactly q, immediate revocation, an empty owner and early completion. The
  design was already correct in each case.

Bug injection made 193 single-operator changes in the ML-DSA, signing and
channel blocks. The tests now catch 182. In the ML-KEM, AES, X25519, random
generator, bus, timer and UART blocks they catch 199 of 210. The 22 others are
reset values that are written before use, unreachable branches, and conditions
that a second block checks again. None was found to change behavior.

## Open

- ML-DSA, AES and X25519 are not masked. Phase 3 decides how to protect them.
- There is little protection against injected faults outside the processor.
- The signing design with request authentication must be routed again with
  unmodified Ibex. The one without it meets 25 MHz.

# ML-KEM key slots

Ibex has access to a command page at `0x1000_0400`. The reserved key range
at `0x0002_0000` remains unmapped and denied by locked PMP. The CPU cannot
set a policy, grant provisioning, or read or write a key through this page.

**Integration status.** The current SoC ties provisioning, erase and engine
readiness low. Commands fail closed. An absent engine has no state to clean,
so its cleanup acknowledgement is tied high. Synthesis may remove unused
storage in that configuration. Only the standalone testbench exercises the
private interface. The C reference continues to use CPU RAM.

## CPU interface

| Offset | Access | Meaning |
| --- | --- | --- |
| 0x00 | W | Bits 6–4 select slot 0–7. Bits 3–0 request decapsulation (1), key generation (2) or erase (4). All other bits must be zero. |
| 0x04 | R | Bits 0–4 are ready, done, rejected, limit reached and busy respectively. |
| 0x14 | R | Selected slot's limit in bits 31–16 and flags in bits 3–0. Invalid slots read zero. |
| 0x18 | R | Selected slot's successful use count, or zero if invalid. |
| 0x1c | W | Bit 0 enables completion interrupts. Bit 1 enables rejection and limit interrupts. |

Issue full-word commands only when ready. Busy writes to CMD are ignored.
Results and level interrupts persist until the next command in idle. A
well-formed command selects the metadata slot even if policy rejects it.
Unimplemented registers read zero. No DMA pointers or raw import operation
are supported.

## Private interface

Each bank stores 544 words per slot. The two simultaneous 32-bit words carry
one share each. The planned layout follows the logical fields in
`fw/mlkem_sw.c`, independent of compiler padding.

| Pair indices | Contents |
| --- | --- |
| 0–383 | Three polynomials, each with 256 16-bit coefficients per share |
| 384–391 | Two shares of the 32-byte fallback value |
| 392–543 | Public key hash and encapsulation key, striped across both banks |

The paired words total 4,352 bytes per slot. Policy and counts live separately.
Both banks are volatile. Reset invalidates all slots and starts a 4,352-cycle
scrub after release. Ready also requires the engine to acknowledge cleanup.
Reset cannot preserve keys, counters or locks across power cycles.

1. A trusted controller must authorize generation with `provision_ok` and
   supply `grant_slot`, `policy` and `use_limit` on the command edge. Only flags 0x6
   (decapsulation only, no export) and 0xe (also no overwrite) are accepted.
   Erase requires independent `erase_ok`. Both grants require a matching
   slot. The controller must assert the grant only for its intended transaction.
2. With `engine_ready` asserted, an accepted cryptographic command pulses
   `engine_start`. The engine samples `engine_keygen` with that pulse.
   Generation transfers input pairs on `pair_valid && pair_ready`.
   Decapsulation transfers output pairs on `key_valid && key_ready`. Hold
   each pair stable through backpressure.
3. Assert `engine_done` after the final transfer. An early completion or
   `engine_abort` cancels the operation. On `wipe_req`, clear private engine
   state and acknowledge with `engine_clean`. The enforcer trusts that signal.
   Failed generation scrubs the slot, including any previous unlocked key.
4. Only successful cleanup commits a generated key or increments the use
   count. Zero limit means unlimited and the counter saturates at 65535.
   The engine must withhold usable results until commit. Aborted attempts
   do not count. A missing acknowledgement stalls completion until reset.

## Verification

Run `make test-kue`, `make test-kue SIM=icarus`, `make formal-kue_policy` and
`make test-pmp-soc`. The policy proof checks authorization, locked slots,
counter updates and cleanup sequencing. The Yosys check traces each bank's
data paths through the flattened design to its own private output. These
checks cover the enforcer in isolation. They do not prove engine cleanup,
authorize real provisioning, or measure physical leakage.

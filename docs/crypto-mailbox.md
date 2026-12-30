# Quarc Crypto APB4 mailbox

The [SystemVerilog mailbox](../rtl/crypto/quarc_crypto_mailbox.sv) implements
the public host interface for one outstanding ML-KEM-768 operation. The embedded top
`quarc_crypto` uses a hardware sequencer, slot enforcer and hardware engine.
See `docs/crypto-core.md` in the repository for the CPU-independent contract.
The optional `QUARC_CRYPTO` build of `quarc_top` is the historical
Ibex reference for SE development.
The default SE build keeps its original ports and address map.

## Draft host contract

Use one clock for APB and service signals. Sample reset low on a rising edge.
The platform decodes the 256-byte window, authenticates the caller and holds
`access_i` for one exclusive owner. Revoke access or assert `abort_i` between
owners. Gate access on the live RoT decision. A trusted fabric must supply
`PPROT=001` for privileged, secure data transactions. These bits alone do
not establish caller identity.

Transfers have no wait states outside reset. Hold address, direction, strobes,
protection and write data stable from setup through access. Use aligned
32-bit transfers, all write strobes on writes and zero strobes on reads.
Invalid accesses return PSLVERR and zero read data without host side effects.
An access must be legal at both setup and completion.

| Offset | Access | Meaning |
| --- | --- | --- |
| 0x00 | W | Submit command. Bits 6–4 select slot, bits 3–0 select operation, upper bits zero |
| 0x04 | R | Bit 0 idle, 1 report available, 2 failed report, 3 readable result, 12–4 uploaded words, 24–16 unread result words |
| 0x08 | RW | Bit 0 enables the level interrupt for either report. Other bits zero |
| 0x0c | W | Write 1 to discard an idle upload or acknowledge a report and discard unread output |
| 0x10 | W | Append one public input word while idle, up to 296 words |
| 0x14 | R | Consume one public result word from a successful report |

Stream bytes in ascending order with the first byte in bits 7–0. Upload
exactly the required input before submission. A rejected submit leaves the
upload intact. Wait for a report before reading or clearing the result.

| Operation | Opcode | Slot | Input words | Public output words |
| --- | --- | --- | ---: | ---: |
| Decapsulate | 1 | 1–7 | 272 ciphertext | 0 |
| Generate | 2 | 1–7 | 0 | 296 public key |
| Encapsulate | 5 | 0 | 296 public key | 272 ciphertext |

Slot selection requests a service. The private controller must still check
caller permissions, lifecycle, slot state, usage limits and entropy health.
No key import, erase, policy update, randomness or session read command exists.

## Portable C driver

The [C99 API](../drivers/crypto/quarc_crypto.h) and
[implementation](../drivers/crypto/quarc_crypto.c) use no allocation.
`QUARC_CRYPTO_ABI` identifies software API revision 1. The hardware
has no version register. Select a matching integration at build time.

Provide a `struct quarc_port` with bounded, ordered 32-bit bus callbacks
that report transfer errors. Supply a mandatory platform abort callback
that revokes the grant or asserts the external abort signal and keeps the
service isolated until fresh authorization and cleanup. An APB clear
cannot cancel an active job. Hold exclusive ownership across the call.
Grant loss or reset must invalidate the outstanding transaction even if
the platform later reopens access. Never silently retry a failed command.

For example, after measured boot, authorization and idle detection,
generate a key in slot 1 and return only the public key.

```c
#include "quarc_crypto.h"

enum quarc_status generate_public_key(const struct quarc_port *port,
                                      uint8_t public_key[QUARC_PK_BYTES],
                                      uint32_t status_budget)
{
    return quarc_run(port, QUARC_GENERATE, 1, NULL, 0,
                     public_key, QUARC_PK_BYTES, status_budget);
}
```

Use the lengths in the table above multiplied by four. Encapsulation
takes the public key in slot 0 and returns ciphertext. Decapsulation
takes ciphertext and a private slot number, with NULL output and size
zero. Success reports service completion only. Session data stays private.

Leave `wait_irq` NULL for polling. Otherwise the driver enables the
level interrupt before submit. The callback must check an already
asserted level and bound each sleep against a deadline. Returning zero
rechecks status, positive signals timeout and negative cancels the job.
The driver owns the interrupt enable during a transaction and disables
it on normal completion. The budget counts post-submit status reads,
including the first one. It does not bound a blocked bus access.

Only use output on `QUARC_OK`. Invalid arguments cause no I/O. A failed
initial read returns `QUARC_IO`. A busy mailbox, partial upload or stale
report returns `QUARC_BUSY` without modifying it. A service rejection
returns `QUARC_REJECTED` after report acknowledgment. After taking an
idle mailbox, bus errors, malformed reports, cancellation and timeout
invoke platform abort and clear the caller's output buffer. Abort can
invalidate volatile state. Recovery belongs to the platform.

Run `make -j1 test-crypto-driver` for the
[Verilator host example](../tb/crypto_driver.cpp). It drives actual
APB setup and access phases against the SystemVerilog mailbox. A
synthetic service checks framing and produces deterministic public
words.

For the integrated test, run `make -j1 test-crypto-driver-soc CROSS=riscv64-unknown-elf-`
with the same prerequisites as the service simulation below. The
[host adapter](../tb/crypto_driver_soc.cpp) connects the unmodified C
driver to the [SoC testbench](../tb/tb_crypto_driver_soc.sv). The test
uses polling for key generation and level interrupts for subsequent
requests. The fixture supplies the grant and lifecycle transition.
Deterministic simulation entropy follows the existing service vectors.
Only the testbench compares private sessions. The host checks public
bytes and observes the same completion status for each decapsulation.

The host cancels during a decapsulation, withdraws the grant and
asserts abort. After a fresh grant and measured boot, the previous
volatile slot must be unusable. This exercises host cancellation.
Run `test-crypto-soc` separately for hardware watchdog expiry.

## Private service sequence

1. After reset or loss of access, discard pending work. The mailbox asserts
   `wipe_req_o` and blocks dispatch. With live access it requires a sampled
   low then high on `wipe_done_i`. The service must drain stale responses,
   erase private working state and provide a fresh acknowledgement.
2. Accept `cmd_o` on the valid/ready handshake. Consume public upload words
   with `input_valid_o` and `input_ready_i`. The mailbox holds words through
   stalls. The command determines both lengths.
3. After the input stream, send only public results using `result_valid_i`
   and `result_ready_o`. Pulse `complete_i` on a separate edge after the last
   word. Pulse `failed_i` for service errors. Early, excess or overlapping
   output and completion produce a failure report. The service must never
   signal ciphertext validity or drive session material onto this path.
4. Both success and failure wait for another low-to-high wipe acknowledgement.
   Only then can a report or interrupt appear. The 296-word public buffer
   reuses the upload space. Reset, abort and clear invalidate buffered data
   logically. They do not physically overwrite public RAM.

The supervisor must time out stalled jobs, isolate the service on abort
and independently enforce cleanup. The single-client interface has no
response tags. Never acknowledge a wipe while an old reply can still arrive.

## Integrated reference configuration

Build with `make test-crypto-soc CROSS=riscv64-unknown-elf-` using a multilib
toolchain, Verilator, sv2v and the Ibex submodule. This target compiles
[quarc_top](../rtl/top.sv) and [quarc_bus](../rtl/bus.sv) with
`-DQUARC_CRYPTO`, the sources in `rtl/crypto/` and the
[service ROM](../fw/boot_crypto.S) with its matching pin. The configuration
is a single-clock FPGA prototype. Connect APB synchronously to the 25 MHz
clock. The integrated APB ports use the standalone mailbox signal names
without direction suffixes. The fabric must isolate APB during private
reset when PREADY is low. Wait for status bit 0 before submitting work.

On the private data bus, Ibex holds the PMP-qualified request through
grant. The first rising edge registers that request. The next captures
the payload and raises the downstream request. This adds one clock per
CPU data access compared with direct payload capture. Only a downstream
grant acknowledges the transfer to Ibex. Read requests carry zero write
data. Neither APB nor the boot controller uses this CPU request stage.

Run `make formal-request` to check the register sequence, payload stability
during stalls, grant forwarding and clearing on reset or grant. The
[proof](../formal/request.sby) assumes Ibex holds the transaction until
grant and the bus only grants a request. It isolates the interface from
the PMP implementation. The full repository's `make test-pmp-soc`
exercises the actual Ibex protection configuration.

Run `make formal-pmp-map` with the pinned Ibex checkout and sv2v to check
the Ibex PMP module for every RV32 address in machine and user mode. The
[map proof](../formal/pmp_map.sv) fixes the intended locked CSR values
and checks execute, write and read permissions. Peripheral subpage
permissions remain a bus-level check.

Run `make formal-pmp-lock` to check the [Ibex CSR bank](../formal/pmp_lock.sv).
The induction proof starts from any state with the intended 16 locked
entries and MSECCFG equal to 3. It checks all CSR addresses, data and
operations with debug and trap controls inactive. The map and MSECCFG
must remain unchanged until reset. A separate cover run reaches that
state from reset with the [eleven CSR writes](../formal/pmp_setup.mem).
Each row packs a 12-bit CSR number above its 32-bit value.

`make check-pmp-boot` checks the compiled Crypto ROM from offset 0x80
through its first store. The [checker](../scripts/check_pmp_boot.py)
requires the same writes in order, a read and comparison for each CSR,
a branch to the halt loop on each mismatch, then the confirmation word
at 0x10000708. It accepts a limited set of RV32IMC encodings and fails
on unfamiliar sequences. The integrated simulation checks the live Ibex
outputs at that store and while confirmation remains asserted.

The ROM check assumes reset entry and normal instruction execution.
The hardware trusts measured firmware to send the confirmation word.
Neither the prefix check nor the CSR proof establishes control flow
through the full CPU under faults, interrupts or arbitrary firmware.

The trusted controller drives `access_i`, `abort_i`, `slot_mask` and the
separate lifecycle controls. Bit 0 grants encapsulation. Bits 1–7 grant
generation and decapsulation for the corresponding slot, subject to
lifecycle and hardware slot policy. Keep the grant stable for one owner.
Changing the mask, dropping access or asserting abort resets the processor
and invalidates **all volatile slots and sessions**. Hold the event across
a clock edge. Recovery rechecks the ROM, locks PMP and waits for the KUE
startup scrub. The FPGA policy banks retain the lifecycle and version
floor across this reset. In Locked state, lost keys cannot be regenerated
through this interface. A deployment needs a separate key recovery design.

Trusted provisioning uses `lc_transition`, `lc_authorized`, `lc_root_valid`
and `lc_target`. Quiesce APB before transitioning. Hardware rejects an
advance while the service owns a command. Publication invalidates mailbox
state including the interrupt enable. Reinitialize after publication.
The host cannot drive these controls through APB.

### Timeout and recovery

The [hardware watchdog](../rtl/crypto/quarc_crypto_watchdog.sv) counts
consecutive pending cycles after boot confirmation under a live policy.
Dispatch, private execution and cleanup all consume the same budget.
Startup cleanup is also covered. Host uploads, idle time and unread reports
do not count. Neither APB activity nor firmware progress can reload the timer.
The provisional budget is 2,097,152 clocks (83.88608 ms at 25 MHz). Qualify
this against the target entropy source before deployment. An independent
platform supervisor still needs to handle clock stoppage and boot failures.

On expiry, `timeout_o` rises and stays high. The processor restarts once,
triggering the normal hardware scrub and measured boot even if the
supervisor has yet to respond. Existing volatile keys and sessions are lost.
While the fault is latched, APB transfers complete with PSLVERR and zero
data, the mailbox IRQ stays low and lifecycle transitions are inhibited.
Route `timeout_o` separately to the trusted controller. End the grant by
asserting `abort_i`, withdrawing `access_i` or changing the slot mask across
a clock edge. This clears the fault and resets the service. After regrant,
wait for idle and reinitialize the interrupt enable. Discard outstanding
work and reestablish key state before resuming.

### Private firmware ABI

The [service bridge](../rtl/crypto/quarc_crypto_service.sv) occupies
`0x1000_0900` inside the locked crypto PMP region. Only the measured ROM
uses this page. Access requires boot confirmation and matching live policy.

| Offset | Access | Full-word operation |
| --- | --- | --- |
| 0x00 | R | Claim one command when the enforcer is idle, otherwise return zero |
| 0x04 | R | Consume one available public input word |
| 0x08 | W | Append one public result after the hardware commit |
| 0x0c | W | Report success with 1 after commit or failure with 2 while idle |

Invalid service transfers raise a private bus error. The ROM polls for a
claim, rewinds the public KEM streams, copies the exact input length and
submits to `0x1000_0400`. The bridge compares the entire command with the
claim and gates a single submission by the grant mask. Lifecycle and KUE
checks still apply. Firmware polls for idle and done, then copies the
public result directly between registers. It never needs a RAM buffer.
The KUE commit pulse follows engine cleanup. The bridge waits for idle
and the end of the claim before acknowledging the mailbox wipe.
Committed slots and private session registers survive normal completion.
The session consumer remains internal and has no host readback.

## Evidence and limits

`make test-crypto-soc` runs the [APB host bench](../tb/tb_crypto_soc.sv)
through measured boot, slot denial, write-once protection, lifecycle denial,
trusted provisioning, generation, encapsulation, decapsulation and abort.
The same binary runs twice. The first run compares APB words to internal
public buffers and checks a private session round trip with simulated noise.
The second run (`+kat`) replaces only the entropy data words in the bench
with the counter stream starting at 370. The entropy handshake and health
monitor remain connected. The test compares all 296 public key words and
272 ciphertext words on APB to `kat/kem_private.mem`. Only the private
monitor checks the session words. A valid ciphertext and the two implicit
rejection vectors must produce identical public status and no readable data.
The last operation stalls entropy delivery to exercise the full watchdog
deadline, autonomous restart, APB isolation and trusted recovery.

The [Python reference](../scripts/gen_mlkem_kat.py) generates these vectors.
With `kyber-py` installed, run `python3 scripts/gen_mlkem_kat.py --check`
to compare them against a second implementation. The [RTL cleanup proofs](key-slots.md#rtl-cleanup-guarantees)
check private working memory and key banks. Production entropy qualification
remains open.

`make formal-crypto_watchdog` proves the 21-bit counter progression, exact
expiry, single restart pulse and sticky fault behavior. Cover traces use
a three-bit counter to reach expiry and grant withdrawal quickly.

`make formal-crypto_service` checks the bridge and mailbox together with
abstract CPU and engine signals. It proves claim stability, submission
binding, slot grants, commit ordering and cleanup acknowledgement conditions.
It assumes a reset start and a disabled service during reset. The proof
does not model the CPU, firmware or physical wiping.

`make test-crypto-mailbox` runs lint and [simulation](../tb/tb_crypto_mailbox.sv)
with full lengths, stalls, bad transfers, early and excess output, invalid
APB protection attributes, revoked reads, cleanup and interrupts.
`make formal-crypto_mailbox` checks transfer qualification, buffer bounds,
exclusive memory access, disabled outputs, dispatch stability and cleanup
ordering after an initial reset. Covers reach dispatch, a failure interrupt
and rejected partial writes. The proof does not establish real erasure,
service provenance or cryptographic correctness.

`make crypto-mailbox-ecp5` targets 25 MHz on ECP5-85K CABGA381 speed 6.
One out-of-context seed-1 route used 514 combinational cells, 102 flip-flops
and one DP16KD block RAM, with estimated internal Fmax of 95.04 MHz.
The complete accelerator, board interface and external timing are excluded.

### NIST sample coverage

Run `make -j1 test-kem-acvp` with Verilator. The [vector packer](../scripts/kem_acvp.py)
uses the NIST ACVP Server [key generation](https://github.com/usnistgov/ACVP-Server/tree/3adf0837732eab0f801b387692b2db2166687208/gen-val/json-files/ML-KEM-keyGen-FIPS203)
and [encapsulation and decapsulation](https://github.com/usnistgov/ACVP-Server/tree/3adf0837732eab0f801b387692b2db2166687208/gen-val/json-files/ML-KEM-encapDecap-FIPS203)
sample files. It downloads missing files to `build/acvp/` and checks
their pinned SHA-256 digests on every run. The ordinary regression uses
local vectors and requires no download.

| ML-KEM-768 group | Cases passed | Comparison |
| --- | ---: | --- |
| Key generation | 25 | Public key and full private slot contents against the encoded reference key |
| Encapsulation | 25 | Ciphertext and private session |
| Decapsulation | 10 | Private session for valid and modified ciphertexts, including implicit rejection |
| Encapsulation key check | 10 | Acceptance or rejection of the public key |

The [engine bench](../tb/tb_kem_acvp.sv) drives the sample seeds at the
conditioner output and supplies test slot words directly. This checks the
algorithm independently of entropy generation, slot enforcement and host
transport. Production RTL gains no test port. The separate APB regression
covers the complete path with simulated noise and local reference vectors.
Ten decapsulation key checks are excluded because this service has no
private-key import or validation command. Sample results are engineering
evidence only. No validation certificate has been issued.

## Integrated ECP5 timing

These measurements predate the extra CPU request stage described above.
The 26 December 2026 runs target a 40 ns clock period. The original seed-1
route spent 10.77 ns in logic and 28.62 ns in routing between the shared
SHA-3 column counter and a row register. The revised masked Keccak core
computes its four physical lane layouts at elaboration. A public lookup
selects the read address, rotation and write destination without the
cascaded modular arithmetic in the RAM read path. No permutation cycles
or randomness handshakes were added.

| Implementation | Seed | Internal Fmax | Slack at 25 MHz | TRELLIS_COMB | TRELLIS_FF |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original address logic | 1 | 25.39 MHz | 0.61 ns | 47,355 | 11,550 |
| Precomputed lane schedule | 1 | 25.41 MHz | 0.65 ns | 47,183 | 11,551 |

Both implementations use 63 of 208 DP16KD blocks and 20 of 156 multipliers.
On the revised seed-1 route the limiting path starts at the Ibex instruction
register in the decode stage and ends at the write-data register enable.
It contains 9.32 ns of logic and 30.04 ns of routing. The gain in whole-SoC
frequency is small. The schedule saves 172 combinational cells and adds one
flip-flop. Run `make formal-keccak_schedule` to check the lane mapping,
rotation and delayed write address with arbitrary stalls and resets.

Seed 2 has no timing result. The router1 process received SIGTERM before
completion. A router2 retry reproduced the same placement checksum
(`0xfd0c06c5`). Overused wires dropped to 30 at iteration 65 and rose to
272 by iteration 182, when we stopped the retry. Only seed 1 has a
completed route. Reproduce the revised build and retry separately with

```sh
taskset -c 0 make -j1 crypto-soc-ecp5 CRYPTO_SEEDS="1 2"
taskset -c 0 make -j1 crypto-soc-ecp5 CRYPTO_SEEDS=2 CRYPTO_ROUTER=router2
```

The second command appends `-router2` to the report and log basenames.
Build the ROM first
using the firmware toolchain described above. The measured build used Clang 23.1.7 with LLD
and LLVM binutils for the service ROM. Its `fw/boot_crypto.hex` SHA-256 was
`570e799634d7cc030e0f3f725e21f2208c23ffc83933c8b0049d9cbbbc6fa7ca`.
Different ROM bytes can change placement. Yosys 0.72+34 (f91aacab1) used
ABC9 and the FPGA register file. nextpnr-ecp5 0.11.1-218 (0989c9d4) used
router1 and speed grade 6 on ECP5-85K CABGA381. Inspect
`build/crypto-soc-route-<seed>.log` and `build/crypto-soc-route-<seed>.json`. The report
check requires one timed clock named `clk_25mhz` meeting 25 MHz.

This out-of-context run includes Ibex, PMP, boot and policy logic, the
mailbox, watchdog, enforcer and hardware engine. It leaves APB and trusted
controls as fabric ports. It excludes board I/O, external timing and clock
distribution in a parent design. As in the board build, nextpnr ignores
combinational loops for the ring oscillators. Yosys warns about undriven
Ibex FPGA register-file read-address error wires. The optional read mux
checker is disabled and the top leaves the major internal alert unconnected.
This run gives no evidence for that optional fault detection feature.
Check additional seeds and parent integration timing before relying on
the narrow margin. No board bitstream is produced.

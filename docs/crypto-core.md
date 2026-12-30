# Quarc Crypto CPU-independent APB4 service

The SystemVerilog top `quarc_crypto` connects the public mailbox to the
private ML-KEM-768 engine and key slot enforcer. A hardware sequencer moves
public words, submits one command and waits for hardware commit and cleanup.
The file list contains no CPU, firmware, private instruction ROM or processor
data RAM. The engine retains its working memories and volatile key storage.

Run `make -j1 test-crypto-core` with GNU Make, Python 3, Verilator 5 and a C++
compiler. Compile `rtl/crypto/quarc_crypto.f` from the root of the source tree
or extracted archive. Use the default parameters for this volatile profile.
The target clock is 25 MHz. Board validation and ASIC implementation remain open.

## Integration contract

* Use one clock. Sample `rst_ni` low for at least one rising edge. Hold
  `access_i` low through reset. Keep clocking during scrub and revocation.
* The trusted fabric supplies boot authorization through `access_i`, a
  decoded `lifecycle_i` and an exclusive `slot_mask_i`. Drop access on any
  fault or loss of boot authorization. Deny
  untrusted access to these signals. APB protection bits cannot prove identity.
* Revoke access or assert `abort_i` for at least one clock between owners.
  A mask change, lost access, abort, entropy failure or timeout
  suppresses output and resets the volatile engine. A new owner waits for
  both key banks and engine scratch to be scrubbed. Only the trusted RoT
  may advance lifecycle. Acknowledge the last report and stop APB transfers
  before advancing. With unchanged authority, Manufacturing to Provisioned
  with a valid key and Provisioned to Locked preserve slots between jobs.
  Both transitions discard public results and invalidate the session.
  Other lifecycle changes reset the volatile engine. Wait for idle again.
* Lifecycle 0 (Manufacturing) allows generation, 1 (Provisioned) permits all
  three operations, 2 (Locked) permits encapsulation and decapsulation, and
  3 (RMA) disables the interface. Each operation also needs
  its slot mask bit, including bit 0 for encapsulation.
* Provide qualified private random words on `entropy_word_i` with a
  valid/ready handshake. Assert `entropy_fail_i` on failure and revoke the
  grant. Deterministic simulation data is exclusively for testing.
* Keep `idle_o` and `slot_valid_o` private to the lifecycle supervisor.
  Idle indicates the engine and sequencer have no work in progress. It
  does not grant access or replace the APB status register. Slot validity
  is suppressed without live authority.
* Keep `session0_o` and `session1_o` inside the trusted hardware boundary.
  Connect both shares only to a private consumer qualified by
  `session_valid_o`. Invalidate downstream state on revocation. A new
  command invalidates the previous session. No APB operation reads shares.
* The watchdog covers dispatch, execution and cleanup. The default limit
  is 2²¹ clocks. On `timeout_o`, drop the grant before retrying.

## APB4

Use aligned 32-bit transfers, PPROT 001 and PSTRB 1111 for writes or 0000
for reads. Wait for idle after granting access. Stream words least significant
byte first. The portable C interface is in `drivers/crypto/quarc_crypto.h`.

| Offset | Access | Function |
| --- | --- | --- |
| 0x00 | W | Bits 6–4 select slot, bits 3–0 opcode. Upper bits must be zero |
| 0x04 | R | Idle, report, failed and readable in bits 0–3. Uploaded count in 12–4 and unread count in 24–16 |
| 0x08 | RW | Enable level interrupt on report in bit 0 |
| 0x0c | W | Write 1 to discard an idle upload or acknowledge a report |
| 0x10 | W | Append one public input word |
| 0x14 | R | Consume one public result word |

| Operation | Opcode | Slot | Input words | Public result words |
| --- | --- | --- | ---: | ---: |
| Decapsulate | 1 | 1–7 | 272 | 0 |
| Generate | 2 | 1–7 | 0 | 296 |
| Encapsulate | 5 | 0 | 296 | 272 |

Submit after uploading exactly the required words. A rejected APB transfer
returns PSLVERR and zero read data. A denied operation reports failure.
Acknowledge every report before submitting the next operation.

## ECP5 evaluation

The CPU-independent top with both lifecycle status outputs reached **39.61 MHz**
after routing, with **+14.75 ns** internal setup slack at 25 MHz. This
single-seed estimate covers register-to-register paths. Integration needs
separate I/O timing constraints and board tests. The JSON report is
`build/crypto-core-route.json`.

Run `make -j1 timing-crypto-core` from the repository root or the extracted
archive. This target reads the same SystemVerilog file list as the simulation,
converts it with sv2v and synthesizes only `quarc_crypto`. Use
`make -j1 synth-crypto-core` to stop after Yosys. The timing check requires
exactly one reported clock, `clk_i`, constrained to 25 MHz.

The out-of-context build targets the ECP5-85K, CABGA381, speed grade 6,
using seed 1 and one worker. It excludes board pins, processor, firmware,
host fabric, physical entropy source and downstream session consumer.
The test tools were sv2v v0.0.13, Yosys 0.72+34 (f91aacab1) and
nextpnr-ecp5 0.11.1-218 (0989c9d4).

| Resource | Used | Available |
| --- | ---: | ---: |
| TRELLIS_COMB | 20,085 | 83,640 |
| TRELLIS_FF | 5,383 | 83,640 |
| DP16KD | 30 | 208 |
| MULT18X18D | 13 | 156 |

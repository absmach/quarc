# SE host SPI v1 draft

The [SystemVerilog front end](../rtl/se/quarc_se_spi.sv) and
[Python adapter](../drivers/se/quarc_spi.py) implement a single outstanding
exchange. The standalone SE still holds its host output low. This draft
replaces the earlier plain command sketch for prototype development.
There is no SPI access to APB, processor memory or key slots.

## Wire format

Use one active-low CS assertion per frame, MSB first, with SCK idle at
selection and release. Modes 0 and 3 both sample on rising edges and
launch on falling edges. At 25 MHz system clock allow at least 250 ns
each for SCK high, SCK low, CS setup, hold and inactive time. Keep MOSI
stable from the falling edge through the next rising edge, including setup
for the first mode 0 bit. The two-stage synchronizers require this slow
clock profile. Wait at least eight system clocks with CS high after enable.
Use miso_oe to release the pad when unselected.

Each direction starts with a one-byte code and a big-endian unsigned
16-bit payload length. The high nibble of the code is version 1. Codes
below are hexadecimal and sizes are in bytes.

| MOSI | Request | Expected response |
|---|---|---|
| 10 | Poll, length 0 | Status header only |
| 11 | X25519 public key (32) | ML-KEM public key (1184) |
| 12 | ML-KEM ciphertext (1088) | Challenge number (8) and X25519 public key (32) |
| 13 | ML-DSA public key (1952) and signature (3309) | Signature (3309) and sealed confirmation (28) |
| 14 | Host confirmation tag (16) | One zero byte acknowledging delivery |
| 15 | Sealed record (28–4124) | Sealed record (28–4124) |
| 1F | Fetch, length 0 followed by zero dummy bytes | Status header and pending payload |

MISO reports a snapshot taken at selection. Only status 12 carries a
nonzero length. Only Fetch returns payload bytes. Other data clocks read
zero. An acknowledgement or status provides no proof of authentication.

1. Submit once while ready (10). The receiver publishes a request only
   after CS rises with the exact number of bits and a recognized length.
   A malformed idle transaction sets status 1F until a valid submission.
2. Poll while busy (11). The device ignores submissions while busy or
   holding a result. Polling leaves the result intact.
3. For reply (12), Fetch with exactly the advertised number of dummy
   bytes. For rejection (1E), Fetch with no dummy bytes. Check the
   repeated header. A truncated, excessive or nonzero dummy transfer
   leaves the same result pending. Retry Fetch only if consumption is
   known to have failed. Never blindly repeat the original request.

The adapter expects exclusive use and a bounded full-duplex callback
that preserves CS even for 5264 bytes. It checks lengths and deadlines
and stops on link errors. Reset both endpoints and discard the session
after uncertain delivery. Use the [channel](../drivers/crypto/quarc_channel.py)
for peer verification and ordered records. Each record contains a 12-byte
IV, up to 4096 ciphertext bytes and a 16-byte tag with empty external AAD.

## Integration boundary

Drain rx_data on rx_valid and rx_ready through rx_last. Then return
1–5261 public bytes on tx_valid and tx_ready with tx_last on the final
byte, or assert reject during response collection. The shared RAM holds
only wire data. Clearing enable or rst_n gates outputs immediately.
Hold either low across a system clock to invalidate state. RAM contents
are logically discarded without physical erasure.

The future supervisor must bound stalls, cancel downstream work on
revocation and clear private state. The dispatcher must check handshake
order, verify records, and recheck session and policy before side effects.
The read-only status profile below exercises the application port.

## Reproduction

Run `make -j1 test-se-spi` for lint, both SPI modes, framing errors,
backpressure, interrupted reads, cancellation and Python co-simulation.
The Python test uses synthetic bytes on the actual simulated wires.
Cryptographic verification and live command execution remain separate.

Run `make -j1 timing-se-spi` for the standalone ECP5-85K speed grade 6
route, seed 1. It used 599 combinational cells, 122 flip-flops and three
block RAMs with 27.72 ns internal slack at 25 MHz. The estimated internal
limit was 81.41 MHz. The simulation covers SCK up to 2 MHz. Physical pin
timing, CDC review and the 10 MHz SPI product target remain open.

## Authenticated status

The [status endpoint](../rtl/se/quarc_se_status.sv) owns the channel
application port after mutual confirmation. Its supervisor must supply
Locked-only eligibility and a status grant specific to the authenticated
peer and session. The endpoint binds the SPI buffer to the current
nonzero channel handle. A handle change, disconnect or withdrawal gates
output immediately and invalidates the pending exchange on the next
clock. The supervisor must also revoke the channel to destroy its keys.

This profile accepts only opcode 15 with a 32-byte record and no external
AAD. The four plaintext bytes have the following meanings.

| Direction | Bytes in wire order | Meaning |
| --- | --- | --- |
| Request | `01 01 00 00` | Version 1, read status, two reserved zeros |
| Reply | `01 81 02 01` | Version 1, status reply, Locked, confirmed session |

The channel checks the record tag and sequence number before exposing
plaintext. The endpoint requires completion and an exact command match
before starting reply encryption. Only a completed ciphertext and tag
can reach the SPI transmit buffer. Invalid records and unknown commands
share the same rejection code. The response describes the admission
conditions for this command. It provides no firmware measurement or
attestation. The Python helper `read_status(link, session)` validates the
reply and closes the local session on error.

Run `make -j1 test-se-status` with Verilator and the Python dependencies
for [the channel](channel.md). The [host test](../tb/test_se_status.py)
negotiates through the existing simulation bridge, then drives SPI for
application records. The bench provides test credentials, entropy and
supervisor events. It uses the hardware admission gate with modeled
policy and lifecycle inputs. The handshake over SPI, trusted enrollment
and full SoC wiring remain separate work.

Run `make -j1 timing-se-status` to route the combined SPI and status
logic under the same ECP5 settings. It used 1,031 combinational cells,
460 flip-flops and three block RAMs with 26.08 ns slack at 25 MHz.
The channel, admission gate, processor and pad timing are outside this run.

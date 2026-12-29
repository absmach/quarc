# Private session packets

[quarc_session_packets](../rtl/crypto/quarc_session_packets.sv) connects
one [traffic key slot](session.md) to one [AES-256-GCM engine](gcm.md).
The wrapper has no traffic key output. Its inputs include private
agreement results and a trusted authentication decision. Keep these
signals, the grant and the packet interface behind an authorized
controller. This is a lab profile with unmasked cryptography.

## Contract

1. Apply cold reset across a rising edge. Present the slot inputs with
   `open_session && open_ready`. Wait for `active` or `open_error`.
   Every open requires **fresh directional keys**. Reopening with the
   same agreement results and transcript repeats the keys and permits
   old ciphertext to authenticate after receive state is cleared.
   The [peer proof](handshake.md) requires a trusted freshness source.
2. Present the current `requested_handle`, direction, lengths and RX
   metadata with `start && ready`. A stale handle, invalid receive IV or
   replay pulses `error` without starting GCM or spending a TX serial.
   Handle checks apply at admission. Keep the owner and grant stable
   for the entire transfer. Revoke grant before changing ownership.
3. For encryption capture `tx_iv` on `issued`. For decryption supply
   `rx_iv` and the full tag. Both IVs use four zero bytes followed by a
   big-endian 64-bit sequence number. Keys differ by direction. Each
   transmitter owns its sequence. The device TX counter survives a
   session change, cancellation and warm reset. Cold reset clears it.
   The top value is reserved in both directions. `exhausted` concerns
   TX allocation and `handles_exhausted` concerns opening another slot.
4. Follow the [packet stream contract](gcm.md#packet-contract). Send
   AAD first and authenticate any protocol framing as part of AAD.
   Hold stalled beats stable. Discard incomplete packets on cancellation.
   The caller owns watchdog and per-key usage limits.
5. Pulse `abort_op` across a clock edge to cancel one transfer. Assert
   `close_session`, withdraw grant or reset across an edge to cancel
   the whole session. Session teardown immediately masks data and
   packet status, so do not wait for a completion pulse. Keys clear on
   the edge. Keep clocking after reset or teardown for the quarantine
   RAM sweep. The default 4 KiB RAM takes 256 scrub clocks. Packet
   admission waits for the sweep even if another slot opens earlier.

## Receive ordering

Each fresh session starts with a receive floor of zero. Accept a serial
at or above that floor, allowing gaps for cancelled transmissions.
The single engine serializes decisions. Capture the proposed next floor
on admission and commit it on the first clock presenting verified
plaintext, even when the consumer stalls. For an empty packet, commit
on verified completion. A failed tag or cancellation before release
cannot advance the floor. Aborting after partial delivery cannot restore
an old serial. Once serial 2^64 − 2 is committed, no further receive
serial qualifies in that session.

## Evidence

```sh
python3 scripts/packet_vectors.py --check
make -j1 test-packets SIM=icarus
make -j1 test-packets SIM=verilator
make -j1 formal-session_packets formal-session formal-gcm formal-gcm_packets
make -j1 timing-packets
```

The [software peer](../scripts/packet_vectors.py) uses Python cryptography
HKDF and AESGCM. The [bench](../tb/tb_packets.sv) exercises two fresh
sessions using a four-block RAM. It checks ciphertext, tags, plaintext,
empty payloads, stale handles, forged high serials, gaps, replay after
partial delivery, saturation, cancellation, revocation and cleanup.
The [proof](../formal/session_packets.sby) retains the slot and packet
controllers and abstracts SHA, AES and GHASH. It checks admission,
inactivity, capture and monotonic receive floor updates. Arithmetic
interoperability is checked separately by simulation.

This packet bench starts from synthetic shared secrets. A separate
[handshake bench](handshake.md) exercises live agreement and a pinned
peer signature. Transport framing, board validation and physical
security qualification remain open.

The default 4 KiB wrapper routed out of context on ECP5-85K (CABGA381,
speed grade 6, seed 1, router1) at 56.53 MHz with 22.31 ns of slack at
25 MHz. It used 12,230 TRELLIS_COMB cells, 5,323 flip-flops, four
DP16KD blocks and no DSPs. This includes the traffic key slot, SHA-256,
AES-256, GHASH, packet RAM and replay controller. Agreement engines,
host transport and board I/O are excluded.

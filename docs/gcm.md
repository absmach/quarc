# Private AES-256-GCM packet engine

[quarc_gcm_packets](../rtl/crypto/quarc_gcm_packets.sv) shares one
[packet engine](../rtl/crypto/quarc_gcm.sv) between encryption and
decryption. The engine reuses the [AES core](../rtl/crypto/quarc_aes256.sv)
and [four-bit GHASH step](../rtl/crypto/quarc_ghash_step.sv) used by
[encrypted key records](key-record.md). Each instance has its own state.
The key-record format and its durable ticket allocator remain separate.

This optional SystemVerilog component has a private key input. Keep it
inside the trusted boundary. The [session wrapper](session-packets.md) supplies
private keys and enforces receive ordering. The [handshake bench](handshake.md) adds a pinned
peer signature. Transport framing remains open.
The implementation is unmasked. It has no side-channel qualification.

## Packet contract

The profile uses a 256-bit key, a 96-bit IV and a full 128-bit tag.
All byte streams are most significant byte first. `BlockBits` from 1
through 12 selects a private RAM of `2**BlockBits` 16-byte blocks.
The default is 256 blocks (4 KiB). Both byte counts are 16 bits.
AAD may span 0 to 65,535 bytes. Payload size must also fit in RAM.

1. Assert cold reset at power-up. After reset keep the clock running
   until the complete RAM sweep finishes. Hold a private grant for
   the transaction. Present direction, lengths and the corresponding
   directional key on the rising edge with `start && ready`. For
   decryption supply `rx_iv` and `expected_tag` on this same edge.
2. Transfer associated data first with `in_aad` high, then payload
   with it low. Transfer occurs on `in_valid && in_ready`. Assert
   `in_last` on the final beat of **each** nonempty section. Skip empty
   sections. Keep beats stable while stalled. Only the leading bytes
   of a short final beat are used. Lengths determine the number of
   valid bytes. GHASH authenticates ciphertext and both bit lengths.
3. Accept output on `out_valid && out_ready`. `out_bytes` gives the
   number of leading valid bytes. Unused lanes are zero. Encryption
   emits ciphertext followed by a tag beat with `out_tag` high.
   Decryption releases plaintext only after the full tag matches.
   `out_last` marks the final transfer. An authenticated empty
   decryption produces a completion pulse without any data beat.
4. Sample `done` or `error` for one cycle. Reject the entire packet
   on error, including any partially transmitted ciphertext. Grant
   loss and `abort_op` mask output immediately. A malformed section,
   failed tag or cancellation starts cleanup. Oversize requests fail
   before key capture. Reset cancels without a completion pulse.
   Keep the clock running for the full cleanup sweep before reuse.
   A trusted watchdog must abort a stalled transaction.

## IV ownership

Use independent directional keys. The transmit wrapper ignores any
receive IV during encryption. Capture `tx_iv` on the `issued` pulse
at request acceptance. The IV concatenates a trusted 32-bit domain
and the current 64-bit serial. The serial starts at zero and advances
on every accepted encryption, including an oversize request. The
all-ones serial is reserved. At exhaustion only decryption is available.
Receive requests never consume transmit serials.

Warm reset, grant withdrawal, errors and aborts cannot rewind the
serial. **Cold reset clears the counter.** Before allowing transmission
after cold reset, install a fresh independent transmit key or guarantee
a domain never previously used with that key. Use separate domains or
keys for concurrent transmitters. Session policy must enforce key usage
limits independently of counter exhaustion. The primitive
`quarc_gcm` accepts caller-supplied IVs directly and requires an external
allocator. Neither interface detects replay of a valid incoming packet.

## Reproduction and limits

Run from the repository root. The independent Python check requires
`cryptography`. Both simulators use the checked-in public fixture.

```sh
python3 scripts/gcm_vectors.py --check
python3 scripts/key_record_vector.py --check
make -j1 test-gcm test-key-record SIM=icarus
make -j1 test-gcm test-key-record SIM=verilator
make -j1 formal-gcm formal-gcm_packets
make -j1 build/gcm.json
make -j1 timing-gcm
```

The [bench](../tb/tb_gcm.sv) compares 21 packet pairs with Python
AESGCM, including all partial-block lengths, empty sections and a full
4 KiB payload. It tests dirty padding, framing errors, altered tags,
payload and AAD, backpressure, interrupted output, reset, grant loss,
oversize requests, serial consumption and RAM cleanup.

The [controller proof](../formal/gcm.sby) treats AES results, completion
timing and GHASH arithmetic as arbitrary. It checks release gating,
stall stability, key and data register clearing and entry to the scrub
sequence. The [counter proof](../formal/gcm_packets.sby) allows arbitrary
engine readiness and checks monotonic allocation and saturation.
The arithmetic is tested against reference outputs separately.

ECP5 synthesis of the default `quarc_gcm` reported 6,353 LUT4s,
2,228 flip-flops and four DP16KD blocks. This excludes the serial
wrapper, session service and transport. No routing or board measurement
has established timing at 25 MHz.

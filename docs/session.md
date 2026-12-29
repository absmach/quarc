# Private traffic key slot

[quarc_session](../rtl/crypto/quarc_session.sv) is an optional,
single-session Crypto component. It derives and retains a device transmit
key and receive key. The only key output is for a trusted packet engine.
Keep the entire interface inside the trusted boundary, including the
request and direction signals. A handle identifies a generation of this
slot. Possession of that number conveys no authority.

## Provisional derivation profile

The lab fixture uses [HKDF-SHA-256](https://www.rfc-editor.org/rfc/rfc5869.html#section-2)
with a default all-zero salt. The following concatenations are byte strings.

```text
IKM = ML-KEM-768 secret (32 bytes) || X25519 result (32 bytes)
PRK = HKDF-Extract(zeros(32), IKM)
info = ASCII("Quarc traffic v1") || transcript (32 bytes) || direction (1 byte)
key = HKDF-Expand(PRK, info, 32)
```

Direction 0x01 goes from device to peer and 0x02 from peer to device.
The peer reverses its local transmit and receive assignments. The HKDF
block counter follows the direction byte. Each expansion starts at 0x01.
Byte zero is in bits 7 through 0 for each ML-KEM share and the X25519
result, and in bits 255 through 248 for the transcript hash and AES key.

This format exercises the hardware before protocol review. It does
not implement a Noise handshake. A trusted controller must authenticate
the peer and bind roles, protocol version, suite, identities, freshness,
public keys and KEM ciphertext to one canonical transcript. The [peer proof experiment](handshake.md) exercises one candidate
encoding. Key confirmation and authenticated failure handling remain open. Deriving
keys alone cannot establish that the peers agreed on the same secrets.

## Integration contract

1. Apply cold reset (`por_n=0`) across a rising edge before use.
   Keep the grant asserted throughout the authorized session. The caller
   must stage both private results from the same exchange, since the
   agreement engines can complete on different cycles.
2. Pulse `start` when `ready` is high. Present both ML-KEM shares,
   the [X25519](x25519.md) result, transcript hash, both valid bits and
   the trusted authentication decision on that edge. A missing approval,
   missing result or zero X25519 value pulses `error` without allocation.
   Erase any upstream staging after capture. The slot combines the shares
   internally. Both derivation and storage are unmasked.
3. Wait for `active`. The handle stays zero until both keys are present.
   A new start while busy or active is ignored. For a packet, drive
   `request`, `requested_handle` and `decrypt` together. Only a matching
   active request produces `key_valid` and a private key. The
   [packet wrapper](session-packets.md) gates acceptance on that signal,
   samples the direction and cancels in-flight work on revocation.
4. Closing the session, losing grant or asserting either reset immediately
   hides both outputs. Hold the condition across an edge to erase the
   slot and SHA state. A 64-bit counter spends one handle on every
   accepted derivation, including interrupted operations. It survives
   warm reset and stops allocating at saturation. Only cold reset can
   restart numbering. Flush all old requests and require fresh handshake
   material on cold boot. The handle is neither a packet nonce nor a
   persistent replay defense.

## Evidence

```sh
python3 scripts/session_vectors.py --check
make -j1 test-session SIM=icarus
make -j1 test-session SIM=verilator
make -j1 formal-session
make -j1 timing-session
```

The [bench](../tb/tb_session.sv) matched five key pairs generated with
Python cryptography, varying each secret, the transcript and the share
mask. Both simulators completed derivation in 858 clocks (34.32 µs at
25 MHz), using one private SHA-256 engine for 13 compression blocks.
The bench also checks rejected inputs, interrupted derivation, stale
handles, closing, grant loss, warm reset and clearing of working state.

The [inductive proof](../formal/session.sby) abstracts hash completion
and results. It checks access gating, reset and cancellation, key
stability, authorization on admission, monotonic allocation and saturation.
The reference tests check the actual arithmetic.

The standalone ECP5-85K route (CABGA381, speed grade 6, seed 1, router1)
used 5,212 TRELLIS_COMB cells, 2,901 flip-flops, no block RAM and no
DSPs. It reported 61.28 MHz with 23.68 ns slack at 25 MHz. This excludes
the agreement engines, packet engine, controller and board I/O.

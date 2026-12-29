# QuarcH02 authenticated channel

[quarc_channel_service](../rtl/crypto/quarc_channel_service.sv) is a
CPU-independent evaluation top for one volatile session. It connects
the [channel controller](../rtl/crypto/quarc_channel.sv), an exclusive
[ephemeral ML-KEM adapter](../rtl/crypto/quarc_channel_kem.sv) and the
[managed ML-DSA signer](managed-sign.md). There is no raw session key
port on the service. This profile is experimental. It does not implement
Noise or TLS and has no interoperability claim with either protocol.

## Hardware configuration

The service targets define `QUARC_CHANNEL_SHARED` and
`QUARC_SIGN_LANE_XOF`. Peer verification borrows the managed signer's
ML-DSA verifier while the signing slot is loaded and idle. The verifier
erases its workspace before another operation. The managed signer
checks its own response separately before release. Both operations
share the lane-serial SHAKE datapath. The two checks therefore have
common hardware fault risk. The profile is separate from the
`QUARC_SIGN_AUTH` supervisor build.

The KEM binding, signed transcript and HKDF use one SHA-256 compression
engine in sequence. An owner receives the digest only in its assigned
phase. The engine is cleared between phases and after derivation.
The random generators have separate private hash state.

The [ownership proof](../formal/channel_sign.sby) checks exclusive
SHAKE ownership, response gating, release only after the signer's
own verdict, and cancellation of an interrupted borrow. The arithmetic
cores are abstract. The default QuarcH01 controller retains a dedicated
verifier. The application cannot select a profile at runtime.

## Provisioning and ownership

* Apply cold and client reset across a rising edge. Hold the trusted
  owner, lifecycle, policy and grant signals as required by the managed
  signer. Use a valid locked policy, confirmed boot, a nonzero owner and
  explicit generation and signing permissions. A change of owner or
  policy requires revocation. Keep the application port private.
* Generate the volatile signing identity with `generate_i` on
  `generate_ready`. Once `key_valid` is set and the signer is idle,
  read the 1,952 public bytes with the synchronous public address port.
  Enrollment must authenticate this key out of band. Set `device_id`
  to the first 32 bytes of SHAKE256 of this public key. Configure
  `pinned_signer` in the same way for the authorized peer's ML-DSA-65
  key. Never take either pin from an unverified incoming request.
  The peer must verify the device signature against its enrolled key.
  A reset or destructive signer cancellation requires reenrollment.
* Provide separate accepted samples to the X25519 random generator,
  the identity signer and the KEM service. A shared physical source must
  arbitrate requests and deliver each sample once. The channel consumes
  eight words from the [conditioned HMAC_DRBG](crypto-random.md) for
  each scalar, first word at bits 255 through 224. Session close does
  not rewind the generator. Seed and reseed quality, independent raw
  streams and startup health remain physical integration requirements.
  Any entropy alarm cancels access. Do not recover with repeated seeds.

## Exchange

Each transfer uses a rising edge with valid and ready asserted. Keep
the offered data stable across stalls. The fixed lengths below are
part of this profile. Use the same byte order for hashing and sending.

1. Pulse `begin_exchange` on `available` with the two trusted pins and
   the peer's X25519 public key. X25519 ports use byte zero in bits
   7 through 0. Pins and SHA-256 digests are MSB first. The core captures
   these inputs and the private KEM service generates an ephemeral key.
2. Transfer 296 ML-KEM public words to the peer and 272 ciphertext words
   back. Within each 32-bit word the low byte travels first. The hash
   engine consumes the same accepted words as the KEM and peer ports.
   It computes SHA-256 over the device ID (32 bytes), public key (1,184)
   and ciphertext (1,088), in that order. Stalled words are never counted
   twice. No external digest or decapsulation result enters the service.
3. With `challenge_valid`, capture the challenge number and device X25519
   public key. Compute the transcript hash H as SHA-256 over these 144 bytes.

   | Offset | Length | Field |
   | ---: | ---: | --- |
   | 0 | 8 | ASCII QuarcH02 |
   | 8 | 8 | Device challenge counter, big endian, starting at 1 |
   | 16 | 32 | Pinned peer signer ID |
   | 48 | 32 | Device ID and KEM binding from step 2 |
   | 80 | 32 | Device X25519 public key in RFC byte order |
   | 112 | 32 | Peer X25519 public key in RFC byte order |

4. Send the peer ML-DSA public key and signature (1,952 + 3,309 bytes)
   using the proof port. Sign H with pure ML-DSA-65 and empty context.
   The [proof controller](handshake.md) checks the actual verifier's
   signer ID against the captured pin. On success it completes X25519
   agreement and supplies both private results and H to the
   [HKDF slot](session.md). A zero X25519 result fails.
5. The managed device signer signs the 40 bytes ASCII QuarcD02 followed
   by H using pure ML-DSA-65 and empty context. It checks its own signature
   before streaming 3,309 bytes on the response port. The peer must check
   the signature length, role label, transcript and enrolled identity.
6. Both parties derive the directional keys using the slot profile with
   H as transcript. For confirmation, use AES-256-GCM with empty plaintext,
   empty AAD and the full 16-byte tag. Verify the device's `finish_tag`
   with its TX key and the supplied 96-bit `finish_iv`. The device spends
   a TX serial and retains the counter across sessions. Send the reciprocal
   tag on `confirm_valid && confirm_ready` using the device RX key and
   all-zero IV. The first peer application serial must be at least one.
7. Only `connected` publishes a handle or enables application packets.
   Follow the [packet contract](session-packets.md). The peer must
   retain the device finish serial as already consumed, enforce receive
   ordering, and never deliver confirmation records as commands. Do not
   authorize an operation from an intermediate challenge or a signature
   alone. The peer can wait for an authenticated application response
   before assuming its confirmation was accepted.

## Failure and review boundaries

The default negotiation deadline is 2^26 clocks (about 2.68 seconds
at 25 MHz) for the entire exchange after admission. The signer may
take a variable number of attempts. A timeout fails closed. Set a
system budget for the chosen entropy rate, transport and signer.
A separate application watchdog must abort stalled packets. Observe
`failed` during negotiation and `error` for an application packet.
Discard incomplete responses. Reset, revocation or close cancels the
session. Keep clocks running for private memory sweeps. Closing during
a signature invokes a registered signer wipe. The service's `wiped`
output reports the signer only, not a global memory wipe acknowledgment.

This is an engineering review of a new profile. Its role separation,
pinned identities, transcript coverage, confirmation order and replay
state are explicit here for independent review. The binding uses the
context facility of [HKDF](https://www.rfc-editor.org/rfc/rfc5869.html#section-3.2).
The design reserves records under traffic keys for confirmation.
[TLS 1.3 Finished](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.4)
uses a separate finished key. Review the confirmation construction,
hybrid combiner, channel binding, key usage limits and state machine
before freezing any wire format. No independent protocol review,
physical entropy qualification, fault testing or side-channel
qualification has been completed. The private datapath includes
unmasked operations. The lab identity is volatile. Persistent identity,
trusted enrollment, host framing and command authorization belong to
the SE integration.

## Reproduction

```sh
make -j1 check-channel-peer SIM=verilator
make -j1 formal-channel_sign formal-channel_kem formal-channel formal-handshake formal-session formal-session_packets formal-gcm formal-gcm_packets
make -j1 timing-channel
make -j1 area-channel-service timing-channel-service
```

The [bench](../tb/tb_channel.sv) uses deterministic public test sources,
a four-block packet RAM and a 23-bit timeout. The
[reference peer](../scripts/channel_peer.py) uses Python cryptography
(tested with 51.0.1) and the generated private KEM fixture. It re-derives
the KEM, signing and X25519 test keys and verifies the device signature
captured from RTL. It also checks both confirmation values and generates
the encrypted command. Running the script without arguments replaces
the public test fixture with a fresh randomized peer signature.

The [channel proof](../formal/channel.sby) abstracts the private engines
and checks the controller's transfer conditions, authorization gates,
completion sequence, timeout and scalar clearing. Separate proofs cover
the peer gate, key slot, replay floor, authenticated release and transmit
allocator. These control proofs do not establish cryptographic security.

The [adapter proof](../formal/channel_kem.sby) models arbitrary private
KEM responses. A result requires exactly 296 public and 272 ciphertext
transfers, followed by completion. It checks stalled public words and
isolation after enable loss. The top holds enable low during cold reset.

The five full-service Verilator runs covered a valid exchange through
decryption of `ping`, a one-bit error in the peer confirmation tag,
interruption during peer verification, cancellation during device signing
and a peer stalled on its first public word. The successful run took
5,726,213 clocks (229.05 ms at 25 MHz) including identity
generation, test stalls, a command and grant withdrawal. This is a
single deterministic test case, not a bound on signing time.

## ECP5 integration measurements

The complete service uses a default 4 KiB packet quarantine and 26-bit
deadline. The measurement includes the volatile ML-KEM key store,
managed identity generation and signing, peer verification, X25519,
random generators, transcript hashes, traffic slot, AES-GCM and control.
It excludes physical entropy sources, policy storage, transport,
application logic, processor, firmware and board I/O.

| ECP5-85K resource | Dedicated peer verifier, parallel SHAKE | Shared verifier and lane-serial SHAKE | Also sharing SHA-256 | Available |
| --- | ---: | ---: | ---: | ---: |
| TRELLIS_COMB | 85,270 | 71,547 | 68,139 | 83,640 |
| TRELLIS_FF | 36,159 | 31,385 | 29,833 | 83,640 |
| DP16KD | 71 | 63 | 63 | 208 |
| MULT18X18D | 30 | 26 | 26 | 156 |

The first run exceeded capacity by 1,630 logic cells. Verifier sharing
and lane-serial SHAKE saved 13,723 cells. Sharing SHA-256 saved another
3,408 and left 15,501 free after packing. The five service simulations
retained the same cycle counts across the SHA-256 change. The timing target uses CABGA381 speed grade 6,
seed 1, HeAP beta 0.55, parallel refinement and router2 alternate weights.
The separate `timing-channel` target excludes the KEM and managed signer
and uses the dedicated peer verifier.

**25 MHz remains open.** The full shared service reached legal placement
and finished 42 refinement iterations. The estimated post-placement
frequency was 21.78 MHz. Routing started with 3,653 overused wires,
reached a minimum of 903 on pass 14 and still had 1,373 on pass 74.
We stopped after 60 passes without a new minimum. There is no routed
frequency, deployable bitstream or board timing result for this service.

The measured run combined placement and routing. The build now saves
placement, estimated SDF and the placement log before starting routing.
Run `make -j1 path-channel-service` to identify paths exceeding 40 ns
and `make -j1 timing-channel-service` to route from that placement and
collect congestion maps. Check the critical endpoints and high-density
regions together before choosing a pipeline or floorplan change. The
checkpoint flow was smoke-tested with a small synchronous design. The
original combined run did not save a reusable placement.

# QuarcH01 peer authentication experiment

[quarc_handshake](../rtl/crypto/quarc_handshake.sv) drives the private
opening ports of [quarc_session_packets](session-packets.md). It checks
a pinned peer's ML-DSA-65 signature, performs X25519 and delivers the two
ML-KEM shares, X25519 result and transcript digest on one clock edge.
The [integration bench](../tb/tb_handshake.sv) wires these blocks to the
volatile private ML-KEM engine. This profile is for interoperability
testing before protocol review. It does not implement Noise IK.

## Trusted inputs and lifecycle

* Use the same clock, cold and warm resets, grant and close signals for
  both components. Sample `start` with `ready`. The trusted controller
  supplies an ephemeral device scalar, the peer X25519 coordinate, the
  configured signer pin, two shares from a successful decapsulation and
  the matching KEM binding. Assert `fresh_scalar` and `kem_result` only
  for an authorized transaction. Clear the upstream copies after capture.
* The KEM binding is SHA-256 over the exact 1,184 public key bytes followed
  by the 1,088 ciphertext bytes accepted for this decapsulation. The
  controller must compute this from trusted observations of the key and
  ciphertext. The lab bench supplies it from a checked fixture. Accepting
  a peer-supplied digest in its place would break the binding.
* The signer pin is the first 32 bytes of SHAKE256 over the authorized
  ML-DSA-65 public key. An all-zero pin is disabled. Pins and digests are
  MSB first. X25519 ports and KEM shares use byte zero in bits 7 through
  0. Keep all private inputs and opening wires off host and CPU buses.
* A 64-bit challenge number advances on admission, including attempts
  cancelled later. The first is 1. Saturation prevents further admission.
  Only cold reset can restart numbering. A trusted source must provide
  a fresh scalar for **every** attempt, especially across cold resets.
  The freshness strobe is an assertion by that source. This block cannot
  detect reuse of random material on its own.

## Signed bytes

After local X25519 public key generation, the controller computes SHA-256
over the following fixed 144 bytes. No length prefixes or terminators
are added. QuarcH01 fixes the suite and assigns the signature to the peer.

| Offset | Bytes | Value |
| ---: | ---: | --- |
| 0 | 8 | ASCII QuarcH01 |
| 8 | 8 | Challenge number, big endian |
| 16 | 32 | Configured peer signer pin |
| 48 | 32 | KEM binding |
| 80 | 32 | Device X25519 public key in RFC byte order |
| 112 | 32 | Peer X25519 public key in RFC byte order |

Capture the challenge number and device public key during
`challenge_valid`. The peer uses pure ML-DSA-65 with an empty context
to sign the 32 digest bytes. Send 1,952 raw public key bytes and 3,309
signature bytes on `proof_valid && proof_ready`. Hold a stalled byte
stable. The controller supplies the digest internally. Stop on error
or cancellation. The trusted caller must time out stalled exchanges.

Only successful verification with a matching signer ID starts private
X25519 agreement. The same scalar used for the public key supplies this
operation. A zero result fails. The private opening pulse is consumed
directly by the [slot](session.md). Wait for the packet wrapper's
`active` and handle before packet submission. A failed handshake pulses
`error` and clears staging by the next edge. Close, reset or grant
withdrawal immediately suppresses outputs and clears staging on an edge.
Keep the clock running for the [X25519 memory erase](x25519.md#contract)
and wait for `ready` after reset or cancellation.

## Scope of this fixture

The [QuarcH02 channel](channel.md) extends this proof controller with
stream binding, internal scalar generation, a managed device signature,
confirmation and a negotiation timeout. The original QuarcH01 test
retains its fixed binding and scalar for regression coverage.

In QuarcH01 peer authentication is one-way. Device authentication, explicit key
confirmation and authorization of application traffic remain open.
Do not treat slot activation as proof the remote endpoint has the keys.
The experiment also needs a trusted KEM stream binding, a live entropy
source, owner and lifecycle integration, timeout policy, a reviewed wire
protocol and physical qualification. The arithmetic path is unmasked
after share recombination. No combined FPGA timing claim is made.

## Reproduction

```sh
make -j1 test-handshake SIM=verilator
make -j1 formal-handshake
python3 scripts/handshake_peer.py --check
```

The simulator reads the checked-in public proof fixture. The optional
[peer check](../scripts/handshake_peer.py) uses the generated
`kat/kem_private.mem` and Python cryptography (tested with 51.0.1).
It independently reconstructs the deterministic KEM key pair,
decapsulates the test ciphertext, performs X25519, verifies the signed
digests and derives the AES-GCM command. Running without `--check`
regenerates randomized signatures. All fixture keys are public test data.

The [formal check](../formal/handshake.sby) abstracts the three arithmetic
engines. It proves admission and challenge counter properties, that a
matching successful verifier response precedes private agreement,
and gating of the private handoff during cancellation. Simulation
checks the algorithms and the complete byte stream.

Verilator decrypted the four-byte peer command after live ML-KEM key
generation and decapsulation, local X25519 public key generation, pinned
signature verification, X25519 agreement and HKDF. It rejected a missing
freshness indication, a proof replayed under the next challenge and a
valid signature from a different key over the current transcript. It
also checked cancellation during public key generation.

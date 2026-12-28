# Managed ML-DSA-65 signing

The [managed service](../rtl/crypto/quarc_managed_sign.sv) wraps one
[volatile signing slot](mldsa-sign.md), the private SHA-256 conditioner
and HMAC_DRBG, and a separate [verification instance](mldsa-verify.md).
The [file list](../rtl/crypto/quarc_managed_sign.f) builds a standalone
SystemVerilog top. The SE and board images have no command path to it.

## SHAKE configurations

The default `SharedXof=0` keeps separate SHAKE engines in key generation,
signing and verification. With `SharedXof=1`, one SHAKE engine serves the
same three operations sequentially. The arithmetic workspaces remain
separate. Neither mode changes the external request or response protocol.

In shared mode the service selects the key generator until its slot is
valid. It selects the signer for message intake and signature capture,
then the verifier for replay and checking. Unselected clients receive
zero. Outside these phases the service clears the SHAKE sponge and
permutation, including at the boundary between signing and checking.
Private byte buses in the internal `*_core` modules carry sensitive data.
Keep these modules inside their wrappers and away from host or debug
ports. The standalone public interfaces are unchanged.

Sharing adds a common hardware dependency between signing and checking.
The separate verifier still independently processes the message and
signature, but a SHAKE hardware fault could affect both computations.
Choose the dedicated mode where a separate permutation is required.

## Trust boundary

A trusted supervisor drives policy, lifecycle, caller identity and all
permissions. A host must never set those fields directly. The supervisor
authenticates the requester and decides whether the particular message
and signing domain are authorized. The engine cannot recognize a forged
supervisor signal or decide the meaning of arbitrary message bytes.

1. Supply a valid Locked policy and matching Locked lifecycle, both 2,
   with confirmed boot, no faults or transition, a nonzero `owner_i` and
   continuous `grant_i`. Keep the same owner and session grant while the
   slot exists. Changing either retires the key.
2. Assert `generate_grant_i` through generation and pulse `generate_i`
   on `generate_ready`. The service consumes raw words on
   `raw_valid && raw_ready`. Startup uses 64 words in two batches.
   The signer consumes eight conditioned generator words for the key
   and eight more per signature. A raw health failure faults the service.
3. Read the public key in the loaded state with a synchronous byte
   address. Wait for key validity and finish reads before requesting
   signing. The internal verifier owns this port during checking.
4. Hold `sign_grant_i` from acceptance through the last output transfer.
   Present the byte count before testing `sign_ready`. Pulse `sign_i`
   when ready. Simultaneous generation and signing requests are declined.
   The service supports pure ML-DSA-65, empty context and 0 to 4,096
   message bytes. The cap bounds private replay RAM. For nonempty inputs
   use `message_valid && message_ready` and mark only the final byte
   with `message_last`. A stalled transfer requires a platform watchdog.
5. The signer sends its candidate into private RAM. The verifier reads
   the public key, the buffered candidate and the captured input bytes.
   Only a positive verdict followed by verifier cleanup enables output.
   Consume 3,309 bytes using `signature_valid && signature_ready` and
   check `signature_last`. Discard partial results on cancellation.
   The service clears message and signature RAM before the next request.
6. On denial, verification failure, packet parity error, entropy failure
   or signer fault, the service blocks output and latches `fault`.
   Assert `wipe_i` across a rising edge to clear the alarm and retire
   the slot. The clock must continue until `wiped` indicates completion.
   A held wipe keeps commands disabled while allowing the erase to finish.
   Reset also retires the slot. This volatile service has no recovery
   or private key export operation.

The verifier uses `ScrubWorkspace=1` to overwrite its packet and arithmetic
storage after every verdict or cancellation. The default public verifier
retains its original ready timing. The checker uses the same algorithm
implementation as public verification. RAM parity is checked during both
verification and output reads. Parity cannot detect all changes after
verification. Common logic faults, physical leakage and active fault
resistance remain unqualified. The raw source still needs physical
qualification.

## Reproduction

```sh
make -j1 test-managed-sign SIM=verilator
make -j1 test-managed-sign-openssl SIM=verilator
make -j1 test-managed-sign-equivalence SIM=verilator
```

The [bench](../tb/tb_managed_sign.sv) drives a deterministic raw counter
for simulation only. The [OpenSSL check](../scripts/managed_sign.py)
independently reconstructs the seed from the Python conditioner and DRBG,
compares the public key, then verifies the signature over bytes 0 through
15. Production must never use this test source.

Verilator passed the managed transaction and denied release after a
parity-preserving change to the stored signature of an empty message.
The same bench checked owner changes, missing grants, lifecycle mismatch,
length limits, entropy failure and erasure. OpenSSL verified the released
signature.

The equivalence target compares both simulated public keys and signatures
byte for byte under identical input and checks both with OpenSSL. This is
a regression for the fixed test cases. The shared bench also checks
exclusive ownership, inactive responses and sponge clearing.

## ECP5 capacity and timing

Yosys 0.72+34 and nextpnr-ecp5 0.11.1-218 targeted ECP5-85K CABGA381,
speed grade 6, seed 1 and 25 MHz. Both builds use the same RTL revision.
The experiment excludes board I/O, the raw entropy source, the host
interface, Ibex and the rest of the SoC.

| Packed resource | Dedicated | Shared | Available |
|---|---:|---:|---:|
| TRELLIS_COMB | 46,437 | 31,349 | 83,640 |
| TRELLIS_FF | 19,016 | 12,558 | 83,640 |
| DP16KD | 31 | 31 | 208 |
| MULT18X18D | 12 | 12 | 156 |

Sharing saves 15,088 combinational cells (32.5%) and 6,458 flip-flops
(34.0%). It leaves the polynomial banks and multipliers unchanged. The
[area report](../scripts/managed_sign_area.py) groups Yosys cells by
retained name after flattening. Attribution is approximate because
synthesis can optimize across module boundaries. The LUT4 counts precede
packing and exclude dedicated carry logic.

| Logic group | Dedicated LUT4 | Shared LUT4 | Dedicated FF | Shared FF |
|---|---:|---:|---:|---:|
| Key generation | 10,035 | 4,448 | 4,522 | 1,289 |
| Signing | 16,639 | 5,987 | 6,459 | 3,230 |
| Verification | 8,873 | 2,375 | 3,817 | 588 |
| Conditioner and DRBG | 6,017 | 6,015 | 4,151 | 4,151 |
| Shared SHAKE | 0 | 7,588 | 0 | 3,229 |
| Other | 423 | 530 | 67 | 71 |
| Total | 41,987 | 26,943 | 19,016 | 12,558 |

The dedicated SHAKE instances are counted in their three clients.
Together their names account for 23,791 LUT4 and 9,687 flip-flops.

### Routed result

**The shared service met 25 MHz in an out-of-context ECP5-85K route.**
The seed-1 run used HeAP beta 0.55, placement refinement and router1.
The dedicated build has no completed route.

| Profile | Refined placement estimate | Routed Fmax | Critical path | Slack at 25 MHz |
|---|---:|---:|---:|---:|
| Shared SHAKE | 30.39 MHz | 28.36 MHz | 35.26 ns | +4.74 ns |

The longest register path runs from the polynomial memory output
`signer.poly.mem.0.0.DOB0` to the signer's rejection flag. It includes
19.21 ns of logic and 16.05 ns of routing. These results cover one
placement seed. Board clocking, I/O timing and whole-SoC timing still
require separate validation.

```sh
make -j1 area-managed-sign area-managed-sign-shared
make -j1 timing-managed-sign-shared
```

The timing target saves `build/managed-sign-shared-refined.json` after
placement. A retry reuses this checkpoint unless the synthesized design
changes. The clock check reads `build/managed-sign-shared-route.json`.
Inspect `build/managed-sign-shared-route.log` for the critical path.

Earlier runs skipped refinement. Placement estimated 25.09 MHz dedicated
and 26.90 MHz shared. Two attempts to route the unrefined shared layout
received SIGTERM. A router2 trial reached 228 overused wires before
conflicts rose to 618 at iteration 20. The `place-managed-sign-shared`
and `timing-managed-sign-shared-quick` experiments keep their artifacts
separate from the refined result.

# Managed ML-DSA-65 signing

The [managed service](../rtl/crypto/quarc_managed_sign.sv) wraps one
[volatile signing slot](mldsa-sign.md), the private SHA-256 conditioner
and HMAC_DRBG, and a separate [verification instance](mldsa-verify.md).
The [file list](../rtl/crypto/quarc_managed_sign.f) builds a standalone
SystemVerilog top. The SE has no host command path to it. The optional [ULX3S
signing fixture](guides/ulx3s-crypto.md#combined-kem-and-signing-fixture)
uses a fixed internal client. An explicit wipe stops the deadline counter
and blocks outputs through the service wipe input while retaining the
owner grant. Independent authorization loss still triggers denial.

The [combined Crypto reference SoC](#combined-routed-timing) met the 25 MHz
target on one out-of-context ECP5-85K route with shared PMP comparisons.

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
speed grade 6, seed 1 and 25 MHz. These standalone measurements predate
the [compact random generator](crypto-random.md#compact-implementation).
The combined results below cover both generator revisions.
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

## One-shot authenticated signing

The optional [supervisor](../rtl/crypto/quarc_sign_supervisor.sv)
authenticates one fixed-size request and grants exactly one volatile
key generation and one signature. The [authenticated SoC profile](#authenticated-crypto-soc) connects this
controller to the existing Crypto fabric. The ULX3S lab controller still
supplies its own grants. The evaluation protocol below is local to this profile.

### Authority and freshness

The platform must supply a protected, nonzero 32-bit owner, a nonzero
256-bit authority fingerprint and a fresh nonzero 256-bit challenge.
The fingerprint is the first 32 bytes of SHAKE256 of the authorized raw
ML-DSA-65 public key. Reserve this authority key for this protocol.
The platform must issue a unique challenge per transaction across
devices and resets, publish it to the authority and retire it on every
outcome, including a reset or canceled transaction. A repeated challenge
under the same authority and owner can make a previous proof valid again.

Hold grant low for at least one rising edge after reset and between
transactions. Wait for the service to erase, then assert grant with
confirmed boot, matching Locked policy and lifecycle, no transition and
no faults. Keep the protected inputs stable through completion. A host
must have no write path to them. Authorization covers only this operation
and payload. It does not create a reusable session, authenticate the
transport or establish the device's identity.

### Byte contract

Both signatures are pure ML-DSA-65 with an empty context. The 56-byte
message is assembled in RTL. All fields are most significant byte first.

| Offset | Bytes | Contents |
|---:|---:|---|
| 0 | 4 | ASCII `QSA1` for authority approval, `QSR1` for the response |
| 4 | 4 | Protected owner |
| 8 | 32 | Platform challenge |
| 40 | 16 | Payload captured on `start_i && ready_o` |

1. Supply the payload and start. Send the authority public key (1,952
   bytes) and its request signature (3,309 bytes) on `valid_i && accept_o`.
   Assert `last_i` on byte 5,261 only. Keep stalled data and framing stable.
2. The empty slot lends the verifier and shared lane-serial SHAKE to
   the supervisor. The verifier checks the locally assembled request
   and returns the fingerprint of the key it actually consumed. A valid
   signature and a matching anchor are both required. Generation waits
   for verifier cleanup. The same verifier later checks the response.
3. Collect the ephemeral public key followed by the signature on
   `valid_o && accept_i`. Check `last_o` on byte 5,261. Public key bytes
   come first and may be visible before signing completes. Discard the
   entire packet unless `done_o` confirms cleanup. Verify the response
   using the returned public key. A party can generate a different key
   and sign a response itself, so this packet alone cannot attest a device.
4. Drop grant after completion or failure. A held grant cannot authorize
   another request. On revocation, discard any partial packet immediately.
   `wiped_o` reports managed-service cleanup. The wrapper clears the
   captured transcript on grant withdrawal or reset. The default watchdog
   covers the entire request, including stalls, for 2^26 clocks.

### Reproduction

```sh
make -j1 test-sign-supervisor
make -j1 area-sign-supervisor
make -j1 timing-sign-supervisor
```

The [OpenSSL peer](../scripts/sign_supervisor.py) generates a temporary
authority key and verifies the returned signature. Only public test
material goes to disk. The [bench](../tb/tb_sign_supervisor.sv) checks
framing, a changed proof, fingerprint, challenge and payload, an owner
change, a stalled proof with a 24-bit test deadline, backpressure, a
held grant and lifecycle revocation while the public key is stalled.
It checks that rejected requests never start key generation and that
the signing slot is erased after revocation.

The ECP5-85K out-of-context pack used Yosys 0.72+34 and nextpnr
0.11.1-218-g0989c9d4. Both profiles use lane-serial SHAKE.

| Packed resource | Managed signer | With supervisor |
|---|---:|---:|
| TRELLIS_COMB | 18,168 | 21,092 |
| TRELLIS_FF | 9,018 | 9,989 |
| DP16KD | 31 | 31 |
| MULT18X18D | 12 | 12 |

The net increase was 2,924 logic cells (16.1%) and 971 flip-flops.
The supervisor shares the verification datapath and adds no block RAM
or multipliers. This measurement excludes platform authority storage,
challenge generation, entropy collection and transport.

Seed 1 routed at **34.51 MHz** with **11.02 ns** setup slack at 25 MHz
on ECP5-85K CABGA381 speed 6 using router2 alternate weights. This
out-of-context result covers the supervisor and managed signer only.
The ULX3S combined image still uses its fixed internal controller.

## Authenticated Crypto SoC

`crypto-sign-soc-auth-fetch` connects the supervisor to the Crypto SoC
with registered fetch, shared PMP comparisons and the lane-serial signer.
It keeps the ML-KEM APB mailbox and the two independent entropy paths.
The signing interface replaces direct generation and signing grants with
the request and response streams described above. Only the trusted fabric
may drive the following inputs.

| Protected input | Platform responsibility |
|---|---|
| `sign_sealed` | Assert once the complete bundle is valid. Hold until cold reset. |
| `sign_owner` | Nonzero 32-bit identity authorized for this operation. |
| `sign_anchor` | Authority fingerprint from protected storage. All-zero and all-one values are rejected. |
| `sign_nonce` | Nonzero 192-bit prefix unique to this device and cold boot. |
| `sign_revoke` | Permanently disable this binding until cold reset. Persist retirement outside the reset domain. |
| `sign_access` | Raise for one exchange after boot confirmation in Locked state. Lower for at least one clock between exchanges. |

The [authority controller](../rtl/crypto/quarc_sign_authority.sv) pins the
first valid sealed bundle. A change to a pinned field or loss of the seal
immediately blocks access and latches retirement. The binding and counter
survive CPU resets, grant loss and abort. A cold reset clears both.
The platform must supply a new prefix whenever the cold domain resets,
including clock lock loss. A repeated prefix can repeat challenges.
The interface assumes protected provisioning and a unique prefix source.
It does not implement a physical OTP backend or authenticate provisioning.

Each accepted access window consumes the next 64-bit sequence number
before publishing `sign_challenge` as the prefix followed by that number,
starting at one. The sequence stops at its maximum. The counter provides
uniqueness within a boot and is predictable. Do not use it as secret
randomness. Public clients must wait for `sign_ready`, sample the
challenge, obtain the authority proof and transfer the request. A stale
proof must fail even if owner and payload are unchanged. Lower access
after completion, denial or interruption. A held request cannot revive
when authorization returns.

```sh
make -j1 formal-sign-authority formal-auth-fetch
make -j1 area-pmp-mask
make -j1 test-crypto-sign-soc-auth-fetch-openssl
make -j1 area-crypto-sign-soc-auth-fetch
make -j1 timing-auth-fetch
```

The formal harness checks monotonic issuance, stable grants, isolation,
pinning and sticky retirement within a cold boot. The cover traces reach
a second grant and a retired authority after a live grant. The testbench
uses a fixed simulation prefix for the OpenSSL fixture. Never deploy it.

The integrated simulation booted Ibex with the locked PMP map and
provisioned a KEM slot before entering Locked. OpenSSL verified the
response to challenge one. The same proof failed under challenge two
without starting key generation. Aborting the next grant consumed
number three. The first grant after warm reboot issued number four.
A fingerprint change then denied access even after the input reverted.

The second simulation withdraws the authority while the first verified
signature byte is stalled. It requires the public outputs and key-valid
signal to drop immediately, checks all 4,032 private key bytes after wipe
and confirms that the authority stays retired.

### Authenticated SoC timing

In the first seed 1 route, the public challenge also drove the private
comparison. The policy selector therefore reached signer state through
the challenge mask and a 256-bit comparison. The critical path took
42.339 ns (23.62 MHz), missing the 25 MHz target by 2.339 ns.

The supervisor now compares its captured challenge with the private
registered nonce and counter. The separate grant signal still gates
authorization directly. The public port still returns zero without
a grant. The authority proof checks that the two values agree during
every grant. This change adds no pipeline stage.

| ECP5-85K out of context | Original | Private comparison input |
|---|---:|---:|
| Logic cells | 68,427 | 68,163 |
| Flip-flops | 25,981 | 25,979 |
| DP16KD | 94 | 94 |
| Multipliers | 32 | 32 |
| Placement estimate | 19.71 MHz | 21.33 MHz |
| Setup pins estimated over 40 ns | 2,453 | 73 |
| Routed frequency | 23.62 MHz | 22.08 MHz |
| Setup slack at 25 MHz | −2.339 ns | −5.282 ns |

Both runs used CABGA381 speed grade 6, seed 1, HeAP beta 0.55,
parallel refinement with two threads and router2 alternate weights.
The second route cleared all wire conflicts in 90 iterations. Despite
the better placement estimate, the longest routed path took 45.282 ns
from policy bank 0 through the version check and cancellation logic
to the signer's randomness register. One net alone took 10.73 ns.

The default minimum version is one, so the policy store can test for
a nonzero version with a reduction OR. A configured minimum of zero
also rejects zero. Higher minima retain the unsigned comparison.
This keeps the live bank check combinational. A SAT check covered all
32-bit version and minimum pairs. Yosys also proved controller
equivalence against the previous RTL at minima 0, 1, 2, 0x80000000
and 0xffffffff.

With both changes the full design packed into 67,867 logic cells,
25,980 flip-flops, 94 DP16KD and 32 multipliers. Placement estimated
18.84 MHz with 1,031 of 75,482 setup pins over 40 ns. The longest
paths to those pins started in Ibex (589) or the authority binding
registers (442). The router reached 50 overused wires at iteration
465 and was stopped after iteration 701 with 187 still overused.
That placement produced no routed frequency.

Across iterations 600 through 697, nets starting with `u_ibex` or
`data_req` accounted for 26,706 of 28,516 congestion counts. At pass
701, the busiest 20 × 20 window (X98–117, Y60–79) contained 210 of
374 coordinate counts and 3,015 logic cells.

#### Masked PMP comparison

The authenticated profile applies a [second patch](../patches/ibex-pmp-mask.patch)
to the shared TOR build copy. For NA4 and NAPOT the comparison now
computes the XOR of request and region addresses, masks the differing
bits once, then checks whether any remain. The mask generation, region
priority and TOR bounds stay unchanged. The separate build directory
`build/pmp/auth/` keeps the ULX3S fixture and TOR reference unchanged.

With 16 regions, three request channels and four-byte granularity,
Yosys proved all 709 equivalence points against upstream Ibex. The
memory map, lock proof and lock coverage passed on the converted core.
The integrated simulation passed OpenSSL verification and retirement
during a stalled response.

| Standalone ECP5 PMP | Packed logic cells |
|---|---:|
| Upstream Ibex | 10,920 |
| Shared TOR bounds | 9,804 |
| Shared TOR bounds and masked XOR | 8,838 |

The full authenticated SoC **passed 25 MHz out of context**. With the
same device, seed and router settings as above, the integrated design
used 364 more logic cells than the previous placement. The placement
estimate rose from 18.84 to 23.17 MHz and 464 of 75,480 setup pins
exceeded 40 ns. Router2 cleared all conflicts on pass 165.

| Authenticated Crypto SoC, ECP5-85K | Seed 1 |
|---|---:|
| Packed logic cells | 68,231 / 83,640 (81.6%) |
| Flip-flops | 25,979 |
| DP16KD / MULT18X18D | 94 / 32 |
| Routed clock | 27.09 MHz |
| Critical path | 36.919 ns |
| Setup slack at 25 MHz | +3.081 ns |

The critical path starts in Ibex instruction decode and ends at the
data request capture register. This result covers one out-of-context
placement. The [authenticated ULX3S image](guides/ulx3s-crypto.md#authenticated-image-results)
uses lifecycle completion and error outputs to wait for Locked before
requesting access. Its separate board route reached 26.31 MHz.
Physical testing remains open.

Run `make timing-auth-fetch` for the 25 MHz out-of-context check.
Only a successful route publishes `build/route2/auth/report.json`.

## Crypto SoC integration

The repository's optional `QUARC_CRYPTO_SIGN` profile combines the
shared SHAKE service with the Crypto reference SoC. It keeps Ibex,
locked PMP and the existing ML-KEM APB mailbox. Both engines have
their own raw source, conditioner and HMAC_DRBG. The signing ports
are synchronous internal fabric signals. The packaged Crypto v1
interface and board builds remain unchanged.

The SoC supplies boot confirmation, policy and lifecycle state.
A trusted controller supplies `sign_access`, `sign_owner`, the two
operation grants and message framing as described above. It must
authenticate the caller and authorize each message. The testbench
plays this role. There is no host authentication or persistent signing
key in this profile.

The signer has a separate watchdog for generation and signing, including
input and output stalls. After 2^25 pending clocks (about 1.34 s at
25 MHz), it withdraws access and requests erasure. Drop `sign_access`
to clear the timeout. A lifecycle transition blocks signing immediately.
On entry to RMA the ROM's mailbox poll loses access and traps to halt.
Hardware holds lifecycle completion until both engines finish erasing.

```sh
make -j1 test-crypto-sign-soc-openssl SIM=verilator
make -j1 area-crypto-sign-soc
```

The [test](../tb/crypto_sign_soc.svh) provisions a KEM slot over APB,
enters Locked and supplies deterministic raw words before signing key
generation. The OpenSSL check derives the expected public key from the
reference random stream and verifies the signature over bytes 0 through
15. Use `test-crypto-sign-soc` for the RTL checks alone. This simulation
does not qualify either physical entropy source.

The combined simulation produced the same 1,952-byte public key and
3,309-byte signature as the standalone shared service. It then started
a second signing operation and requested RMA while waiting for message
input. The test checked immediate output suppression, KEM slot retirement,
signer wipe completion and all 4,032 bytes of expanded signing key RAM.

| Measured interval | Original cycles | Compact cycles | Compact time at 25 MHz |
|---|---:|---:|---:|
| Generation request to key valid | 365,893 | 366,629 | 14.67 ms |
| Signing request to first verified byte available | 1,588,724 | 1,588,724 | 63.55 ms |

Both generator revisions produced byte-identical public keys and
signatures. These figures cover one deterministic vector. Rejection sampling and
client stalls can change latency. Signature transfer follows verification.

### Combined FPGA capacity

**The compact design passes the ECP5-85K packing check with 4,128
logic cells free.** The original configuration exceeded capacity by
2,070 cells. Both runs use Yosys synthesis and nextpnr out-of-context
packing for CABGA381 speed 6. The area target writes utilization to
`build/crypto-sign-soc-pack.log`. At 95.1% logic use, placement and
routing remain a risk. Timing for this compact profile and board fit are open.

| Resource | Original | Compact | Available |
|---|---:|---:|---:|
| TRELLIS_COMB | 85,710 | 79,512 | 83,640 |
| TRELLIS_FF | 28,502 | 27,490 | 83,640 |
| DP16KD | 94 | 94 | 208 |
| MULT18X18D | 32 | 32 | 156 |

The [compact generators](crypto-random.md#compact-implementation) save
6,198 packed logic cells in the combined design. Both retain separate
state, raw sources, reseeding and fault response. Reusing the SHA-256
schedule and shifting results through a single word path preserved
single-clock clearing without extra block RAM.

Before packing, Yosys reports 66,156 LUT4s, down from 72,398. The
area script includes preserved masked Keccak hierarchy and estimates
attribution by cell name. The signing random subsystem went from 6,035
to 3,001 LUT4s and the KEM random subsystem from 6,150 to 3,040.
Packed logic also includes carry and distributed memory resources.

### Combined placement and routing

Run the following targets from the repository root. The timing target
also builds the placement checkpoint if it is missing or out of date.

```sh
make -j1 place-crypto-sign-soc
make -j1 timing-crypto-sign-soc
```

The flow uses one worker, seed 1, HeAP beta 0.55, placement refinement
and router1. The raw noise sources require `--ignore-loops`. The timing
run covers synchronous logic in the out-of-context SoC and excludes
board I/O constraints and physical entropy qualification.

Inspect `build/crypto-sign-soc-placement.log` for the placement estimate.
The router starts from `build/crypto-sign-soc-placed.json` and writes
the critical path to `build/crypto-sign-soc-route.log`. The final check
requires exactly one timed clock, `clk_25mhz`, constrained to 25 MHz and
meeting that frequency in `build/crypto-sign-soc-route.json`.

### Congestion diagnostic

The `-quick` targets skip placement refinement and use router2. Each
flow has a separate checkpoint because nextpnr stores the router
selection with the placement.

```sh
make -j1 place-crypto-sign-soc-quick
make -j1 path-crypto-sign-soc-quick
make -j1 timing-crypto-sign-soc-quick
```

The unrefined placement completed at 95.1% logic use. The seed-1
estimate was **14.14 MHz** at both HeAP beta 0.55 and 0.97.
[The path diagnostic](../scripts/placement_path.py) reads nextpnr's
pre-route SDF and checks the computed delay against the reported
single-clock estimate. It follows clocked launches through acyclic
logic to setup checks. It omits asynchronous launches and loops.

| Longest estimated path | Delay |
|---|---:|
| Ibex register-file address to boot ROM RSTA | 70.725 ns |
| Interconnect portion | 62.880 ns |
| Cell delays including launch and setup | 7.845 ns |
| Slack at 25 MHz | −30.725 ns |

The endpoints are `u_ibex.rf_raddr_b_TRELLIS_FF_Q_2/Q` and
`u_bus.u_boot_rom.mem.0.11/RSTA`. That block RAM pin implements
synchronous output clearing in the synthesized design. The estimate
depends heavily on physical distances. Check the path again after
refinement before changing the instruction interface. Two standard
refinement runs received SIGTERM before checkpoint creation.

An additional single-worker `--parallel-refine` trial received SIGTERM
after iteration 30. Its wire length fell from 701,211 to 491,355, but
there was no final placement or clock estimate. Router2 on the saved
unrefined placement reported 109,798, 54,632 and 50,151 overused wires
on its first three passes before SIGTERM. These are intermediate counts.
No route completed. The next experiment should reduce placement pressure
and compare both estimated path delay and congestion before a long route.

### Lane-serial SHAKE experiment

The optional `crypto-sign-soc-lane` build defines `QUARC_SIGN_LANE_XOF`
and supplies [the lane-serial core](../rtl/crypto/quarc_mldsa_lane_xof.sv)
to the shared signer. The default profile keeps the round-per-clock
permutation. The boot guard uses its own masked SHA-3 peripheral.
ML-KEM, the two random generators, Ibex, PMP, firmware and RAM sizes
are unchanged.

The new engine circulates 25 lanes through a 64-bit datapath. Each
Keccak round spends 25 clocks accumulating column parities, 25 applying
theta, one performing the fixed rho and pi wiring, and 25 computing
chi and iota. The permutation takes 1,824 clocks. At the end of each
rate block it also rotates past four capacity lanes for SHAKE128 or
eight for SHAKE256. Clear overwrites the sponge, column parities, row
buffer and partial input on the next clock. Both signing and verification
still share the same permutation and its common fault risk.

```sh
make -j1 test-sign-lane-equivalence SIM=verilator
make -j1 area-crypto-sign-soc-lane
make -j1 place-crypto-sign-soc-lane-quick path-crypto-sign-soc-lane-quick
```

The [byte-stream test](../tb/tb_mldsa_lane_xof.sv) compares 400 output
bytes per case with Python hashlib, covering both rates, stalled reads,
empty input, exact multiples, padding boundaries and longer messages.
It also clears a permutation in progress. The combined SoC test uses
the same grants, deterministic entropy, 16-byte message and watchdog
limits in both profiles.

| Interval | Shared parallel cycles | Lane-serial cycles | Lane-serial time at 25 MHz |
|---|---:|---:|---:|
| Generation to key valid | 366,629 | 705,557 | 28.22 ms |
| Signing to first verified byte | 1,588,724 | 2,565,776 | 102.63 ms |

These times assume the target clock. They describe one deterministic
simulation, including the signer's internal verification. The public
key and signature matched byte for byte and passed OpenSSL verification.

| Combined ECP5-85K resource | Shared parallel | Lane-serial |
|---|---:|---:|
| TRELLIS_COMB | 79,512 | 75,489 |
| Logic utilization | 95.1% | 90.3% |
| Free logic cells | 4,128 | 8,151 |
| TRELLIS_FF | 27,490 | 26,399 |
| DP16KD | 94 | 94 |
| MULT18X18D | 32 | 32 |

The lane-serial build saved 4,023 packed logic cells and 1,091
flip-flops. This result includes both private random generators.
Synthesis attributed 2,716 LUT4s to shared SHAKE by flattened name,
down from 7,132. Synthesis can change mapping across module boundaries,
so the packed totals are the basis for the comparison.

| Unrefined placement, seed 1 | Shared parallel | Lane-serial |
|---|---:|---:|
| Estimated clock | 14.14 MHz | 15.97 MHz |
| Estimated longest path | 70.725 ns | 62.627 ns |
| Interconnect | 62.880 ns | 56.080 ns |
| Cell delays and setup | 7.845 ns | 6.547 ns |
| Slack at 25 MHz | −30.725 ns | −22.627 ns |

Both placements used HeAP beta 0.55. The lane-serial path still runs
from `u_ibex.rf_raddr_b_TRELLIS_FF_Q_2/Q` to a boot ROM reset pin,
now `u_bus.u_boot_rom.mem.0.7/RSTA`. The two placements give a reason
to investigate the instruction request path. Measure a registered
fetch interface with explicit reset and grant cancellation checks
before spending another long run on routing. The lane-serial option
remains experimental. Its placement estimate misses the clock target
and no routed frequency is available.

### Registered instruction fetch

The optional `crypto-sign-soc-fetch` profile adds
[`quarc_fetch_stage`](../rtl/crypto/quarc_fetch_stage.sv) to the
lane-serial build. The direct instruction path remains the default.
Ibex still checks PMP and the boot guard still controls processor release.
The data path, ROM image, memory map and signing hardware are unchanged.

The stage accepts a request on each active clock. It registers the
address independently of the late request signal, then forwards the
request to the ROM bus on the next clock. The reply returns two clocks
after acceptance. This relies on the existing bus accepting every
instruction request and responding exactly one cycle later in order.
A stalling or variable-latency target would require a different adapter.

Loss of the boot guard's run signal immediately suppresses grant, ROM
request, response and error. The instruction output then carries a NOP.
The next rising edge clears both valid bits and the address. Ordinary
branch redirects remain Ibex's responsibility.

```sh
make -j1 test-registered-fetch SIM=verilator
make -j1 area-crypto-sign-soc-fetch
make -j1 place-crypto-sign-soc-fetch-quick path-crypto-sign-soc-fetch-quick
```

The [formal harness](../formal/fetch_stage.sv) checks request timing,
address preservation, cancellation and response ordering under the
fixed-latency contract. It allows arbitrary response data and errors,
including stale replies. The bus bench checks ROM reads and faults
at 0x8000, data RAM and the key store. The [Ibex monitor](../tb/crypto_fetch.svh)
checks every instruction against the ROM and exercises access withdrawal
with a request pending and abort with a response present. The SoC then
reboots, locks PMP, provisions a KEM slot, signs and enters RMA. The
test compares the generated key and signature with the direct-fetch
lane-serial profile and verifies both signatures with OpenSSL.

The combined regression passed, including the formal proof and four
cover traces. The following comparison uses seed 1, HeAP beta 0.55 and
unrefined placement on ECP5-85K CABGA381 speed grade 6. Both profiles
use lane-serial SHAKE.

| Metric | Direct fetch | Registered fetch |
|---|---:|---:|
| Packed logic cells | 75,489 | 74,884 |
| Flip-flops | 26,399 | 26,430 |
| Block RAMs | 94 | 94 |
| Multipliers | 32 | 32 |
| Longest estimated boot ROM RSTA path | 62.627 ns | 21.332 ns |
| Longest estimated writeback forwarding register path | 55.190 ns | 65.087 ns |
| Estimated maximum clock | 15.97 MHz | 15.36 MHz |
| Estimated slack at 25 MHz | −22.627 ns | −25.087 ns |

The register shortened the path to the boot ROM. The longest path now
runs from the Ibex instruction decode register to a writeback forwarding
register. Estimated interconnect accounts for 58.960 ns of 65.087 ns.
Synthesis and placement changed across the two builds, so the writeback
difference cannot be attributed to the register alone. Keep direct fetch
as the default. Neither placement demonstrates 25 MHz. The next comparison
should test Ibex placement locality across seeds before committing to a
full route.

To reproduce the endpoint comparison, run the two quick placement and
path targets first. These patterns select physical pins from the measured
netlists. Recheck the names if the synthesis tool or design changes.

```sh
for profile in lane fetch; do
    base=build/crypto-sign-soc-$profile-quick
    python3 scripts/placement_path.py "$base-placed.sdf" "$base-placement.log" \
        --endpoint 'u_bus\.u_boot_rom\.mem\.0\.[0-9]+/RSTA$' \
        --endpoint 'u_ibex\.u_ibex_core\.wb_stage_i\.rf_wdata_fwd_wb_o_TRELLIS_FF_Q(_[0-9]+)?/'
done
```

### Ibex placement locality

The locality experiment changes physical constraints only. It uses
the existing ECP5-85K lane-serial netlists with direct fetch (`lane`)
and registered fetch (`fetch`). Each profile uses the same netlist
for both seeds and both placement policies. The recorded nextpnr
packing checksums are `0x60101642` and `0xe8518404`, respectively.
The direct-fetch netlist predates the addition of the opt-in fetch
stage. Regenerating a netlist can change mapping and cell names.

```sh
python3 tb/test_placement_path.py
make -j1 locality-lane locality-fetch
```

The [selector](../scripts/ibex_locality.py) uses the seed-1 unconstrained
placement of each profile. For each pin on an acyclic clocked path,
it adds the longest arrival time to the longest remaining delay to a
setup check. A cell receives the maximum score over its pins. It ranks
combinational cells and flip-flops named under `u_ibex` or `fetch_stage`
by this score, breaking ties by name. Flattened names approximate logical
ownership. The experiment selects 2,200 cells and centers a 28 by 28 tile
rectangle on their median coordinates, leaving room for carry chains
and other logic. This is a placement experiment specific to ECP5-85K.

The [nextpnr hook](../scripts/ibex_region.py) applies the same cell list
and rectangle across seeds of a profile. A second seed tests whether a
constraint chosen on seed 1 transfers to a different placement. The
audit checks the final physical coordinates of every selected cell.
The region permits other cells inside. It does not reserve routing
resources. The commands retain checkpoints in `build/locality/` and
skip refinement and routing.

| Fetch | Seed | Unconstrained | Ibex region | Change |
|---|---:|---:|---:|---:|
| Direct | 1 | 15.97 MHz | 15.69 MHz | −0.28 MHz |
| Direct | 2 | 15.75 MHz | Incomplete | — |
| Direct | 3 | 14.65 MHz | 16.45 MHz | +1.80 MHz |
| Registered | 1 | 15.36 MHz | 16.29 MHz | +0.93 MHz |
| Registered | 2 | 15.15 MHz | 15.45 MHz | +0.30 MHz |

All four completed constrained placements contained all 2,200 selected
cells inside their assigned rectangles. The direct rectangle spans
X81–108, Y55–82. The registered rectangle spans X79–106, Y57–84.
Direct seed 2 stopped progressing after the first analytical iteration.
The run and a retry with a lower per-cell attempt limit were stopped
without a final placement. The direct target retains the seed-2 baseline
and uses a matched seed-3 pair instead. For the seed-2 direct baseline
the SDF estimate differed from nextpnr by about 0.10 MHz. The table
uses nextpnr throughout.

The best estimate came from direct fetch on seed 3. Its longest path
ends at a boot ROM RSTA pin and takes 60.774 ns, including 53.840 ns
of estimated interconnect. The registered region on seed 1 takes
61.383 ns from Ibex decode to writeback, including 55.040 ns of
interconnect. Both exceed the 40 ns clock budget. The registered
configuration improved on both tested seeds, while direct fetch was
sensitive to seed choice. These results do not establish a reliable
winner or a routed frequency. Keep both the fetch stage and region
optional. Prioritize a reduction in logic density before more seed
sweeps or a full route.

## Polynomial datapath reuse

Key generation, signing and verification each keep their own polynomial
memory and reset boundary. Within each engine, three successive reduction
cycles reuse the product register and one fold circuit. The two coefficient
writes share arithmetic because they already occur on separate cycles.
This preserves the operation schedule and adds no profile or arbitration.

| Standalone polynomial engine | Previous | Shared arithmetic |
|---|---:|---:|
| Packed logic cells | 1,320 | 1,014 |
| Flip-flops | 301 | 214 |
| Block RAMs | 4 | 4 |
| Multipliers | 4 | 4 |
| Routed clock estimate | 39.02 MHz | 37.03 MHz |

These are out-of-context results for `quarc_mldsa_poly` with Yosys
`synth_ecp5` and nextpnr on ECP5-85K CABGA381 speed grade 6, seed 1,
at a 25 MHz target. The smaller circuit trades some standalone timing
margin for 23.2% fewer logic cells. The placement comparisons above
predate this change. This measurement covers only the polynomial block.

Rebuilding `make -j1 area-crypto-sign-soc-lane` with direct fetch gave
73,915 of 83,640 cells (88.4%) and 26,137 flip-flops, with 94 block
RAMs and 32 multipliers. That leaves 9,725 logic cells free. The
1,574-cell reduction from the earlier combined build includes changes
in mapping elsewhere. The isolated saving was 306 cells per engine.

The combined simulation produced the same public key and signature
bytes as the previous build. OpenSSL verified the signature. The
standalone key generation, signing and verification regressions passed,
including ACVP cases 31–45, malformed inputs, abort, reset and erasure.

## Signing digest storage

An earlier revision reused the 512-bit shift register for the public key
hash `tr` and the message representative `mu`. The current signer
[streams the header](#streaming-the-key-header) directly from the slot
and retains only `mu` in this register across rejection retries.

Each 20-bit response coefficient starts at offset 0 or 4 because
`PackZ` drains whole bytes between coefficients. The signer selects
between those two offsets. The signing test checks the offset against
coefficient parity and includes the digest register in its erasure
check. Standalone and combined regression outputs matched the previous
build byte for byte and verified with OpenSSL.

Out-of-context ECP5-85K packing of `quarc_mldsa_sign_core` with
`ExternalXof=1` (including key generation) fell from 13,407 to 12,794
logic cells and from 4,348 to 3,836 flip-flops. Both builds used 19
block RAMs and 8 multipliers. The combined area figures above predate
this change.

## Challenge storage

The first 48 bytes of each candidate signature already contain the
challenge seed. The signer rereads them through the existing synchronous
signature RAM port, removing a separate 384-bit register and byte selector.
The `Ball` job fetches byte zero in `Init` and requests the next byte
only when SHAKE accepts the current one. The final byte needs no prefetch.
The external interface still requires `Send`, a live service and a valid
key. A wipe or entropy failure clears the read register at the next clock.

The signing regression checks each internal byte against the signature
RAM on every attempt. It also triggers an entropy failure during byte 23
and checks that the read register and external byte clear. Both standalone
signatures matched the prior build and passed OpenSSL verification.

| Signer with external SHAKE | Separate challenge | RAM reuse |
|---|---:|---:|
| Packed logic cells | 12,794 | 11,543 |
| Flip-flops | 3,836 | 3,435 |
| Block RAMs | 19 | 19 |
| Multipliers | 8 | 8 |

With both digest and challenge reuse, `make -j1 area-crypto-sign-soc-lane`
packed 71,534 of 83,640 cells (85.5%) and 25,224 flip-flops, down from
73,915 cells and 26,137 flip-flops after polynomial reuse. Block RAMs
and multipliers stayed at 94 and 32. The combined simulation matched
the prior output and passed OpenSSL verification. Packing leaves 12,106
cells free. Timing at 25 MHz still requires routing.

## Streaming the key header

Key generation stores the matrix seed `rho` at the start of public-key
RAM. Each matrix expansion reads it there before appending the column
and row bytes. The secret expansion seed stays in its private register.

Signing uses the existing internal slot port for the following SHAKE
inputs. The public read port remains independent.

| Job | Slot bytes | Input |
|---|---:|---|
| Matrix | 0–31 | Matrix seed `rho` |
| Prime | 32–63 | Secret signing seed `K` |
| Mu | 64–127 | Public key hash `tr` |

The signer requests byte zero of each field in `Init`. In `Feed`, it
requests the next byte when SHAKE accepts the current one and repeats
the address on stalls. After the last byte, the slot clears its read
output. Secret polynomial decoding uses the same port in a separate
state starting at byte 128. No header copy remains in the signer.

This removes two 256-bit copies of `rho`, one 256-bit copy of `K`
and two header-loading states. With external SHAKE, the signer and
key generator together packed into 9,360 logic cells and 2,667
flip-flops, down from 11,543 and 3,435. Both builds used 19 block
RAMs and 8 multipliers.

| Combined direct fetch, lane-serial SHAKE | Before | Streaming |
|---|---:|---:|
| Packed logic cells | 71,534 | 69,392 |
| Flip-flops | 25,224 | 24,456 |
| Block RAMs | 94 | 94 |
| Multipliers | 32 | 32 |
| Key generation cycles | 705,557 | 705,557 |
| Cycles to first verified signature byte | 2,565,776 | 2,565,520 |

The deterministic signing test saved 256 cycles by skipping two load
states for each of 128 header bytes. Standalone and combined outputs
matched their previous builds byte for byte and verified with OpenSSL.
That combined ECP5-85K pack left 14,248 free logic cells.

## Timing after storage reuse

The direct-fetch lane-serial build was placed again on ECP5-85K
CABGA381 speed grade 6 with seed 1, HeAP beta 0.55 and no refinement
or routing. The new packing checksum was `0xa39cf268`. The comparison
covers all changes since the original lane-serial build, including
synthesis remapping.

| Pre-route measurement | Original lane | After storage reuse |
|---|---:|---:|
| Packed logic cells | 75,489 | 69,392 |
| nextpnr estimated clock | 15.97 MHz | 19.11 MHz |
| Independent SDF longest path | 62.627 ns | 52.446 ns |
| SDF interconnect | 56.080 ns | 46.080 ns |
| SDF cell delays and setup | 6.547 ns | 6.366 ns |
| SDF slack at 25 MHz | −22.627 ns | −12.446 ns |
| Clocked setup pins over 40 ns | 4,503 / 74,278 | 2,800 / 71,801 |

The new SDF implies 19.07 MHz. It differs from nextpnr by about
0.12 ns per cycle. The cause remains unresolved. The strict
`path-crypto-sign-soc-lane-quick` check therefore exits with an error
after exporting the SDF. Both estimates miss the target. For an
independent diagnostic on the exported file, run

```sh
python3 scripts/placement_path.py build/crypto-sign-soc-lane-quick-placed.sdf \
    --budget-ps 40000 --endpoint 'u_ibex[.]' --endpoint 'u_bus[.]u_boot_rom[.]' \
    --endpoint 'u_bus[.]signing_service[.]' --endpoint 'u_bus[.]u_kem[.]'
```

Each reachable clocked setup pin is counted once, attributed to its
longest arriving path. Asynchronous launches and loops are excluded.
The SDF traces 2,238 of 2,800 late pins to
`u_ibex.rf_raddr_b_TRELLIS_FF_Q_1/Q`. The longest ends at a flip-flop
M input with a flattened `u_bus.boot_err` prefix. The placed JSON maps
its source to the Ibex load/store unit state and error registers
(`build/ibex.v` lines 7831–7843 in this build). The launch register
comes from the Ibex instruction fetch stage. Cell names alone can
misidentify both ends of a path.

## Ibex source locations and refinement

Pass `--placed` with the matching nextpnr JSON to print physical sites
and source attributes for both ends of the longest SDF path. For example,

```sh
base=build/crypto-sign-soc-lane-quick
python3 scripts/placement_path.py "$base-placed.sdf" --placed "$base-placed.json" --budget-ps 40000
```

The optional region selector now also recognizes flip-flops with
`build/ibex.v` in their source attributes. Four of the 2,200 selected
cells were missed by the name filter, including the previous capture
register. The seed-1 region covered X97–124 and Y60–87. It contained
1,097 selected cells before applying constraints and all 2,200 after.
Both placements used packing checksum `0xa39cf268`.

The constrained estimate fell to 18.03 MHz. Its longest path went from
the same launch register at X97/Y64 to boot ROM RSTA at X28/Y70. Of
55.451 ns, 48.400 ns came from estimated interconnect. The number of
late setup pins rose from 2,800 to 2,938. Keep the region disabled by
default. This single comparison uses the independently exported SDF
for region selection because the quick baseline failed the strict
clock comparison above.

### Refined direct fetch

The unconstrained seed-1 run completed 41 refinement iterations.
Estimated wire length fell from 486,090 to 396,420 in nextpnr units.
The placement checkpoint is `build/crypto-sign-soc-lane-placed.json`.
Both profiles use the same synthesized lane-serial netlist. The quick
profile selects router2 and skips refinement. The refined profile
selects router1. Neither result includes routing.

| Timing diagnostic | Quick | Refined |
|---|---:|---:|
| nextpnr estimate | 19.11 MHz | 20.77 MHz |
| Independent SDF estimate | 19.07 MHz | 20.48 MHz |
| Longest SDF path | 52.446 ns | 48.836 ns |
| Estimated interconnect | 46.080 ns | 40.160 ns |
| Cell delays and setup | 6.366 ns | 8.676 ns |
| SDF slack at 25 MHz | −12.446 ns | −8.836 ns |
| Late setup pins out of 71,801 | 2,800 | 412 |

The refined SDF attributes 390 late pins to the Ibex instruction
register `instr_rdata_i_TRELLIS_FF_Q_16` and 22 to the selector.
The longest path starts at X92/Y54 and ends at the boot ROM block RAM
`mem.0.5/RSTA` at X89/Y46. The final connection contributes only
3.360 ns. Moving the ROM closer cannot recover the entire deficit.
The longest paths ending at Ibex, signing and KEM pins take 44.094,
41.412 and 38.828 ns respectively. Check the existing registered-fetch
option on this smaller design, including the Ibex writeback path and
the signing reset path, before selecting a configuration for routing.

Reproduce placement with `make -j1 place-crypto-sign-soc-lane`.
The strict `make -j1 path-crypto-sign-soc-lane` target exports the SDF
and fails its frequency comparison by 0.29 MHz. The cause remains open.
To inspect that independent estimate after export, run

```sh
base=build/crypto-sign-soc-lane
python3 scripts/placement_path.py "$base-placed.sdf" --placed "$base-placed.json" \
    --budget-ps 40000 --endpoint 'u_ibex[.]' --endpoint 'u_bus[.]u_boot_rom[.]' \
    --endpoint 'u_bus[.]signing_service[.]' --endpoint 'u_bus[.]u_kem[.]'
```

### Refined registered fetch

The optimized registered-fetch configuration completed 40 refinement
iterations using the same ECP5-85K, seed 1, HeAP beta 0.55 and router1
settings as refined direct fetch. Both checkpoints are unrouted.

| Metric | Direct | Registered |
|---|---:|---:|
| Packed logic cells | 69,392 | 69,572 |
| Flip-flops | 24,456 | 24,490 |
| Block RAMs / multipliers | 94 / 32 | 94 / 32 |
| nextpnr estimated clock | 20.77 MHz | 21.85 MHz |
| Independent SDF estimate | 20.48 MHz | 21.32 MHz |
| Longest SDF path | 48.836 ns | 46.904 ns |
| SDF slack at 25 MHz | −8.836 ns | −6.904 ns |
| Boot ROM RSTA | 48.836 ns | 18.132 ns |
| Ibex writeback forwarding | 44.094 ns | 38.203 ns |
| Late clocked setup pins | 412 / 71,801 | 1,042 / 71,867 |

In this registered placement the SDF shows no late pins under Ibex or
boot ROM. All 1,042 late pins share the same worst launch at
`selector_TRELLIS_FF_Q_1/Q`, the FPGA policy-bank selector in
`rtl/top.sv`. Of those, 1,002 end in signing and 40 in private KEM.
The longest path reaches the signing HMAC-DRBG result register's clock
enable. Estimated wiring accounts for 39.040 ns of 46.904 ns, including
8.720 ns on the last connection. Mapping and placement changed across
the builds, so this comparison cannot isolate the effect of the stage.

Keep direct fetch as the default. Use registered fetch for the next
timing experiment. Evaluate bank integrity checks in parallel before
selection and measure the resulting control fanout. Preserve same-cycle
revocation, invalid-selector rejection and wipe behavior. Prove policy
equivalence before accepting a change. Neither configuration meets
25 MHz in these estimates.

`make -j1 SIM=verilator test-registered-fetch` passed the fetch proof,
four cover traces, bus and combined simulations, OpenSSL checks and
byte comparison. Both profiles took 2,565,520 cycles from signing request
to first verified byte in this test. The registered run also checks
cancellation, reboot and consecutive fetches.

Rebuild using `make -j1 area-crypto-sign-soc-fetch place-crypto-sign-soc-fetch`.
The strict `make -j1 path-crypto-sign-soc-fetch` check exported the SDF
but failed on a 0.53 MHz disagreement. The cause remains open. For an
independent diagnostic on each exported checkpoint, run

```sh
for profile in lane fetch; do
    base=build/crypto-sign-soc-$profile
    python3 scripts/placement_path.py "$base-placed.sdf" --placed "$base-placed.json" \
        --budget-ps 40000 --endpoint 'u_ibex[.]' --endpoint 'u_bus[.]u_boot_rom[.]' \
        --endpoint 'u_bus[.]signing_service[.]' --endpoint 'u_bus[.]u_kem[.]' \
        --endpoint 'u_bus[.]u_boot_rom[.]mem[.]0[.][0-9]+/RSTA$' \
        --endpoint 'u_ibex[.]u_ibex_core[.]wb_stage_i[.]rf_wdata_fwd_wb_o_TRELLIS_FF_Q(_[0-9]+)?/'
done
```

### Parallel policy comparison trial

We tested comparing both policy banks against the recovered record
and its complement before selecting the result. A combinational SAT
check found the same consistency decision for arbitrary banks, selector,
recovered state and minimum version. The policy-store and boot-policy
proofs and the combined signing simulation passed. The trial used the
same refined registered-fetch settings as above.

| Pre-route measurement | Original | Parallel trial |
|---|---:|---:|
| Packed logic cells | 69,572 | 69,894 |
| Flip-flops | 24,490 | 24,488 |
| nextpnr estimate | 21.85 MHz | 21.77 MHz |
| Independent SDF estimate | 21.32 MHz | 21.77 MHz |
| Longest SDF path from selector | 46.904 ns | 40.161 ns |
| Late setup pins from selector | 1,042 | 13 |
| Late setup pins from any launch | 1,042 | 1,156 |
| Longest SDF path overall | 46.904 ns | 45.925 ns |

The recovered policy register became the worst launch for 998 late
pins, and Ibex accounted for the other 158. The 13 late selector paths
overlap these endpoints. The final connection to the signing DRBG
result clock enable alone took 8.480 ns. Both designs missed 25 MHz.
The whole-design clock estimates give opposite rankings, and the trial
used 322 more cells with more late endpoints. We retained the original
RTL and kept the fault regressions. The next experiment should reduce
fanout at the DRBG result register while preserving immediate output
suppression and erasure. No routing result is implied.

To isolate paths from the selector even when another launch dominates
the same endpoint, use the matching placement's exported SDF.

```sh
python3 scripts/placement_path.py build/crypto-sign-soc-fetch-placed.sdf \
    --launch 'selector_TRELLIS_FF_Q(_[0-9]+)?/Q$' --budget-ps 40000
make -j1 SIM=verilator test-policy-store formal-policy_store formal-boot_policy test-sign-policy-fault
```

The live-key test forces an invalid selector with both signing and KEM
keys present. It checks access before the next rising edge, the latched
fault, KEM slot invalidation and all 4,032 signing secret bytes after
cleanup. The policy-store test also exercises both banks, damaged
complements and switching to an identical record without authorization.

### DRBG shift enable

The [result buffer control change](crypto-random.md#result-buffer-control)
removes a redundant reset condition from the shift enable. The registered
fetch build packed into 69,935 logic cells and 24,488 flip-flops, up 363
cells and down two flip-flops from the original registered build. The
live policy fault test passed. The combined output matched the old
build byte for byte and verified with OpenSSL.

Two refinement runs received SIGTERM before saving a checkpoint.
The following results use `make -j1 place-crypto-sign-soc-fetch-quick`
with seed 1 and no refinement or routing. They cannot establish a
frequency improvement over the refined baseline. The strict path
check failed because nextpnr reported 20.53 MHz and the independent
SDF estimate was 20.28 MHz.

| Longest estimated result-buffer path | Signing | KEM |
|---|---:|---:|
| Clock enable | 30.585 ns | 17.474 ns |
| Synchronous clear | 37.487 ns | 30.843 ns |

Each group includes 1,024 pins. None exceeded 40 ns. Of 71,863
clocked setup pins overall, 902 exceeded the budget. The longest
estimated path ran from the Ibex instruction register to the data
request capture register at 49.316 ns. The selector still reached
74 late pins, with a longest path of 47.071 ns to a key-generation
state register's clear input. Preserve the existing direct-fetch
default pending a matched refined comparison.

### Parallel refinement with the simplified shift enable

After a third interrupted single-worker attempt, nextpnr completed
52 iterations with `--parallel-refine --threads 2` on the same
69,935-cell registered-fetch netlist. The run used ECP5-85K CABGA381
speed grade 6, seed 1 and HeAP beta 0.55. It produced a reusable
checkpoint. The different refinement algorithm precludes attributing
the change from the earlier 21.85 MHz build solely to the RTL edit.

| Pre-route measurement | Unrefined | Parallel refinement |
|---|---:|---:|
| nextpnr clock estimate | 20.53 MHz | 23.41 MHz |
| Clocked setup pins over 40 ns in SDF | 902 | 17 |
| Ibex data request capture | 49.316 ns | 42.721 ns |
| Signing key generation state clear | 47.071 ns | 40.669 ns |
| Ibex writeback forwarding | 44.290 ns | 39.437 ns |
| Boot ROM RSTA | 17.572 ns | 15.252 ns |
| Signing DRBG result enable or clear | 37.487 ns | 33.405 ns |
| KEM DRBG result enable or clear | 30.843 ns | 25.801 ns |

The worst path leaves the Ibex instruction-valid register group and
ends at `capture` in `rtl/top.sv`. Estimated interconnect accounts for
34.720 ns of 42.721 ns. That launch accounts for two late pins. The
policy selector accounts for the other 15, including six signer and
six key generator state clears. The longest signer clear is 41.465 ns.
The 25 MHz target remains open with a 2.721 ns estimated deficit.
Preserve PMP checks, grant ordering and wipe priority during tuning.

The SDF exported in the placement process reproduced 23.41 MHz.
Reloading the same JSON and exporting again gave 23.39 MHz and 26 late
pins. This demonstrates that re-export can change estimates. Earlier
mismatches were observed on other checkpoints and remain historical
measurements. The combined build now writes JSON, SDF and log together.
The strict comparison still rejects a mismatch. Regenerate older
placements if their existing SDF was exported after reload.

```sh
make -j1 place-crypto-sign-soc-fetch-parallel path-crypto-sign-soc-fetch-parallel
base=build/crypto-sign-soc-fetch-parallel
python3 scripts/placement_path.py "$base-placed.sdf" "$base-placement.log" \
    --placed "$base-placed.json" --budget-ps 40000 \
    --endpoint 'capture_TRELLIS_FF_Q/' \
    --endpoint 'u_bus[.]signing_service[.]signer[.]phase_TRELLIS_FF_Q(_[0-9]+)?/LSR$' \
    --endpoint 'u_bus[.]signing_service[.]signer[.]slot[.]phase_TRELLIS_FF_Q(_[0-9]+)?/LSR$'
```

The opt-in `timing-crypto-sign-soc-fetch-parallel` target routes this
checkpoint and requires a 25 MHz routed report.

### Routing congestion and PMP comparator sharing

Router1 was interrupted with 187,295 connections queued. On the same
placement, router2 reached 1,634 overused wires on pass 8 and rose to
4,246 on pass 18. Alternate weights reached 1,132 on pass 18 and rose
to 1,426 on pass 22. We stopped both runs after repeated increases.
No routed clock or timing result is available.

To reproduce the diagnostic, change only the saved router in a scratch
copy. Run the analyzer on a completed pass from the router log.

```sh
base=build/crypto-sign-soc-fetch-parallel
dir=build/route2/alt
mkdir -p "$dir"
sed '1,50s/"router": "router1"/"router": "router2"/' "$base-placed.json" >"$dir/input.json"
nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --threads 2 \
    --router router2 --router2-alt-weights --router2-heatmap "$dir/map" \
    --freq 25 --seed 1 --ignore-loops --no-pack --no-place \
    --json "$dir/input.json" --report "$dir/report.json" >"$dir/route.log" 2>&1
python3 scripts/route_hotspot.py "$base-placed.json" "$dir/map_congestion_by_coordinate_18.csv"
```

On alternate pass 18, X96–115 Y59–78 contained 1,798 of 2,265 coordinate
counts (79%). The map can count several users of a wire. The window
held 3,040 TRELLIS_COMB cells and 787 flip-flops. Source attributes
linked 764 cells to the two Ibex PMP range comparisons. This identifies
a candidate for reducing local density. Only a fresh route can show the
effect on congestion.

The [optional SystemVerilog patch](../patches/ibex-pmp-tor.patch) uses
the previous region's upper comparison to test the inclusive lower
bound of a top-of-range (TOR) entry. Entry zero always passes its lower
bound. NA4 and NAPOT still use the current address and mask. All 16
regions, three channels and four-byte granularity remain in place.
The patch applies to a build copy. Default SoC and board builds still
use the pinned Ibex submodule.

Run `make -j1 area-pmp-tor` to prove combinational equivalence and pack
both standalone blocks. `make -j1 formal-pmp-tor` runs only the proof.
Yosys proved all 709 equivalence points, including the three fault
outputs. The standalone ECP5-85K pack used 10,920 TRELLIS_COMB cells
upstream and 9,804 with shared comparisons, saving 1,116 (10.2%).
Full-SoC synthesis can remove more logic through constant propagation.
Measure the integrated design before projecting any savings or adopting
the patch. Recheck locked PMP boot, grant ordering and clock timing.

### Shared TOR bounds in the combined Crypto SoC

The opt-in `crypto-sign-soc-tor-fetch` profile replaces only the PMP
source in the Ibex conversion. Its generated core lives in
`build/pmp/ibex.v`. The lane-serial signer, registered instruction fetch,
Ibex configuration, firmware, 32 KiB data RAM and both private random
generators match `crypto-sign-soc-fetch`. The board build remains unchanged.

```sh
make -j1 test-tor-fetch
make -j1 area-crypto-sign-soc-tor-fetch
for run in quick parallel; do
    profile=crypto-sign-soc-tor-fetch-$run
    make -j1 place-$profile path-$profile
done
```

The test reruns the PMP equivalence proof, memory map proof, lock proof
and lock coverage against the experimental sources. The integrated
simulation checks locked boot, canceled and consecutive fetches, APB
key provisioning, signing and RMA wipe. Both profiles passed OpenSSL
verification and produced identical 5,261-byte public key and signature
packets. A second experimental run revoked policy with a live key and
confirmed slot erasure.

| ECP5-85K resource | Registered fetch | Shared TOR bounds |
|---|---:|---:|
| LUT4 before packing | 57,519 | 54,740 |
| CCU2C before packing | 4,466 | 3,731 |
| Packed TRELLIS_COMB | 69,935 | 65,502 |
| Logic utilization | 83.6% | 78.3% |
| Flip-flops | 24,488 | 24,488 |
| DP16KD | 94 | 94 |
| MULT18X18D | 32 | 32 |

The integrated pack saved 4,433 cells (6.34%). Flattening and mapping
optimize across block boundaries, so this difference applies to the
entire build. The standalone PMP measurement remains separate.

| Seed 1 placement estimate | Registered fetch | Shared TOR bounds |
|---|---:|---:|
| Unrefined | 20.53 MHz | 19.58 MHz |
| Parallel refinement | 23.41 MHz | 23.63 MHz |
| Refined setup pins over 40 ns | 17 | 119 |
| Refined Ibex data request capture | 42.721 ns | 42.242 ns |
| Refined key generation state clear | 40.669 ns | 39.318 ns |

The shared design's longest refined path took 42.322 ns, including
34.240 ns of interconnect. The placed source attributes map the launch
to the Ibex instruction stage register bank and the destination to the
load/store control register bank. Of 71,863 clocked setup pins, 113
late pins shared one Ibex launch and six came from the policy selector.
The signer state clear still took 40.718 ns. The higher peak estimate
therefore comes with more late endpoints. Treat the result as a single
placement sample. Keep policy revocation immediate.

### Combined routed timing

`make -j1 timing-tor-fetch` uses the parallel-refined checkpoint and
router2 with alternate weights. It checks the sole timed clock
`clk_25mhz` against 25 MHz. The plain `timing-crypto-sign-soc-tor-fetch-parallel`
target uses router1 and has separate artifacts.

On nextpnr 0.11.1-218-g0989c9d4, ECP5-85K CABGA381 speed grade 6,
two threads and seed 1, pass 18 had 212 overused wires versus 1,132
on the baseline. Pass 113 finished with zero overused wires and zero
architecture failures. The routed report gave **25.09 MHz** with
**0.148 ns setup slack** against 40 ns. See `build/route2/tor/report.json`
and `build/route2/tor/route.log` after running the target.

The critical path ran from signer polynomial RAM output DOB6 to the
signer's rejection flag. Its 39.852 ns comprised 5.830 ns of RAM
clock-to-output, 13.258 ns of logic and 20.764 ns of routing. The
pre-route Ibex path did not determine the routed maximum.

This is a single out-of-context result. It excludes board I/O timing
and the future authenticated supervisor. The subsequent [ULX3S lab build](guides/ulx3s-crypto.md#signing-image-timing)
uses the revised signer and a fixed internal client. Repeat timing with
the authenticated supervisor before deployment.

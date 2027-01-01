# ULX3S Crypto loopback

The [board fixture](../../boards/ulx3s_crypto.sv) drives the public
[APB mailbox](../crypto-mailbox.md) from a local state machine. Only the
25 MHz clock and three status LEDs connect to pins. The test grants slots
0 and 1 locally and supplies synthetic lifecycle authority. The KEM fixture
advances from Manufacturing to Provisioned. The signing variant then
advances to Locked. Keep this image on an isolated
evaluation board. It has no authenticated provisioning source.

## Build and run

Use the pinned Ibex checkout and the [Crypto build tools](../crypto-package.md)
plus Yosys, nextpnr-ecp5 and ecppack. From the repository root, build the
ROM with the configured RISC-V toolchain or use the following LLVM command.

```sh
make -C fw boot_crypto.hex CC='clang --target=riscv32 -fuse-ld=lld' OBJDUMP=llvm-objdump OBJCOPY=llvm-objcopy
taskset -c 0 make -j1 test-ulx3s-crypto
taskset -c 0 make -j1 bitstream-ulx3s-crypto
taskset -c 0 make -j1 timing-ulx3s-crypto ULX_CRYPTO_SEEDS="1 2"
```

The bitstream target routes an ECP5-85K CABGA381 speed grade 6 with the
ULX3S pin constraints. It checks the routed clock report before packaging
seed 1. The optional timing sweep caches each seed's configuration, log
and report under `build/ulx3s-crypto-seed<N>.*` and leaves the image alone.
As with other Quarc ECP5 builds, the tool ignores combinational loops for
the ring oscillators. After a successful build, use
`openFPGALoader -b ulx3s build/ulx3s-crypto.bit` for a volatile load.
Reconfigure to rerun. No external host transaction is required.

| LED bits [2:0] | Meaning |
| --- | --- |
| 001 | Startup, boot or operation in progress |
| 010 | All three completion reports and public transfers accepted |
| 100 | Unexpected APB error, report mismatch, service timeout or overall deadline |

The fixture polls for an idle service after measured boot, enables the
interrupt and generates a key in slot 1. It reads 296 public key words,
advances lifecycle, waits for the service to reopen, and uploads the key
for encapsulation. It then reads 272 ciphertext words and submits them
for decapsulation in slot 1. It requires the exact status and output
length for each report. Both terminal states revoke the grant. An overall
limit of 2^24 cycles (about 671 ms at 25 MHz) covers unavailable service
and lost interrupts. The independent service watchdog still applies.

The [simulation](../../tb/tb_ulx3s_crypto.sv) also compares the private
sessions internally and checks isolation after revocation. Four failure runs
inject a short public key report, a service timeout indication, an APB
error on the second public key read or an APB error on the second
ciphertext upload word. Each must produce the failure LED, revoke the
grant and leave the session invalid and interrupt inactive. The final
case starts with a live session after two valid reports and must never
clear a third report. The other failures precede the first clear.
The [service tests](../crypto-mailbox.md) exercise actual watchdog expiry.
A physical pass LED only establishes successful command completion.
There is no hardware
session comparator or external session readback. The fixture cannot
qualify entropy, leakage resistance or physical erasure. Board results
are separate from [out-of-context timing](../crypto-mailbox.md#integrated-ecp5-timing).

## Combined KEM and signing fixture

The optional `ulx3s-crypto-sign` image pairs the KEM loopback with an
internal ML-DSA-65 client. It uses registered fetch,
the lane-serial SHAKE implementation and two private generators.
The lab client has fixed local authority. It exposes no host signing
command or key material.

```sh
make -j1 test-ulx3s-crypto-sign
make -j1 timing-ulx3s-crypto-sign
make -j1 bitstream-ulx3s-crypto-sign
```

After the third KEM report, the fixture requests Locked, generates a
volatile signing key and signs bytes 0 through 15. The managed service
verifies the signature internally. The fixture checks the final marker
on byte 3,309, requests erasure and waits for the wipe acknowledgement
before lighting LED 010. The overall deadline is 2^26 clocks (about
2.68 seconds). The independent signing watchdog remains enabled.
A service fault or framing failure selects LED 100 and revokes access.

Verilator completed the sequence in 4,586,672 clocks. A second run
injected a signing entropy alarm during message transfer. The failure
LED lit and no signature byte was released. The simulation also checked
three KEM entropy batches of 64 words and 111 words delivered to KEM.
Before routing, the build checks that the CPU, KEM and signing noise
sources retain 24 distinct ring loops in the mapped design. This checks
connectivity only. Physical entropy qualification is still required.

### Signing image timing

> Measured with a modified Ibex PMP comparator that has since been removed.
> With stock Ibex the image needs a new build and may miss 25 MHz.

The seed 1 board build used Yosys 0.72+34 and nextpnr-ecp5
0.11.1-218-g0989c9d4 with the ULX3S LPF, ECP5-85K CABGA381 speed 6,
two threads, parallel refinement, HeAP beta 0.55 and router2 alternate
weights. Routing completed on pass 254 with no overused wires.

| Measurement | Result |
|---|---:|
| Target clock | 25 MHz |
| Routed maximum | 27.81 MHz |
| Setup slack | +4.04 ns |
| TRELLIS_COMB | 66,311 / 83,640 |
| TRELLIS_FF | 24,382 |
| DP16KD | 95 |
| MULT18X18D | 32 |

The longest synchronous path took 35.960 ns between the Ibex instruction
and load/store control register banks. The earlier 25.09 MHz result
used a different top and placement. The timing difference cannot be
attributed solely to moving the low-part check.

The generated `build/ulx3s-crypto-sign.bit` was 2,147,935 bytes. SHA-256
for this build was
`cb5a120cad18f12b6aedeff7f922b666f08f1b0a6492915d1d1bcaafa9b88c1d`.
The image has yet to run on a physical board.

## Authenticated signing fixture

The separate `ulx3s-crypto-auth` image exercises the [one-shot
supervisor](../managed-sign.md#authenticated-crypto-soc). It uses the
same clock, LEDs and KEM sequence as the signing fixture above. Install
OpenSSL with ML-DSA-65 support for vector generation and verification.

```sh
make -j1 test-ulx3s-crypto-auth
make -j1 bitstream-ulx3s-crypto-auth
sha256sum build/ulx3s-crypto-auth.bit build/soc-request.bin
```

The build generates a temporary authority key in memory. It retains
only the public fingerprint, public key and signature in the request
file. The [fixture generator](../../scripts/sign_supervisor.py) checks
the fingerprint and writes the anchor and 5,261 proof bytes into
separate ROM files. Regenerating the request changes the FPGA image
and can change placement and timing. Keep the public request with
the image for repeatable builds.

After decapsulation the fixture waits for lifecycle publication, then
requests access and checks the first challenge. It streams the public
key and approval signature from synchronous ROM. LED 010 requires a
5,261-byte response with the final marker in the expected position,
completion and wipe acknowledgement. A signing error selects LED 100
and revokes both grants. Only simulation reads the actual response.

This self-test deliberately repeats a public nonce and owner 7 across
configurations. It has no host request path. It cannot demonstrate
freshness across power loss, device identity or protected provisioning.
Use only on an isolated evaluation board.

For a volatile run, load `build/ulx3s-crypto-auth.bit` with
`openFPGALoader -b ulx3s build/ulx3s-crypto-auth.bit`. Record the board
revision, image and request hashes, LED sequence and elapsed time.
Expect 001 followed by 010 within the 2^26-clock deadline. Reconfigure
to repeat. Leave the clock running after a failure so erasure can finish.

### Authenticated image results

> The timing, area and hashes below also predate the return to stock Ibex.

Verilator completed the loopback in 8,086,045 clocks (323.44 ms at
25 MHz). OpenSSL verified the response. A one-bit change to the proof
triggered LED 100 before key generation. In a separate run, a signing
entropy alarm after the public key blocked the first signature byte
immediately. The test checked all 4,032 key bytes after 4,100 additional
clocks and checked full cleanup after the longer verifier scrub.

With the same ULX3S LPF and router settings as the signing image, seed 1
cleared all wire conflicts on pass 305. The mapped design retained
24 distinct entropy rings. This is a connectivity check only.

| ECP5-85K measurement | Result |
|---|---:|
| Clock target | 25 MHz |
| Routed maximum | 26.31 MHz |
| Critical path | 38.015 ns |
| Setup slack | +1.99 ns |
| TRELLIS_COMB | 66,263 / 83,640 |
| TRELLIS_FF | 24,805 |
| DP16KD / MULT18X18D | 98 / 32 |

The bitstream is 2,154,889 bytes. The SHA-256 hashes below identify
the tested build inputs and packaged image. Physical validation is pending.

```text
3fe25b1b2c2d7d251d7d8f9187e4c27cf98775b8c39be1d69e96871dfd8eecd2  build/soc-request.bin
deb549b3d8a6fe9aff95063d0f3e2acd5075628c9f04b52ee7ca69c14edda61e  build/ulx3s-crypto-auth.bit
```

## Board build evidence, 26 December 2026

Each build uses a shared netlist across placement seeds. The service ROM
and 25 MHz clock were identical across both builds.
Yosys 0.72+34 (f91aacab1) used ABC9 and nextpnr-ecp5 0.11.1-218
(0989c9d4) used router1. Registering the PMP-qualified request before
payload capture reduced combinational cells from 47,832 to 47,326 and
increased flip-flops from 11,472 to 11,473. Both builds use 64 DP16KD
blocks and 20 multipliers.

| Request path | Seed | Routed Fmax | Slack at 25 MHz | Logic | Routing |
| --- | ---: | ---: | ---: | ---: | ---: |
| Direct capture | 1 | 25.57 MHz | 0.89 ns | 6.28 ns | 32.83 ns |
| Direct capture | 2 | 26.45 MHz | 2.19 ns | 6.43 ns | 31.38 ns |
| Registered request | 1 | 27.64 MHz | 3.82 ns | 6.57 ns | 29.61 ns |
| Registered request | 2 | 28.64 MHz | 5.08 ns | 6.38 ns | 28.54 ns |

Both original limiting paths started at the Ibex decode instruction
register and ended at the clock enable of a buffered data write register.
The [new request stage](../crypto-mailbox.md) drives all 69 payload enables
from one flip-flop. The default Verilator loopback took 1,254,254 clocks
from startup through the final APB clear, up from 1,251,954 clocks.
The difference is 92 microseconds at 25 MHz (0.18%). CPU workloads with
more data transfers can see a higher cost.

The board fixture includes an APB
initiator, fixed platform inputs and a global clock. These results do
not resolve seed 2 for the separately placed fabric-port configuration.

The measured ROM SHA-256 was
`570e799634d7cc030e0f3f725e21f2208c23ffc83933c8b0049d9cbbbc6fa7ca`.
The registered-request seed 1 bitstream SHA-256 was
`92d58b639eef886dd5497076409a5d944a8846475c4be2c5ea402098dc461c95`.
Unpacking with ecpunpack and repacking with ecppack reproduced every byte.
Verilator passed the loopback, three additional randomized initializations
and both failure cases. Physical execution remains unverified.

## Private HMAC_DRBG board profile

The separate `ulx3s-crypto-drbg` profile defines both `QUARC_CRYPTO`
and `QUARC_CRYPTO_DRBG`. It keeps the same pins, APB initiator,
service ROM, lifecycle fixture and LED meanings. The
[private generator](../crypto-random.md) receives words only from
the private TRNG adapter. The ordinary `ulx3s-crypto` targets still
select the earlier path. Each profile has separate build outputs.

From the repository root with the toolchain above, run

```sh
make -j1 test-ulx3s-crypto-drbg
make -j1 bitstream-ulx3s-crypto-drbg
make -j1 timing-ulx3s-crypto-drbg
```

The timing target checks seed 1 by default. To try other seeds, specify
`ULX_CRYPTO_SEEDS="1 2"` on the timing target. The bitstream target
always checks seed 1. The build does not program any hardware.

### Evaluation on 28 December 2026

Verilator completed the loopback in 1,299,622 clocks (51.985 ms at
25 MHz). It observed two 64-word raw input batches, one at startup and
one after the lifecycle change. The KEM accepted 53 generator words
for key generation, 53 for encapsulation and five for decapsulation.
The simulation verified matching private sessions and clearing of
the generator key and buffered output on revocation. All four failure
cases passed. Only handshake counts are measured here. Simulated
noise provides no evidence about the physical entropy rate.

Yosys 0.72+34 (f91aacab1, ABC9) and nextpnr-ecp5 0.11.1-218
(g0989c9d4, router1) routed the complete loopback for ECP5-85K,
CABGA381, speed grade 6.

| Seed 1 measurement | Result |
|---|---:|
| Clock target | 25 MHz |
| Maximum frequency after routing | 28.89 MHz |
| Setup slack at target | +5.38 ns |
| TRELLIS_COMB | 53,939 (64%) |
| TRELLIS_FF | 15,657 (18%) |
| DP16KD | 64 |
| MULT18X18D | 20 |

The critical path from Ibex decode to the boot ROM reset input took
7.07 ns in logic and 27.55 ns in routing. The build uses
`--ignore-loops` for the ring oscillators. Yosys also reported undriven
Ibex register file read mux error flags with that optional check disabled.

The SHA-256 digest of `build/ulx3s-crypto-drbg.bit` was
`9ba83320f810fb0b984f4f20ccdaa2b29991b409c7a72e870aa35a6228c812af`.
Unpacking with `ecpunpack` and repacking with `ecppack` reproduced
the image byte for byte. The original loopback image was unchanged.

For a volatile load on a connected board, run

```sh
openFPGALoader -b ulx3s build/ulx3s-crypto-drbg.bit
```

Physical execution and entropy qualification remain open. The LEDs
report local loopback status. Session comparison runs only in simulation.

## Retained key board profile

The optional `ulx3s-crypto-retained` build adds `QUARC_CRYPTO_RETAIN`
to the private HMAC_DRBG profile. It uses the same service ROM, three
APB commands, pinout and LEDs. Only slot 1 holds a private key. The
private controller uses owner 1 for the duration of a continuous grant
and takes the epoch directly from the retained RAM. This lab fixture
does not authenticate a host or expose key handles. It is outside
the evaluation archive.

```sh
make -j1 test-ulx3s-crypto-retained
make -j1 bitstream-ulx3s-crypto-retained
make -j1 timing-ulx3s-crypto-retained
```

The board generates a key in Manufacturing. Policy publication suspends
the volatile key, and the service restores it after entering Provisioned.
After encapsulation the board saves the public ciphertext and pulses
`warm_reset_i` for one cycle under the same grant. The processor repeats
measured boot. The private controller restores all 544 pairs before
accepting the next command. The board then uploads the ciphertext for
decapsulation. The earlier session exists only in the simulation's
comparison register after reset.

The service requires boot confirmation, matching lifecycle policy and
slot permission. Automatic restore is limited to Provisioned and Locked.
The watchdog counts recovery time even without a submitted command.
The controller suppresses service completion during internal restore.
A changed slot mask, grant loss, abort, timeout, lifecycle wipe or entropy
alarm invalidates the retained key. Keep the clock running for cleanup.
The retained slot checks both shares of both copies by readback before
acknowledging a wipe. Volatile bank and engine cleanup must also finish.
A retained readback mismatch latches `storage_fault`, blocks wipe
acknowledgement and causes the supervisor to withdraw its grant.
The prototype cannot recover from power loss or FPGA reconfiguration.

### Retained profile simulation on 30 December 2026

Verilator completed the loopback in 1,978,531 clocks (79.141 ms at
25 MHz). The bench counted two restores, three batches of 64 raw words
and 111 generator words delivered to the ML-KEM engine. The recovered
key produced the expected session. Normal completion and the four
existing transport and status fault tests all checked grant withdrawal
and erasure.

Four additional runs exercise the retained path.

| Test argument | Check |
|---|---|
| `+restore_timeout` | Withhold engine cleanup during the second restore. Require isolation after 2,097,152 consecutive pending clocks and verify wipe after grant withdrawal. |
| `+rma` | Request RMA through the lifecycle controller after reboot. Require policy publication before wipe and lifecycle completion only after cleanup. |
| `+alarm` | Assert the engine entropy alarm after recovery. Keep the grant active and check the independent wipe response. |
| `+scrub_error` | Inject a nonzero retained share during cleanup. Require a latched storage fault, grant withdrawal, the failure LED and no wipe acknowledgement. |

The wipe checks inspect both shares of all 3,808 volatile pairs and
1,088 retained pairs. Simulation checks logical RAM contents. It does
not measure physical remanence or qualify the noise source.

### Retained profile timing on 28 December 2026

This routing run predates retained RAM readback. Seed 1 used the same
ECP5-85K, package, speed grade and 25 MHz clock as the DRBG profile above.
Both builds used ABC9 and router1.

| Routed metric | DRBG | DRBG with retention |
|---|---:|---:|
| Maximum frequency | 28.89 MHz | 28.57 MHz |
| Setup slack at 25 MHz | +5.38 ns | +5.00 ns |
| TRELLIS_COMB | 53,939 | 54,331 |
| TRELLIS_FF | 15,657 | 15,688 |
| DP16KD | 64 | 68 |
| MULT18X18D | 20 | 20 |

The critical path ran from Ibex decode to the boot ROM reset input
in 35.00 ns. The comparison covers complete images. The retained build
also omits volatile slot zero and changes the board sequencer.

The SHA-256 digest of `build/ulx3s-crypto-retained.bit` was
`ac22435d983a24ee3478e920ab16cf604910905b777167f5bb9227d3e75383cc`.
The bitstream survived an `ecpunpack` and `ecppack` round trip byte for
byte. Physical execution remains unverified. For a volatile load, run

```sh
openFPGALoader -b ulx3s build/ulx3s-crypto-retained.bit
```

## Encrypted SPI F-RAM board profile

The optional `ulx3s-crypto-fram` image runs the private Ibex service,
APB mailbox, HMAC_DRBG, ML-KEM engine and [encrypted key record
controller](../key-record.md) together. The board fixture supplies
synthetic authority for a single owner and slot 1. The default images
and the portable evaluation archive do not require external memory.

**Use only a dedicated disposable FM25V02A.** The fixture starts writing
automatically. Reserve bytes `0x2000–0x310f` and `0x4000–0x510f` for
the two record banks. Cold startup erases both areas automatically.
The first key publication uses bank B.
Do not connect a device containing valuable data. Use the
[existing F-RAM wiring](ulx3s-policy.md#hardware-setup) and follow the
[FM25V02A datasheet](https://www.infineon.com/assets/row/public/documents/10/49/infineon-fm25v02a-256-kbit-32k-8-serial-spi-f-ram-datasheet-en.pdf)
for power sequencing and electrical limits. No policy initialization
image is needed for this test.

| SPI signal | ULX3S header | FPGA site |
|---|---|---|
| CS | GP4 | A7 |
| SCK | GN4 | A8 |
| SI | GP5 | C8 |
| SO | GN5 | B8 |

Power the memory before FPGA configuration. The controller waits 8,192
clocks after clock lock, disables writes and checks the status register.
It expects the nonvolatile status bits to be zero. Mode 0 SCK runs at
12.5 MHz from the 25 MHz clock. Each 16-byte write requires WREN and a
WEL check. The controller checks that WEL cleared before acknowledging
the write. The record layer reads back every block before publication.
The SPI state machine outlives processor reset so an in-flight command
can finish before a new client gets access.

### What survives reset

The [FPGA adapter](../../rtl/crypto/quarc_fram_kue.sv) takes eight
private generator words for its 256-bit wrapping key. The key, active
epoch, owner binding and counter remain internal to the FPGA. Only
ciphertext, the tag and cleanup zeros cross the SPI data path. The
counter retains consumed tickets across grant changes within a configuration.

Cold startup, grant loss and security faults clear the wrapping key
and invalidate publication. The adapter drains an accepted transfer,
writes zeros to 546 blocks across both banks and reads every block back.
It blocks new key acquisition throughout the sweep. A warm reset or a
short wipe request cannot interrupt it. Cold reset restarts at bank A.
A readback mismatch latches a fault and the remaining reads continue.
A failed SPI status check stops media access. Either failure blocks
acknowledgement until cold reset.

Keep power and the clock on after the last command. LED 001 stays lit
during normal final cleanup. LED 010 requires verified media cleanup,
a cleared wrapping key, invalid publication and volatile controller
readiness. LED 100 signals failure and gives no erasure guarantee.

The same grant spans a lifecycle transition and one warm reboot. The
fixture recovers from SPI after each. It compares private sessions only
in simulation. Reconfiguration or full board power loss destroys the
wrapping key and anchor. The next run verifies both banks are clear
before creating a new key. A production backend must protect the device root
and atomic metadata across cold boots. Physical entropy, board-level
SPI timing and brownout behavior remain unverified.

### Build and test

```sh
make -j1 test-fram-cleanup
make -j1 test-ulx3s-crypto-fram
make -j1 bitstream-ulx3s-crypto-fram
make -j1 timing-ulx3s-crypto-fram
```

The [pin-level model](../../tb/tb_ulx3s_crypto_fram.sv) independently
decodes SPI commands, checks transfer lengths, addresses and write
enable, and stores each byte as it arrives. The positive run withdrew
its grant after 2,182,383 clocks (87.295 ms at 25 MHz), before the
final cleanup. It observed 273 writes and 819 reads for publication
and two restores. Startup and final cleanup each added 546 writes and
546 reads. All three APB reports completed and the private sessions
matched. The bench checks all 8,736 bytes and wrapping key clearance.

| Additional simulation | Expected result |
|---|---|
| `+erase_error` | Flip the final bit of the last cleanup response. Require the failure LED and no wipe acknowledgement. |
| `+write_denied` | Withhold WEL after startup. No record block is published and no command succeeds. |
| `+readback_error` | Alter the first readback bit. Stop after one write and one read with no publication. |
| `+corrupt` | Alter the tag after reboot. Reject the record before the enforcer receives a pair. Only generation and encapsulation succeed. |
| `+warm_cut` | Reset the client during the first block write. Finish the SPI transfer, consume the ticket and leave the slot empty. |

The [reset bench](../../tb/tb_fram_cleanup.sv) interrupts a write and a
verification read with cold reset and changes the wipe request during
a warm reset. A warm reset leaves the external
memory powered. No test here establishes recovery from an interrupted
supply or rollback resistance across FPGA reconfiguration.

The separate `make -j1 test-key-fram` unit test passed in Icarus and
Verilator. It checks SPI data order and both endpoints of each bank,
the startup delay, rejection of an all-ones status response and refusal
of an out-of-range block before chip select is asserted.

### F-RAM profile timing on 28 December 2026

These results predate verified media erasure.

Seed 1 used Yosys ABC9 and nextpnr router1 on ECP5-85K, CABGA381
speed grade 6. The critical register path ran from Ibex decode to the
boot ROM reset input in 38.86 ns. These results cover the FPGA fabric.
They do not close timing through the external SPI device and wiring.

| Routed metric | F-RAM profile |
|---|---:|
| Clock target | 25 MHz |
| Maximum frequency | 25.73 MHz |
| Setup slack at target | +1.14 ns |
| TRELLIS_COMB | 61,772 (73%) |
| TRELLIS_FF | 18,976 (22%) |
| DP16KD | 66 |
| MULT18X18D | 20 |

The generated `build/ulx3s-crypto-fram.bit` had SHA-256 digest
`c55f212c097b517599a98041f8aa362baad9a193b2a097bb5088e99a8ad4b17a`.
The image unpacked and repacked byte for byte. Physical execution
remains unverified. Loading this image starts the automatic writes
described above.

## Managed ML-KEM lifecycle self-test

**Use a disposable FM25V02A. This image writes automatically.** Each
configuration overwrites bank B at `0x4000–0x510f`. Reserve both banks
as described in the [F-RAM profile](#encrypted-spi-f-ram-board-profile)
and use the same [wiring](ulx3s-policy.md#hardware-setup). Disconnect
other bus masters. No host command is required to start the test.

The [separate fixture](../../boards/ulx3s_managed_kem.sv) drives the
[managed private interface](../key-record.md#managed-lifecycle-and-durable-revocation-intent)
directly. It contains no Ibex, boot ROM or APB adapter. Boot approval,
authorization, isolation and entropy are synthetic. The factory key,
ciphertext, entropy sequence and expected result are public test data.
Do not use the generated key for real traffic. The policy banks,
selector and write-once memory model live inside the FPGA. They survive
the fixture's reset pulses and disappear on reconfiguration or power
loss. No physical fuse is programmed. Repeating this deterministic test
reuses the test key and epoch.

1. Provision the emulated wrapping key, publish Provisioned and generate
   an ML-KEM-768 key. Verify the encrypted F-RAM record before publication.
2. Publish Locked and reset the private service, lifecycle controller and
   policy reader. Restore the key from SPI and wait for the plaintext
   buffer to finish clearing before uploading the known ciphertext.
3. Decapsulate and compare all eight shared-secret words internally
   against `kat/kem_private.mem`. Only the test status leaves the FPGA
   apart from encrypted storage traffic and the SPI control signals.
4. Publish RMA. Reset again before granting isolation for the terminal
   write. Require verified revocation, volatile cleanup and lifecycle
   acknowledgement before reporting success.

```sh
make -j1 test-ulx3s-managed-kem SIM=verilator
make -j1 test-ulx3s-managed-kem SIM=icarus
make -j1 bitstream-ulx3s-managed-kem
```

The build produces `build/ulx3s-managed-kem.bit`. LED bits [2:0] show
`001` during execution, `010` on success and `100` on failure or timeout.
The [simulation](../../tb/tb_ulx3s_managed_kem.sv) decodes external SPI
transactions, checks all 273 writes and 546 reads, and requires a reset
before the terminal OTP write. A second run flips a tag bit during
restore and requires rejection in Locked with no terminal write.

Verilator and Icarus both passed the full sequence in 658,236 clocks
(26.33 ms at 25 MHz) and the corrupted-tag rejection in 450,953 clocks.
The pin-constrained ECP5-85K CABGA381 speed grade 6 build used seed 1.

| Routed clock estimate | Slack at 25 MHz | COMB | FF | BRAM | Multipliers |
|---:|---:|---:|---:|---:|---:|
| 31.23 MHz | +7.97 ns | 29,807 | 8,462 | 31 | 13 |

The bitstream was built with an enum state variable. Icarus required a
five-bit logic declaration for the same state encodings. Yosys emitted
identical attribute-free Verilog after process lowering and optimization
for both declarations. The timing report covers internal clock paths.
Physical board operation and external SPI timing remain unverified.

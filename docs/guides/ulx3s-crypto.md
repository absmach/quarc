# ULX3S Crypto loopback

The [board fixture](../../boards/ulx3s_crypto.sv) drives the public
[APB mailbox](../crypto-mailbox.md) from a local state machine. Only the
25 MHz clock and three status LEDs connect to pins. The test grants slots
0 and 1 locally and supplies synthetic lifecycle authority for a single
Manufacturing to Provisioned transition. Keep this image on an isolated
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
sessions internally and checks isolation after revocation. Two further runs
inject a short public key report and a service timeout indication. Each
must produce the failure LED and revoke the grant before any report clear.
The [service tests](../crypto-mailbox.md) exercise actual watchdog expiry.
A physical pass LED only establishes successful command completion.
There is no hardware
session comparator or external session readback. The fixture cannot
qualify entropy, leakage resistance or physical erasure. Board results
are separate from [out-of-context timing](../crypto-mailbox.md#integrated-ecp5-timing).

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

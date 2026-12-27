# Embedded RoT on ECP5

This experiment estimates the cost of adding shared signing-anchor storage
to one policy domain. Both designs target the ECP5-85K, CABGA381 package,
speed grade 6, with a 25 MHz clock (40 ns period).

## Results for 26 December 2026

One matched placement per profile, seed 1. Yosys 0.72+34 (f91aacab1)
and nextpnr-ecp5 0.11.1-218 (0989c9d4) produced the following routed
estimates. Each resource column uses the device capacity of 83,640.

| Configuration | TRELLIS_COMB | TRELLIS_FF | Internal Fmax | Slack at 25 MHz |
| --- | ---: | ---: | ---: | ---: |
| Core | 2,316 (2.77%) | 518 (0.62%) | 72.42 MHz | 26.19 ns |
| Extended at `0516e7f` | 10,846 (12.97%) | 2,699 (3.23%) | 43.44 MHz | 16.98 ns |
| Extended with reader sharing only | 10,037 (12.00%) | 2,186 (2.61%) | 40.51 MHz | 15.31 ns |
| Extended with reader and retirement sharing | 9,512 (11.37%) | 1,674 (2.00%) | 45.67 MHz | 18.10 ns |

No build used block RAM or hardware multipliers. Packed combinational
cell counts include carry logic and packing overhead. The pre-pack LUT4
counts were 2,288 for core, 10,810 for the original extended profile,
10,001 with reader sharing and 9,476 after retirement reuse.

**Storage cost.** Sharing the [sealed identity snapshot](rot-design-record.md#26-december-2026--share-the-sealed-identity-snapshot)
removed 513 flip-flops and 809 combinational cells. Reusing the pinned pair
for [retirement checks](rot-design-record.md#26-december-2026--reuse-the-sealed-pair-for-retirement)
removed another 512 flip-flops and 525 combinational cells. Together these
changes saved 37.98% of the original extended flip-flops and 12.30% of its
combinational cells. Two pairs of 256-bit identity registers remain. One
holds sealed values across sessions. The other holds expected factory job
values for independent readback. The extended build adds 7,196 combinational
cells and 1,156 flip-flops to the core.

**Timing.** The core critical path runs from the policy store bank selection
register to its denial register. In the final extended configuration
the path runs from a pinned primary identity register to the policy image
capture enable. It includes 5.66 ns of logic and 16.24 ns of routing.
The estimate includes
all paths reported by nextpnr without declaring mutually exclusive mode
paths false. Repeat across placements before treating the margin as stable.

## Configurations

- **Core** synthesizes [quarc_rot_v1](../rtl/rot/quarc_rot_v1.sv) with
  lifecycle, rollback and the two-bank policy controller. The verifier,
  trust policy, locks, health evidence and physical storage are external.
- **Extended** uses the [characterization top](../tb/synth/rot_extended.sv).
  It adds the [shared signing-anchor controller](rot-storage.md), including
  the reader, factory sequencer and retirement controller. The reader drives
  trust validity. Its signer decisions qualify the external verifier and
  recovery checks. Separate private controls carry the maintenance evidence
  and storage acknowledgements. No inputs are tied to simulated approvals.

Both runs expose the parallel interfaces directly. They exclude the CPU,
ROM, signature implementation, storage media, storage drivers, supervisor
and platform-specific execution gates. The harness is for measurement only.

## Reproduction

Use GNU Make, Python 3, Verilator, Yosys and nextpnr-ecp5. Select an
available CPU and keep synthesis and routing serial.

```sh
export PATH=/opt/oss-cad-suite/bin:$PATH
taskset -c 0 make -j1 rot-ecp5
```

The build runs Verilator lint on the extended harness and maps both
profiles with Yosys `synth_ecp5 -abc9`. It runs nextpnr with
`--out-of-context --threads 1 --router router1 --freq 25`. The placement
seed defaults to 1. Set `ROT_SEED=2` for another matched pair. Use
`make -B` to regenerate the netlists and reports after changing tools.

Inspect `build/rot-ecp5/<profile>-<seed>.log` and the matching JSON report.
The [summary script](../scripts/rot_ecp5.py) checks for exactly one clock,
`clk_i`, a 25 MHz constraint and an achieved frequency of at least 25 MHz.
It reports packed combinational cells, flip-flops, block RAMs, multipliers
and estimated slack in ns computed as 40 minus 1000 divided by routed MHz.

## Scope of the timing estimate

Out-of-context routing omits package I/O and global clock promotion.
The report measures internal register paths. It leaves external input
arrival times, output requirements and interconnect to the rest of the
system open. A consumer must time the complete paths through its verifier,
memory locks, storage adapter and fetch gates with the real clock network.
These measurements do not establish board timing, ASIC area or power.

## Separate policy storage measurement, 27 December 2026

Run `make policy-counter-ecp5` for the [Locked runtime counter](policy-counter.md)
including the integrity controller and SPI F-RAM interface. With 16 OTP
slots, ECP5-85K CABGA381 speed grade 6 and placement seed 1, the block
used 1,547 TRELLIS_COMB and 308 TRELLIS_FF, with no block RAM or DSP.
Internal Fmax was 82.34 MHz (+27.85 ns at 25 MHz). This measurement
excludes the OTP adapter and the managed client. The default standalone SE
image uses configuration-initialized registers. The optional SE F-RAM
image integrates this block with four modeled OTP slots and routes at
26.99 MHz for the full design.

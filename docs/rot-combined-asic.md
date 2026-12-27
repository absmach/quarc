# Combined boot ASIC evaluation

[quarc_rot_boot](rot-combined.md) integrates managed policy, slot control,
the SPI NOR backend and a 64-word locked image window. The [layout
configuration](../asic/rot/boot.mk) uses SKY130 HD and the
[40 ns interface constraints](../asic/rot/boot.sdc). One 256-byte
image fits in the staging window. The layout excludes the external
flash device, protected policy memory, recovery source, supervisor,
verifier, processor and pads.

## Reproduce

Use the [five-corner prerequisites](rot-corners.md#reproduction).
All outputs are under `build/asic-rot-boot/`.

| Command | Scope |
| --- | --- |
| `make -j1 test-rot-combined` | RTL, 64 words, modeled verdicts and pin-level NOR |
| `make -j1 test-rot-combined-boot` | Signed rollback, recovery, installation and cold boot on Ibex |
| `make -j1 synth-asic-rot-boot` | Map, check lifecycle state, prove control reset and run two gate simulations |
| `make -j1 check-asic-rot-boot` | Run mapped checks, place and route, extract, replay timing and check DRC and LVS |
| `make -j1 sta-asic-rot-boot` | Replay five cell libraries with the routed interconnect |

## Staging and reset

The mapped block uses 1,494 ordinary flops and 2,080 enabled flops.
The latter hold the 2,048 image bits and the 32-bit synchronous read
register. They account for roughly 62,500 µm² of the 170,011 µm²
synthesis estimate. This implementation measures the cost of a small
register-based window. Production sizing requires a separate study
with a memory macro, including its access time and reset behavior.

The [reset check](../scripts/rot_reset_miter.py) identifies all retained
bits by name, cell type and clock. It compares all other state, read
validity and the external image word in two copies after cold reset.
The copies can start with different image contents. The proof checks
isolation at reset. It does not establish physical erasure. The
[image proof](rot-image.md) separately checks access after loading.

Both zero-delay gate runs use the full mapped capacity and four-word
payloads, with opposing initial flop values. The RTL and signed host
runs use 64-word images. All require a fresh authorized handoff before
execution. The pin model cannot qualify physical power interruption.

## Physical implementation, 27 December 2026

The layout uses a 24% initial core utilization and 0.39 placement
density. The block outline is 843.650 × 843.650 µm (0.712 mm²).
OpenROAD reported 240,534 µm² of final design area. Its finish report
gives +1.786 ns setup and +0.061 ns hold slack at 25 MHz. These are
the more conservative margins used in the main comparison.

[![Combined boot controller layout](assets/quarc_rot_boot.png)](assets/quarc_rot_boot.png)

The mapped and routed netlists preserve all eight lifecycle registers.
The final logic equivalence check passed. KLayout reported zero
design-rule violations and matched the extracted layout to the schematic.

The first extracted layout met the clock target but two drivers missed
transition or load limits at 1.60 V and −40 °C. Increasing those two
drive strengths corrected both nets. The new route exposed two different
weak drivers. The final [sizing hook](../asic/rot/boot_drive.tcl)
covers 23 drivers including the original two and drivers within 15% of
the slow/cold limits on the second route. It checks each original cell
and output net before replacing it. Revisit these choices after changing
the RTL, constraints, tools or library. All final checks use the
unmodified libraries.

The final detailed route required two antenna repair passes with 40
and one additional diode respectively. The router reported zero
remaining design-rule errors, antenna nets or antenna pins.

| Cell model | Supply | Temperature | Setup slack (ns) | Hold slack (ns) |
| --- | ---: | ---: | ---: | ---: |
| Typical | 1.80 V | 25 °C | 13.773 | 0.362 |
| Fast | 1.95 V | −40 °C | 17.349 | 0.062 |
| Fast | 1.95 V | 100 °C | 17.213 | 0.086 |
| Slow | 1.60 V | −40 °C | 2.192 | 0.629 |
| Slow | 1.60 V | 100 °C | 3.709 | 0.915 |

The independent timing runs and the combined replay used the same
extracted interconnect. All five cell corners passed at 25 MHz with
zero total negative slack and no slew or load violations. Preserve
the small hold margin when integrating the controller. Full-chip
timing, interconnect variation, external flash and pad timing, actual
power interruption and foundry signoff remain open.

# SPI NOR controller ASIC evaluation

The [SKY130 HD configuration](../asic/rot/nor.mk) implements
[quarc_rot_nor_storage](../rtl/rot/quarc_rot_nor_storage.sv) with the
default 4096-word capacity per slot. The block contains the flash
adapter, journal controller and SPI master. External flash, I/O pads,
the slot sequencer, policy, verifier and processor are outside this layout.

## Reproduce

Use the [five-corner prerequisites](rot-corners.md) from the repository
root. Outputs go to `build/asic-rot-nor/`. The standalone IP archive
contains the RTL and pin tests. These physical targets use the repository.

| Command | Scope |
| --- | --- |
| `make -j1 synth-asic-rot-nor` | Map, prove reset convergence and replay the pin tests with opposing initial flop values |
| `make -j1 check-asic-rot-nor` | Run the mapped checks, OpenROAD layout, extraction, timing replays, DRC and LVS |
| `make -j1 sta-asic-rot-nor` | Replay the existing layout with five cell libraries and one extracted wiring model |

The [constraints](../asic/rot/nor.sdc) use a 40 ns clock, 0.5 ns
uncertainty and provisional 8 ns maximum I/O delays. The SPI master
divides the core clock by two. Timing at the block boundary does not
qualify the external 12.5 MHz interface. Check pad loads, board delay,
clock skew and device timing before connecting hardware.

The [pin test](../tb/tb_rot_nor.sv) uses two-sector banks in RTL
and five-sector banks in mapped simulation. Only the RTL variant
shortens the busy timeout and tests its expiry. For the separate
Ibex verification path see [firmware storage over SPI](rot-boot.md#firmware-storage-over-spi).

## Extracted results, 27 December 2026

The 487 mapped flops passed the two-copy cold-reset proof. Both mapped
simulations passed. The routed controller has a 295.165 × 295.165 µm
outline (0.0871 mm²) and 39,906 µm² of reported design area. OpenROAD
inserted two antenna diodes during global routing and two more after
detailed routing. Final route and antenna violation counts were zero.
Logic equivalence passed. KLayout returned zero design-rule violations
and matched the extracted layout to the schematic.

[![Routed SPI NOR controller](assets/quarc_rot_nor_storage.png)](assets/quarc_rot_nor_storage.png)

| Cell model | Supply | Temperature | Setup slack (ns) | Hold slack (ns) |
| --- | ---: | ---: | ---: | ---: |
| Typical | 1.80 V | 25 °C | 15.892 | 0.265 |
| Fast | 1.95 V | −40 °C | 18.769 | 0.103 |
| Fast | 1.95 V | 100 °C | 18.838 | 0.102 |
| Slow | 1.60 V | −40 °C | 5.787 | 0.538 |
| Slow | 1.60 V | 100 °C | 8.051 | 0.594 |

All five replays used the same extracted interconnect. They returned
zero total negative slack and no slew or capacitance violations. The
combined replay agreed on the worst setup and hold slack. The ORFS
finish report gave smaller margins of +5.522 ns setup and +0.095 ns
hold. Recheck the narrow hold margin after integration and across
interconnect corners.

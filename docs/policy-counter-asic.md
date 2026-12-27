# Policy counter ASIC evaluation

The [SKY130 HD configuration](../asic/rot/counter.mk) maps the default
[policy counter](policy-counter.md), [word integrity controller](policy-nvm.md#private-media-controller)
and [SPI F-RAM master](policy-fram.md) together. The block checks a
16-slot OTP log, selects the active bank and verifies the Locked record.
The 1,024 bits of physical OTP storage, its technology-specific programming
and sensing circuitry, the F-RAM device and pads are external. The
managed RoT, firmware verifier and processor are also outside this layout.

## Reproduction

Use the [five-corner prerequisites](rot-corners.md#reproduction) from the
repository root. Each target uses a single CPU. Outputs are isolated in
`build/asic-rot-counter/`.

| Command | Scope |
| --- | --- |
| `make -j1 synth-asic-rot-counter` | Map, prove reset convergence and run two gate simulations |
| `make -j1 check-asic-rot-counter` | Include OpenROAD routing, equivalence, extraction, timing replays, DRC and LVS |
| `make -j1 sta-asic-rot-counter` | Replay a finished layout against five cell libraries |
| `make -j1 render-asic-rot-counter` | Render the final GDSII with KLayout |

The [block constraints](../asic/rot/counter.sdc) use one 40 ns clock,
0.5 ns uncertainty and provisional 8 ns maximum input and output delays.
The five cell corners share one extracted wiring model. The SPI master
produces a 12.5 MHz clock at the target frequency. Integration must check
the pad and device timing, OTP adapter paths, reset sequencing, supply
behavior and interconnect variation separately.

## Mapped verification

The [reset proof](../scripts/rot_reset_miter.py) compares two copies from
arbitrary binary initial states. One rising edge with both `cold_ni` and
`por_ni` low must converge all 308 mapped flip-flops. A client reset alone
leaves the SPI engine running to drain accepted commands.

The [gate simulation](../tb/tb_policy_fram.sv) drives the mapped controller
from the managed RoT RTL with a pin-level F-RAM model and independent OTP
fixture. It starts the mapped flops once at zero and once at one. Both
runs exercise interrupted publication, lost acknowledgement, failed
readback, replay of an old bank with matching parity, damaged OTP logs,
same-version wear avoidance and exhaustion after 15 increases. These are
zero-delay functional checks. The ordinary RTL test uses four slots.

## Extracted timing, 27 December 2026

The routed block measures 277.060 × 277.060 µm (0.07676 mm²), with
34,008 µm² of reported design area. OpenROAD inserted five antenna
diodes. Detailed routing finished with zero routing and antenna violations.
Final logic equivalence passed. KLayout reported zero design-rule
violations and a matching layout versus schematic comparison.

[![Routed policy storage controller](assets/quarc_policy_counter.png)](assets/quarc_policy_counter.png)

| Cell model | Supply | Temperature | Setup slack (ns) | Hold slack (ns) |
| --- | ---: | ---: | ---: | ---: |
| Typical | 1.80 V | 25 °C | 18.762 | 0.248 |
| Fast | 1.95 V | −40 °C | 20.517 | 0.106 |
| Fast | 1.95 V | 100 °C | 20.554 | 0.119 |
| Slow | 1.60 V | −40 °C | 12.795 | 0.474 |
| Slow | 1.60 V | 100 °C | 14.164 | 0.600 |

The five independent replays reported zero total negative slack and
zero slew or capacitance violations. All drivers with loads had extracted
parasitics. The combined replay agreed on the worst margins. The ORFS
finish report gave +12.6389 ns setup and +0.104221 ns hold at 25 MHz.
The [clock sweep](se-silicon.md#clock-sweep-on-extracted-sky130-layouts)
checks higher frequencies on the same extracted layout.

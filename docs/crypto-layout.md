# SE development reference on SKY130 HD

This historical experiment places the [Ibex APB reference](crypto-mailbox.md)
from the [Crypto evaluation baseline](crypto-baseline.md) in one OpenROAD
database. It is an SE integration study. It measures neither the [CPU-independent Crypto core](crypto-core.md) nor a complete standalone SE. The top is `quarc_top` with `QUARC_CRYPTO`. It includes Ibex with
16 PMP regions, the measured 32 KiB service ROM, 32 KiB of data RAM, the
mailbox, the private ML-KEM engine and storage for eight volatile key slots. The default generation mask permits slots 1–7.

The [authenticated channel](channel.md), persistent storage and managed
signing have separate integration profiles. The ASIC memory bindings use
`QUARC_SE_SKY130`. The two noise generators terminate at digital ports for
future analog sources. No FPGA oscillators, analog sources, pads or package
are included.

[![KLayout view of the placed Ibex reference](assets/quarc_crypto_service.png)](assets/quarc_crypto_service.png)

## Reading the layout

The four outer columns contain the CPU data banks at the bottom and the
two banks of key shares at the top, one share on each side. The middle
row and center column also contain the ML-KEM work buffers and transform
memories. The narrow spaces between memories contain standard cells and
the power distribution grid. The image combines the post-hold OpenROAD
placement DEF with the standard-cell and SRAM GDSII geometry in KLayout.
Signal routing guides are excluded from the image.

| Resource | Result |
| --- | ---: |
| Evaluation window | 4.200 × 4.900 mm (20.58 mm²) |
| 2 KiB SRAMs | 37 |
| 1 KiB SRAMs | 8 |
| SRAM footprint | 12.0536 mm² |
| Mapped logic before placement | 129,457 cells (1.6128 mm²) |
| Clock sinks | 31,864 |
| Standard cells after hold repair | 159,368 (2.0266 mm²) |
| Row utilization | 26.10% |

The window leaves room for routing experiments. It is not a die-size
estimate. Both supply nets passed OpenROAD connectivity checks. The
abstract SRAM audit found at least 14 vias on each of 180 vertical
supply-ring sides. The power planner skipped some candidate vias.
These checks use LEF geometry. The [SRAM qualification limits](rot-sram.md)
still apply.

## Timing and routing limits

The [25 MHz constraints](../asic/se/se.sdc) use a 40 ns clock, 0.5 ns
uncertainty and input delays of 0.5–8 ns. The placement check passed
after clock synthesis and insertion of 8,166 hold buffers. The typical
corner with estimated placement parasitics gave **+6.1777 ns setup**
and **−2.4351 ns hold** slack. The worst hold path starts at
`slot_mask[6]`. The report also lists 3,502 slew and 63 capacitance
violations. **The Ibex reference has not closed timing.**

The diagnostic global route generated guides for 157,401 nets with
16.60 m of estimated wire. OpenROAD used 29.99% of available routing
capacity overall, but local demand exceeded capacity on all five layers.
Metal 2 accounted for 22,905 of the 53,667 total overflow units.

| Global routing estimate | Result |
| --- | ---: |
| Worst setup slack | +3.3839 ns |
| Worst hold slack | −2.9264 ns |
| Total negative hold slack | −44.2353 ns |
| Slew violations | 14,152 |
| Capacitance violations | 803 |

The worst hold path still starts at `slot_mask[6]`. The router allows
congestion to preserve diagnostic reports, so a successful script exit
does not establish routing closure. Resolve congestion and electrical
violations before detailed routing, extraction, DRC and LVS.

## Reproduction

Use the [development tools](guides/development.md), the pinned Ibex
checkout and the [physical design prerequisites](rot-corners.md#reproduction).
From the repository root, prepare the standard-cell library and both SRAM
sizes, then run the service flow.

```sh
make -j1 synth-asic-rot-counter synth-asic-rot-sram se-ntt-views
scripts/crypto_service_layout.sh
python3 scripts/se_route_report.py build/asic-crypto/service
```

The [synthesis recipe](../asic/crypto/service.mk) checks the library
digests and memory counts. The [floorplan](../asic/crypto/service.tcl)
reuses the SE macro placement checks. The physical stages use the pinned
OpenROAD container with two CPUs. Inspect the logs, timing reports and
databases under `build/asic-crypto/service`. To regenerate the image from
the existing hold database, run `scripts/crypto_service_layout.sh render`.
The renderer downloads the pinned 1 KiB SRAM GDSII on first use and
verifies its SHA-256 digest.

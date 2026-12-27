# RoT timing across process, voltage and temperature

The [SKY130 HD implementation](rot-asic.md) has two builds. Both use the
same SystemVerilog, 40 ns clock, 0.5 ns uncertainty, input and output
budgets and typical synthesis library. Each layout has its own extracted
parasitics. The five scenarios vary standard cell timing while holding
that layout's interconnect model fixed.

## Reproduction

Use Docker, Bash, Python 3, curl, sha256sum and Icarus Verilog. From the
repository root run these targets with one make job.

| Command | Purpose |
| --- | --- |
| `make -j1 check-asic-rot` | Reproduce the original typical-only layout and its physical checks |
| `make -j1 sta-asic-rot` | Replay all five libraries on that layout. Failure is expected on the original design |
| `make -j1 check-asic-rot-mc` | Build and check the five-corner layout |
| `make -j1 sta-asic-rot-mc` | Repeat only the independent timing checks on the existing five-corner layout |

The original run uses `build/asic-rot`. The new run uses
`build/asic-rot-mc`. Keep the two directories separate. Use fresh build
directories after configuration or tool changes. Replay requires the
corresponding final ODB, propagated-clock SDC and SPEF in
`results/sky130hd/quarc_rot_v1/base/`. It analyzes existing artifacts
and does not rebuild stale inputs.

The launcher fetches the five Liberty files from the
[SkyWater HD library](https://github.com/fossi-foundation/skywater-pdk-libs-sky130_fd_sc_hd/tree/9cb2d7cb8ed4619094263614039a61b6b2d22a88/timing)
and verifies [pinned checksums](../asic/rot/corners.sha256) before use.
For offline runs prepopulate the build's `corners/` directory and Docker
cache. Library files and generated layouts stay outside the source tree.

## Independent checks

The [implementation configuration](../asic/rot/multicorner.mk) loads
five timing scenarios during physical design. Repair uses a 0.10 ns
hold margin and 15 percent margins on transition and capacitive load.
After extraction, [OpenROAD replay](../asic/rot/corners.tcl) starts a
separate process for each library. It checks parasitic coverage against
the layout database. Missing data is allowed only on unused output
pins with no sinks. Partial annotation fails the check. Review the
individual `.annotation` and `.log` files alongside `corners/summary.csv`.

The [report checker](../scripts/check_rot_corners.py) requires finite
setup and hold slack and total negative slack at every corner. Negative
slack, transition or load violations, missing measurements and timing
warnings fail the run. The same 25 MHz target applies throughout.

## Original layout replay

| Cell model | Supply | Temperature | Setup slack (ns) | Hold slack (ns) | Slew errors | Load errors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Typical | 1.80 V | 25 °C | 17.862 | 0.110 | 0 | 0 |
| Fast | 1.95 V | −40 °C | 19.987 | −0.157 | 0 | 0 |
| Fast | 1.95 V | 100 °C | 19.986 | −0.117 | 0 | 0 |
| Slow | 1.60 V | −40 °C | 9.890 | 0.371 | 407 | 77 |
| Slow | 1.60 V | 100 °C | 12.372 | 0.412 | 195 | 30 |

The original typical timing was reproduced to the reported precision.
A fast-corner path from a failure register to its output missed hold.
Lengthening the clock period would leave that same-edge constraint
unchanged. The slow corners also require electrical repair. Preserve
these results as the negative regression for the independent check.

## Five-corner layout, 27 December 2026

The first five-corner route fixed hold timing. The slow, cold replay
still found a 0.036206 pF load against a 0.033884 pF limit on the
image bit 207 comparator. This also violated two transition limits.
The [pre-route adjustment](../asic/rot/drive.tcl) selects the XOR by
connectivity, changes its drive strength from 1 to 2, legalizes placement
and updates the affected routes before detailed routing. A changed
comparator mapping requires review. No timing exceptions were added.

| Cell model | Supply | Temperature | Setup slack (ns) | Hold slack (ns) |
| --- | ---: | ---: | ---: | ---: |
| Typical | 1.80 V | 25 °C | 18.195 | 0.277 |
| Fast | 1.95 V | −40 °C | 20.196 | 0.111 |
| Fast | 1.95 V | 100 °C | 20.135 | 0.110 |
| Slow | 1.60 V | −40 °C | 11.549 | 0.505 |
| Slow | 1.60 V | 100 °C | 13.010 | 0.590 |

Each replay reported zero total negative slack, transition violations
and load violations. A [combined check](../asic/rot/scenes.tcl) explicitly
loads the final SPEF for each scene. Its worst setup and hold values
must agree with the independent runs within 0.00001 ns. The default
ORFS finish report gave slightly smaller margins of +11.2376 ns setup
and +0.100632 ns hold. Both checks must pass. Use the smaller margins
when budgeting integration.

The block outline stayed at 331.645 × 331.645 µm. Reported design area
grew from 49,640 to 54,133 µm² (9.1%). The mapped reset proof, gate
replay, all eight lifecycle bit checks and final ORFS equivalence check
passed. The detailed router and antenna checks reported zero violations.

KLayout reported zero DRC violations and a matching LVS comparison on
the revised GDS with the pinned SKY130 HD decks. The output is
`build/asic-rot-mc/results/sky130hd/quarc_rot_v1/base/6_final.gds`.

## Qualification boundary

These experiments cover the policy core alone. Product qualification
still needs interconnect corners, derating for on-chip variation, power
integrity, parent clock and interface constraints, process-specific
signoff and integration of protected storage and the verifier.

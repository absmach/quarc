# Managed policy ASIC evaluation

This build extends the [policy core](rot-asic.md) with the factory
initializer, runtime protected memory adapter and cold-reset ownership
logic in [quarc_rot_managed](rot-managed.md). The factory and runtime
interfaces share the same seven-word storage backend. The NVM macro,
signing-anchor controller, image slots, processor and verifier remain
outside the layout.

## Commands

Use the [five-corner prerequisites](rot-corners.md) and run from the
repository root. These targets operate in `build/asic-rot-managed/`.
The policy-only builds retain their own output directories.

| Command | Scope |
| --- | --- |
| `make -j1 synth-asic-rot-managed` | Map the seven-file design, check lifecycle registers, prove reset convergence and simulate the mapped cells |
| `make -j1 check-asic-rot-managed` | Run synthesis checks, physical design, extracted timing, independent replays, DRC and LVS |
| `make -j1 sta-asic-rot-managed` | Replay the existing layout with five cell libraries and one extracted wiring model |

The [managed configuration](../asic/rot/managed.mk) inherits the common
timing libraries, floorplan targets and repair margins. It omits the
policy-only comparator sizing hook. The [constraints](../asic/rot/managed.sdc)
use the same 40 ns clock, uncertainty and provisional interface budgets
as the original policy core. The word port and its returns are synchronous.
A consuming chip must check both ends of those paths, including the
protected backend, under its real clock and power conditions.

## Routing and fabrication checks

The first layout met the clock target but exceeded five transition
limits on two nets at 1.60 V and −40 °C. The [driver sizing
hook](../asic/rot/managed_drive.tcl) checks both cell types and their
complete fanout before replacing the A32OI and O21AI drivers with
strength 2 cells. It then legalizes placement and updates global routes.
Review the hook if synthesis changes the mapping.

The revised route needed 17 antenna diodes in the first repair pass
and one more after rerouting. During plasma processing, exposed wiring
can collect charge before all the metal layers are connected. A diode
provides a discharge path to protect the gate oxide. See the
[SKY130 antenna rules](https://skywater-pdk.readthedocs.io/en/main/rules/antenna.html).
The final detailed routing check found zero routing errors and zero
antenna violations on nets or pins.

## Extracted results, 27 December 2026

The managed block has 882 mapped flops, a 413.055 × 413.055 µm
outline and 83,684 µm² of reported design area. The mapped reset proof,
both gate simulations, lifecycle register checks and final logic
equivalence check passed.

| Cell model | Supply | Temperature | Setup slack (ns) | Hold slack (ns) |
| --- | ---: | ---: | ---: | ---: |
| Typical | 1.80 V | 25 °C | 17.815 | 0.238 |
| Fast | 1.95 V | −40 °C | 19.822 | 0.068 |
| Fast | 1.95 V | 100 °C | 19.827 | 0.077 |
| Slow | 1.60 V | −40 °C | 11.038 | 0.361 |
| Slow | 1.60 V | 100 °C | 11.995 | 0.643 |

All five independent replays used the same extracted wiring parasitics.
Each reported zero total negative slack and zero transition or load
violations. The combined replay with explicit per-scene parasitics
agreed on the worst setup and hold slack. Use the smaller margins from
the default ORFS finish report for integration planning, +10.881 ns
setup and +0.0643361 ns hold at 25 MHz.

KLayout reported zero DRC violations and a matching LVS comparison
with the pinned SKY130 HD decks. The final layout is
`build/asic-rot-managed/results/sky130hd/quarc_rot_managed/base/6_final.gds`.

## Verification boundary

The mapped reset proof checks convergence from two arbitrary binary
starting states after one sampled cold reset. The fixture uses
Liberty-derived zero-delay models with opposing initial flop patterns.
It replays the storage and execution protocol and forces each Locked
state bit wrong individually during trial. Each case must remove ROM
and application permission, suppress writes and retain a wipe request
after the forced value is released. These checks cover one state and
single-bit errors. They cannot establish physical tamper resistance.

Verify the selected Liberty, constraints and target top before reusing
results. A production qualification also needs memory characterization,
interconnect corners, variation, power integrity, reset sequencing,
test-mode isolation and process-specific signoff.

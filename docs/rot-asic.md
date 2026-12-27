# Quarc RoT physical implementation

See [five-corner timing](rot-corners.md) for the later checks and the
limits of the original typical-only result.

The first ASIC target is the four-file `quarc_rot_v1` policy core on
SKY130 HD. The RTL is shared with the [embedded profile](rot.md).
Its 985 signal pins are internal SoC connections. The outline includes
neither pad ring nor package. The standalone SE and Crypto subsystem
still require their own physical designs.

See the [managed policy implementation](rot-managed-asic.md) for a separate
build with factory and runtime word-port logic.

## Reproduce

Run `make -j1 asic-rot` with Docker. The [launcher](../scripts/asic_rot.sh)
pins the OpenROAD Flow Scripts container by digest, gives it one CPU,
disables networking inside the container and mounts RTL and constraints
read-only. Docker needs the image locally or registry access for the
initial pull. The flow uses Slang, Yosys, OpenROAD and KLayout. Use a
fresh build directory when changing the toolchain or configuration.
Run `make -j1 check-asic-rot` to include the platform DRC and LVS decks.

Look under `build/asic-rot/{results,reports,logs}/sky130hd/quarc_rot_v1/base/`.
Inspect the final GDS, DEF, gate netlist, SDC and SPEF together with
extracted timing and routing reports. An intermediate placement estimate
does not establish timing closure.

## Assumptions

- [Constraints](../asic/rot/constraint.sdc) use a single 25 MHz clock,
  0.5 ns uncertainty, input delay 0.5 to 8 ns, output delay −0.5 to 8 ns,
  0.2 ns input transition and 0.02 pF output load. These provisional
  interface budgets need replacement with parent timing. No false paths
  or multicycle paths are declared.
- [Floorplan](../asic/rot/config.mk) targets 32% utilization and 45%
  placement density. The library corner is typical, 25 °C, 1.8 V.
  This is an evaluation process choice. A product process remains open.
- Apply synchronous cold reset with a running clock before access. Hold
  off fetch, writes and debug during power sequencing. The lifecycle and
  rollback shadows use explicit reset in this profile. Warm reset keeps
  both shadows. Protected storage must restore the durable policy on cold
  boot. Standalone FPGA instances retain configuration initialization.
- No CPU, RAM macro, NVM, firmware verifier, A/B controller, analog
  circuitry, debug transport or test wrapper is included. The floorplan
  cannot be used to estimate total secure element area.

## Release criteria

Repeat timing over process, voltage and temperature corners. Check
reset and power domains, test access, scan isolation, synthesis equivalence,
preservation of security encodings, physical fault behavior, power grid
and foundry signoff decks. Qualify actual nonvolatile storage and memory
macros. An evaluation layout alone cannot authorize production.

## Mapped security checks

`make -j1 synth-asic-rot` stops after synthesis and the gate checks. It
requires Python 3 and Icarus Verilog on the host. The full flow runs the
same checks before placement. The first mapping reduced the lifecycle
register from eight flip-flops to four, despite the RTL keep attribute.
Disabling FSM recoding on that register preserves all eight outputs.
The [structural check](../scripts/check_rot_state.py) fails if the
expected cell or signal naming changes. Review any new mapping before
updating that check.

The [reset proof](../scripts/rot_reset_miter.py) instantiates two mapped
cores with independent unconstrained binary inputs and initial states.
With cold reset asserted, the 520 Q values agree after one sampled edge.
Zero-delay replay with unknown initial flops propagated an X into the
controller phase. The convergence proof addresses that ambiguity for
binary states. It cannot establish physical reset timing or metastability
behavior. Drive cold reset synchronously with a stable supply and clock.

The fixture uses Liberty-derived functional models and replays the
handoff trace from both all-zero and all-one initial register values.
During authorized trial it forces each lifecycle register output to the
opposite value in turn, checks execution denial and a wipe request,
then checks fault retention after release. These checks cover eight
single-bit errors in the Locked state before placement. They do not
establish full netlist equivalence or physical resistance to faults.

## Evaluation run, 26 December 2026

OpenROAD 26Q4-3723-ge545fa7c8a and Yosys 0.68+post a5af9d690 ran
the default profile with a 0.10 ns hold repair margin. The first
trial mapping with the recoded lifecycle state was discarded.

| Measurement | Result |
| --- | ---: |
| Block outline | 331.645 × 331.645 µm |
| Outline area | 0.1100 mm² |
| Core area | 107,353 µm² |
| Design area reported by OpenROAD | 49,640 µm² |
| Utilization | 46% |
| Extracted worst setup slack | +17.862 ns |
| Extracted worst hold slack | +0.1096 ns |
| Setup and hold violating endpoints | 0 |
| Final detailed routing violations | 0 |
| Final antenna violations | 0 |

The routed Verilog retained all eight lifecycle registers. The final
ORFS netlist comparison reported identical circuits. The flow wrote
`6_final.gds` with no missing or orphan cells. The router warned that
some LEF58 enclosure entries without CUTCLASS were skipped. Always
check the merged layout independently of the routing report.

KLayout reported **zero violations** with the bundled SKY130 HD DRC
deck. The LVS comparison of the merged GDS and CDL reported matching
netlists. See `6_drc.log`, `6_lvs.log`, `6_drc.lyrdb` and `6_lvs.lvsdb`.
These results apply to the pinned evaluation decks and the core alone.

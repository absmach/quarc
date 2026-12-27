# Combined boot with 2 KiB SRAM

The [combined boot controller](rot-combined.md) stages 512 words in one
SKY130 SRAM. This gives eight times the capacity of the
[256-byte register layout](rot-combined-asic.md). The portable package
keeps inferred memory and requires no OpenRAM files or CPU.

![Routed Quarc boot controller and 2 KiB SRAM](assets/quarc_rot_boot_sram.png)

The SRAM occupies the upper part of this 960 × 860 µm block. KLayout
rendered the merged GDS from OpenROAD. The results below cover a single
typical corner. The macro still needs process-specific DRC and LVS.

## Implementation

The SKY130 profile sets `AddrBits=9` and defines
`QUARC_ROT_STAGING_MACRO`. The bridge in `asic/rot/sky130_staging.sv`
connects the nine-bit word address and 32-bit data directly to port 0
of `sky130_sram_2kbyte_1rw1r_32x512_8`. All four byte lanes are written
together. Port 1 remains disabled. The model captures commands at the
rising edge and returns read data after the falling edge.

Loading and reading are mutually exclusive. The window owns the length,
lock, verifier and execution grants. Only an authorized response can
expose the SRAM output. Reset or abort invalidates the image without
erasing the cells. A shorter reload leaves the old tail inaccessible.
Use a separate scrub policy if the system requires physical erasure.

The slot controller reserves one length word plus 512 payload words per
slot. The logical second header moves from word 66 to word 514. The SPI
NOR backend still allocates a whole sector to each of these slots.
The signed fixture uses a 64-word image. The standalone window test
exercises all 512 words.

## Reproduce

Run from the repository root with Docker, Icarus, Verilator and the
[reference host dependencies](rot-boot.md). The first run downloads
the model, LEF, GDS, Liberty and LVS netlist from a
[pinned VLSIDA revision](https://github.com/VLSIDA/sky130_sram_macros/tree/965df150c754fe2b3f93a0bd1f9883eb114279b2/sky130_sram_2kbyte_1rw1r_32x512_8).
The build verifies each file against `asic/rot/sram.sha256`. The cache
and generated files stay in `build/asic-rot-sram32`. Start with a fresh
build directory after changing views, placement hooks or constraints.

```sh
make -j1 audit-asic-rot-sram
make -j1 test-rot-sram
make -j1 test-rot-sram-boot
make -j1 synth-asic-rot-sram
make -j1 place-asic-rot-sram
make -j1 cts-asic-rot-sram
make -j1 grt-asic-rot-sram
make -j1 check-asic-rot-sram
make -j1 render-asic-rot-sram
```

The full check runs the physical finish stage and then tests timing,
connectivity, DRC and LVS. Expect a nonzero exit while SRAM qualification
remains open. The individual targets are `metal-asic-rot-sram`,
`drc-asic-rot-sram` and `lvs-asic-rot-sram`. Rendering uses the completed
GDS even if a qualification test fails.

The window and combined SPI tests use the OpenRAM behavioral model.
The script moves the memory declaration before its first diagnostic
reference for Icarus. The Ibex test runs signed recovery at a 40 ns
clock period. It passed rollback rejection, authenticated repair,
retention of the version floor and a cold boot from the repaired flash.
Ibex remains outside the synthesized top. Synthesis checks
for one macro and eight lifecycle registers, then replays the controller
with zero and one initial flip-flop states. Both initial states passed
with zero-delay standard cells. The generic window proof covers the
inferred memory implementation.

## Physical evidence

| Check | Result |
| --- | --- |
| SRAM dimensions | 683.10 × 416.54 µm |
| Synthesis area including SRAM | 377,932 µm² |
| Block outline | 960 × 860 µm |
| LEF and GDS supply pin overlaps | 0 on met3 and met4 |
| Power grid connectivity | VDD and VSS connected, 15 via arrays per vertical ring segment |
| Post-CTS setup / hold slack at 25 MHz | +9.1334 / +0.0989 ns |
| Global-route setup / hold slack at 25 MHz | +9.0833 / +0.1000 ns |
| Slew / capacitance violations at both stages | 0 / 0 |
| Global-route antenna violations after repair | 0 |
| Extracted setup / hold slack at 25 MHz | +9.2860 / +0.0786 ns |
| Extracted slew / capacitance violations | 0 / 0 |
| OpenROAD detailed routing / antenna violations | 0 / 0 |
| Post-route logic equivalence | Pass |

The audit compares LEF supply pins with labeled GDS pin rectangles
on 70/5 and 71/5. It checks drawing coverage on 70/20 and 71/20.
OpenROAD separately checks the power nets and both sides of each
supply ring. These checks do not establish internal continuity or LVS.

OpenROAD initially exceeded the 40 ps maximum address transition on all
nine pins. The post-placement hook selects each dedicated address buffer
by connectivity, checks its type, changes the drive strength and moves
the second bottom-edge driver closer to the SRAM. The clock-tree stage
repairs hold timing. The post-CTS check uses placement parasitics and the
original 1.80 V, 25 °C libraries. The placement stage alone is diagnostic.

## Detailed routing and extraction

The global router inserted 147 jumpers and 119 diodes. Detailed routing
exposed 25 additional antenna violations. Three repair passes inserted
27, six and one diode respectively. The resulting route had no antenna
violations, but extraction showed that SRAM output 21 drove 34.00 fF
against a 27.56 fF limit. Its first buffer sat 137 µm away.

Before inserting filler cells, `sram_output.tcl` checks the driver,
load, row and location before moving that buffer to a free site near the
pin. It reroutes both affected nets and checks the resulting routing
and antenna reports. The extracted load fell to 3.31 fF. Rerun this
step from a clean build after changing the design or flow. The placement
check deliberately stops if the expected buffer or location changes.

Replaying the extracted wiring with the original typical libraries
confirmed positive setup and hold slack. All 219 drivers without
parasitics were unused outputs. No driver was partially annotated.

## Physical verification limits

The final layout passed across 50,093 pins on 16,283 electrical nets,
including all 93 required SRAM pins. The checker found no missing metal,
opens or shorts.

The metal check reads the merged GDS and probes the routed pin locations
from OpenDB. It includes local interconnect, polysilicon, contacts,
metal 1 through metal 5, and top-level terminal shapes. It accounts for
the zero-ohm connections in SKY130 HD constant cells. This checks opens
and shorts at sampled endpoints. It cannot verify the transistor circuit.

The SKY130 HD KLayout deck reported 256,958 markers on the standalone
SRAM and 256,958 on the merged block. Comparing cell names, rule IDs,
geometry and multiplicity produced zero additional and zero missing
markers. The comparison still returns failure. The project has no waiver
for the macro. In particular, 237,702 markers are metal 1 contact
enclosures (m1.4). The remaining markers concern local interconnect
and contacts. Review these rules with the macro provider against a
process deck appropriate for these bitcells.

The stock KLayout SPICE reader recognizes zero device declarations in
the SRAM reference. It sees four primitive families as empty subcircuits,
including the special latch and pass devices. The LVS preflight rejects
that reference before comparison. Use a compatible SKY130 SRAM extraction
deck and device models before claiming a transistor-level match.

## Standalone SRAM device checks

Magic 8.3.721 extracted the original 512×32 GDS with the SKY130A
`ngspice(si)` style. Netgen 1.5.337 compared the full array against
the pinned `.lvs.sp` file using the SKY130A device setup. Both decks
come from the [Volare SKY130 release](https://github.com/chipfoundry/volare/releases/tag/sky130-fa87f8f4bbcc7255b6f0c0fb506960f531ae2392).
These checks cover the standalone macro. The merged block still needs
transistor-level qualification.

| Check | Local result |
| --- | --- |
| Magic full Euclidean DRC | Failed, 2,234,922 errors |
| Netgen devices after reduction | 173,119 on each side |
| Netgen nets | 36,670 on each side |
| Full-array topology | Unique match after flattening |
| Device properties | Failed, 33,156 special PFET instances |

The isolated bitcell initially differed by two nets. Netgen flattened
the hierarchy and resolved the connectivity differences. The remaining
property errors all concern `sky130_fd_pr__special_pfet_pass` devices.
Magic extracted W/L of 140/80 nm. The reference specifies 70/150 nm
for these devices. Each affected instance contributed one width and
one length error. The checker rejects this result even though Netgen
reports a unique topology match. No dimensions or tolerances were changed.

The [provider build log](https://github.com/VLSIDA/sky130_sram_macros/blob/965df150c754fe2b3f93a0bd1f9883eb114279b2/sky130_sram_2kbyte_1rw1r_32x512_8/sky130_sram_2kbyte_1rw1r_32x512_8.log)
records 32 DRC errors and an LVS match. Its
[DRC script](https://github.com/VLSIDA/sky130_sram_macros/blob/965df150c754fe2b3f93a0bd1f9883eb114279b2/sky130_sram_2kbyte_1rw1r_32x512_8/run_drc.sh)
stages abstract bitcells. Our full Magic run reads raw GDS without those
substitutions. Magic and KLayout apply different rules and count markers
differently. None of these totals should be subtracted from another.
The source of the dimension differences is unresolved. Obtain the
provider's original tool and technology revisions or corrected views and
repeat both checks before accepting the macro.

### Reproduce the standalone checks

Run the following targets separately. Both currently exit with errors.
They are independent of the ORFS merged-block checks.

```sh
make -j1 macro-drc-asic-rot-sram
make -j1 macro-lvs-asic-rot-sram
```

The first invocation builds local tools under `build/rot-sram-tools`
from SHA-256-checked archives. This needs curl, tar with zstd support,
GCC, GNU Make, Tcl/Tk development files and the normal Magic build
dependencies. Override `TCL_CONFIG_DIR` and `TK_CONFIG_DIR` if needed.
Reports are under `build/asic-rot-sram32/magic-{drc,lvs}/run.*`.
Allow several GiB for full-array comparison. The LVS extraction skips
parasitic calculations. The timing flow still uses OpenRCX.

## Rejected macro and limits

The ORFS 64×256 variant had 260 supply overlaps in the LEF and labeled
GDS metal 3 rectangles. For example, the VDD pad at (163.770, 101.575) µm
and the ground pad at (163.770, 101.635) µm each measure 0.490 µm square.
They share 0.430 µm of height inside the macro. The bundled 44×64, 80×64
and 128×256 variants also had overlaps. The new profile leaves those
files unchanged.

The five-corner results for the register layout do not apply here.
SRAM DRC and LVS qualification, supply integrity, memory test and
production firmware sizing remain open.
The policy memory, signing key authorization and signature verifier
are still external to this physical block.

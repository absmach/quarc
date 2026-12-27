# Standalone SE silicon planning

## Product and process recommendation

Plan one standalone component, Quarc SE. Deliver RoT and Crypto as
integrable [IP profiles](ip-family.md). A test vehicle for a memory
or entropy circuit can answer a qualification question without creating
a second commercial device.

Keep SKY130 HD as the reproducible physical design reference. The
[open PDK status](https://skywater-pdk.readthedocs.io/en/main/status.html)
describes the public release as experimental. A production decision needs
a supported signoff flow and real memory and security IP. Compare a mature
40 nm embedded-memory option against a 22 nm low-power offering such as
[GF 22FDX](https://gf.com/technologies/cmos/fdx-fd-soi/). The 40 nm
comparison has a relevant precedent in [ST's secure MCUs](https://www.st.com/resource/en/product_presentation/st_secure_solutions_secure_automotive.pdf).
Request the exact OTP, rewritable NVM, SRAM, ROM, entropy, voltage monitor,
pad and test options. Confirm access, licensing, qualification, lifetime
writes, retention and minimum order. Evaluate physical countermeasures
and provisioning with the selected macros. Rewritable NVM alone cannot
guarantee the write-once behavior required by the [counter](policy-counter.md).

Compare energy per operation, standby power, package, test, engineering
and wafer costs at realistic volumes. Revisit 7 nm if measured workload
or host integration justifies the port. No commercial-node implementation,
pricing or access agreement is assumed.

## Prototype fit and cost

[ChipFoundry's commercial terms](https://chipfoundry.io/commercial-terms)
list a standard project at USD 14,950 with 100 QFN parts, ten of them
assembled on daughter cards, plus an evaluation board. Two standard
submissions at the same price would total USD 29,900 in shuttle charges.
These figures exclude engineering, custom IP, additional test work and
certification. They apply only if the design qualifies for the standard
offering. The [OpenFrame padframe](https://platform.chipfoundry.io/marketplace/item/openframe)
offers approximately 15 mm² of user area. Confirm the exact shuttles,
permitted macros and price before booking.

The [standalone SE fixture](guides/ulx3s-policy.md) has 13 large writable
arrays after coarse synthesis. A first packing experiment allocates
[512 × 32 macros](rot-sram.md) separately to each array. Each occupies
683.10 × 416.54 µm. This assumes one read and one write can be served and
does not price extra ports, multiplexing, power or routing channels.

| Use | Organization | Logical KiB | Example macros |
| --- | --- | ---: | ---: |
| Data RAM | 8,192 × 32 | 32 | 16 |
| Private banks | 2 × 4,352 × 32 | 34 | 18 |
| Transform memories | 6 × 256 × 12 | 2.25 | 6 |
| Vector and accumulator | (768 + 256) × 24 | 3 | 3 |
| Public key and ciphertext | (296 + 272) × 32 | 2.21875 | 2 |
| Total | 13 arrays | 73.46875 | 45 |

This packing costs **12.804 mm²** before standard cells. The last two
arrays have two inferred read ports each. Resolving their access schedules
may require additional copies or arbitration. The reference SRAM has open
physical verification issues. The estimate demonstrates a capacity problem
and does not qualify this memory for fabrication.

### Logic area sensitivity

After preparing the libraries with `make -j1 synth-asic-rot-counter`,
run `make -j1 estimate-asic-se` with the FPGA build prerequisites and
Yosys 0.72+34. The experiment uses the SE F-RAM fixture, flip-flop Ibex
register file and the SKY130 HD typical library. Yosys maps the small
arrays and the actual sparse version-2 boot image into logic. It retains
13 large writable arrays for macro planning. Check the memory list and
unknown-area cells in `build/se-area/map.log`. The two noise generators
are black boxes. OTP is still the lab model. A full production ROM,
technology-specific security IP, physical test and integration overhead
are unpriced.

The quick ABC mapping yields about **1.251 mm²** of standard cells.
Using 45 example macros, a 45% logic utilization assumption gives about
15.58 mm² total and a 32% assumption gives 16.71 mm². These figures
divide logic area by utilization and add the macro footprints. They
exclude dedicated channels and halos. They are planning scenarios, not
a floorplan. Do not book a standard slot on this evidence. First obtain
qualified macro views, check port compatibility and compare denser
packing or a smaller prototype memory configuration against firmware
and key-storage requirements. Request a custom quote if the complete
floorplan exceeds the shuttle allocation.

### 32 KiB SE with SKY130 SRAMs

Keep **32 KiB of data RAM** as the development and silicon baseline.
The small assembly boot test exercises only part of the firmware contract.
The C startup code sets the stack pointer to 0x1C000. In the inspected
software ML-KEM reference build, `size fw/build/boot_mlkem_sw.elf` reports
5,696 bytes of BSS. The disassembly in `fw/build/boot_mlkem_sw.lst` shows
the following nested stack allocations.

| Function | Frame bytes |
| --- | ---: |
| main | 2,848 |
| mlkem_decaps | 1,904 |
| pke_encrypt | 5,696 |
| add_product | 1,072 |

That path reserves 17,216 bytes including BSS. It exceeds 16 KiB by
832 bytes even with the initial stack pointer moved down. This is a
build-specific static estimate. The hardware engine uses separate private
memory. Measure the stack high-water mark with the intended command,
update and interrupt workloads before freezing production capacity.

The optional SKY130 build sets `Compact=0`, `OmitSlotZero=1` and
`QUARC_SE_SKY130`. The [bank adapter](../asic/se/sky130_bank.sv)
uses port 0 for mutually exclusive reads and writes. The registered
bank index selects the response while the next request can change banks.
The model captures requests on rising edges and produces data after
falling edges. Check the half-cycle timing path in physical design.

| Storage | Logical words | Connected macros |
| --- | ---: | ---: |
| CPU data RAM with byte enables | 8,192 | 16 |
| Private share 0 | 3,808 | 8 |
| Private share 1 | 3,808 | 8 |
| CPU transform | 2 × 256 coefficients | 2 |
| Private transforms | 2 domains × 2 × 256 coefficients | 4 |
| ML-KEM vector | 512 + 256 coefficient pairs | 2 |
| ML-KEM accumulator | 256 coefficient pairs | 1 |
| Public key | 296 | 1 |
| Ciphertext | 272 | 1 |
| **Total** | **69.21875 KiB logical** | **43** |

All seven SE slot IDs remain usable. The adapter blocks addresses beyond
the logical depth. Reset scrubs all addressable private words. The 288
unused rows per share never receive key data. CPU RAM still requires
firmware initialization. Portable RTL and FPGA defaults remain unchanged.

Run `make -j1 test-se-sram` to prepare the [pinned views](rot-sram.md)
and exercise the bus, slot controller, private ML-KEM engine and Ibex
boot against the OpenRAM simulation model. Then run
`make -j1 estimate-asic-se-sram` with the logic libraries prepared above.
Synthesis requires 35 large and eight small SRAM instances and zero
remaining inferred memories after mapping. The report checks the instance
paths and accounts for the two LEF footprints separately.

#### ML-KEM scratch and public buffers

The [memory schedule](../asic/se/kem_memories.svh) drives five
[SRAM instances](../asic/se/sky130_kem.sv). The vector crosses banks
at index 512. The accumulator requests a coefficient one cycle before
its consumer, including across wrapping indices. Both scratch arrays
overwrite all logical words on cleanup. The final scrub cycle also reads
cleared row zero through each scratch read port. The testbench inspects
the physical arrays after successful operations, rejection and abort.

Each public buffer uses one read port for engine and MMIO access.
Only authorized idle reads can return data to MMIO. The request owner
is registered alongside the SRAM command. Hash prefetch advances on
accepted words and holds during backpressure. Simulation checks request
addresses at consumption, simultaneous access, bounds, collisions and
readback beyond both public buffers. No read replicas are needed in this
implementation. The portable inferred-memory implementation retains
its original timing and remains the target of the scratch scrub proof.
The SRAM implementation has functional simulation coverage.

#### Transform SRAMs

The [SKY130 primitive](../asic/se/sky130_ntt.sv) substitutes a separate
[256 × 32 OpenRAM macro](https://github.com/VLSIDA/sky130_sram_macros/tree/965df150c754fe2b3f93a0bd1f9883eb114279b2/sky130_sram_1kbyte_1rw1r_32x256_8)
for each of the six inferred 256 × 12 memories. It writes the upper
20 bits as zero. Each macro measures 479.78 × 397.50 µm. Together they
save 0.563 mm² compared with six 512-row macros. The two butterfly operands
can use different row addresses, and reads and writes can overlap.
Each bank uses port 0 for writes and port 1 for reads. The two private
domains have separate memories and output registers.

The model invalidates the previous output after each rising edge.
The adapter forwards new data directly on read cycles and retains the
last response across idle cycles. During the second half of a wipe,
the controller rereads a cleared row to clear the retained response.
Run `make -j1 test-se-ntt` for the four-state bank and transform tests.
The latter inspects both retained outputs and every physical row after
wipe, then repeats the forward transform. The build verifies the model,
LEF and typical Liberty hashes in [ntt.sha256](../asic/se/ntt.sha256).
The public model delay is illustrative. Qualification of physical views,
read timing, DRC and LVS remains open.

#### OpenROAD macro floorplan

![OpenROAD placement of 43 SRAMs in the exploratory SE window](assets/quarc_se_floorplan.png)

Run `make -j1 floorplan-asic-se` after preparing the SRAM views and
standard-cell library as above. The target exports the digital netlist,
replaces the two analog noise-source instances with external connections
for the floorplan, and runs [OpenROAD](../asic/se/floorplan.tcl) with
one thread. Look in `build/se-area-sram/` for the DEF, OpenDB database,
macro coordinates, SVG and log. To refresh the documentation image run
`rsvg-convert build/se-area-sram/floorplan.svg -o docs/assets/quarc_se_floorplan.png`.

The exploratory 3,540 × 4,230 µm window covers 14.9742 mm². Its aspect
ratio is an engineering assumption. The floorplan reserves a 10 µm
perimeter before site snapping and 5 µm per side around each SRAM.
The two private slot banks occupy opposite sides of the upper array.
OpenROAD placed all 43 macros without overlap. Cutting the standard-cell
rows around them left 2,203,300 sites.

| OpenROAD measurement | Result |
| --- | ---: |
| SRAM footprints | 11.4845 mm² |
| Mapped standard cells | 1.2603 mm² |
| Available standard-cell rows | 2.7568 mm² |
| Required row utilization | 45.72% |

The simpler area model at 45% utilization gives 14.285 mm² without
clearance, 14.745 mm² at 5 µm per side and 15.212 mm² at 10 µm.
It omits perimeter and site losses. Use the actual row count when
evaluating this particular geometry.

This is a digital test vehicle. It excludes analog sources, production
OTP, pads and physical test logic. Confirm the shuttle boundary and
qualify the SRAMs before making a fabrication decision.

#### Power, placement and clock tree

Run `make -j1 power-asic-se`, `make -j1 place-asic-se` or
`make -j1 cts-asic-se` from the repository root with the prerequisites
above. Each includes the earlier stages. The pinned OpenROAD container
uses one CPU. To replay individual stages from existing checkpoints,
run `scripts/se_floorplan.sh STAGE` in the following order.

| Stage | Output or check |
| --- | --- |
| floorplan | Fixed memories, exported noise-source connections and cut rows |
| power | Tie cells, global supply connections and the platform PDN |
| audit | Direct via coverage of each SRAM power and ground ring |
| place | Pin positions, tie fanout, port buffers and global placement |
| legalize | Electrical repair, legal placement, timing and connected supplies |
| cts | Clock insertion and legalization |
| verify | Propagated clock timing, cell inventory and power checks |
| hold | Hold repair with 0.1 ns margin and a fresh placement check |

Rerun all downstream stages when changing a checkpoint. Each log and
database lives under `build/se-area-sram/`. Check the command exit status
and the stage log before using a database. Timing violations are measured
results. A successful command alone cannot establish closure.

The first run used probe buffers during electrical repair. Their met5
power pins left 192 VDD pins disconnected after placement even though
the empty grid passed. The flow now excludes probe and low-power cells
from the SKY130 SE mapper and resizer and rejects their presence in the
physical database. Both power grids pass connectivity checks. Each of the
172 vertical supply-ring sides has at least 14 direct via connections.
The grid generator skipped 233 candidate met4-to-met5 vias. See
`failed_vias.rpt` for their locations. Connectivity alone says nothing
about voltage drop, electromigration or manufacturability.

The timing experiment uses the typical 1.8 V, 25 °C libraries, a 40 ns
clock, 0.5 ns uncertainty and provisional I/O budgets in
[se.sdc](../asic/se/se.sdc). The exported noise inputs use those same
budgets. The worst pre-repair hold path starts at a noise input. Model
the actual analog interface and its clock-domain crossings before
signoff. The FPGA power-on sequence also needs an ASIC reset source.

![SE standard cells and memories after hold repair](assets/quarc_se_placement.png)

The diagram uses cell bounding boxes from the post-repair OpenDB
checkpoint. Regenerate it with `python3 scripts/se_floorplan_svg.py --stage hold`
and `rsvg-convert -w 2000 build/se-area-sram/hold.svg -o docs/assets/quarc_se_placement.png`.
The drawing omits wires. Labels identify physical memory banks, so the
eight macro indices per share differ from the seven logical slot IDs.

| Stage | Standard cells | Row utilization | Setup slack | Hold slack |
| --- | ---: | ---: | ---: | ---: |
| Legal placement | 130,006 | 52.02% | +6.9692 ns | −0.7984 ns |
| Clock tree | 134,406 | 55.03% | +7.2249 ns | −2.4083 ns |
| Hold repair | 142,396 | 57.93% | +7.1823 ns | +0.0931 ns |

The first hold pass hit a 5% buffer cap. A 12% cap allowed insertion
of 7,990 hold buffers while keeping the timing constraints fixed.
Both setup and hold pass with placement parasitics at the typical corner.
The post-repair electrical report still lists 1,572 maximum transition
and 221 maximum capacitance violations. The SRAM address pins are
particularly demanding with a 40 ps transition limit. Check local driver
strength, distance to pins and macro access channels. A clean timing
summary requires electrical checks and a routed parasitic model too.


#### Global routing experiment

Run `make -j1 grt-asic-se` for the whole experiment or
`scripts/se_floorplan.sh route` from the checked hold database.
OpenROAD reserves 20% of routing resources, uses met1 through met5
for signals and met3 through met5 for clocks, and attempts ten
congestion iterations. The diagnostic run allows overflow so it can
save reports and estimate wire delays even on congested layouts.
Inspect the final routing report before using the timing numbers.

![SE global routing congestion markers](assets/quarc_se_congestion.png)

The router reported **97,382 units of overflow** across 141,178 nets
despite 54.41% aggregate resource use. It disabled non-default routing
rules on ten congested nets including the clock. The report lists
10,000 horizontal and 10,000 vertical markers. This subset shows hot
spots near the lower CPU RAM banks, upper public buffers and right
transform group. Use the per-layer totals in `route.log` to quantify
overflow. To reproduce the picture, run
`python3 scripts/se_floorplan_svg.py --stage route` followed by
`rsvg-convert -w 1800 build/se-area-sram/route.svg -o docs/assets/quarc_se_congestion.png`.

| Layer | Resource use | Overflow |
| --- | ---: | ---: |
| met1 | 56.42% | 10,307 |
| met2 | 69.13% | 71,835 |
| met3 | 45.31% | 3,144 |
| met4 | 38.34% | 9,806 |
| met5 | 27.50% | 2,290 |

Global-route parasitics yield +5.9234 ns setup slack, −0.5748 ns
hold slack and −16.8375 ns total negative hold slack. The worst hold
endpoint is bit 10 of the write data at private share 0, bank 3.
There are 8,378 transition and 667 capacitance violations. These are
diagnostics from an overfull route. **The 14.97 mm² experiment has
not demonstrated a routable SE at 25 MHz.**

#### Wider SRAM channels

The second experiment keeps the same mapped netlist, 32 KiB data RAM,
seven usable slots, 25 MHz clock, user window and routing settings.
Four columns of 2 KiB SRAMs flank a central column of 1 KiB SRAMs.
Row gaps between large banks grow from 27.46 to 53.46 µm. The outer
vertical gaps grow from 20.90 to at least 39.90 µm. The lower four
rows mirror across the horizontal axis to face the primary memory
ports toward the center. All 172 supply-ring sides retain at least
14 direct vias each. PDN generation skipped 246 candidate vias.

After design repair, [drive.tcl](../asic/se/drive.tcl) adds a local
non-inverting buffer to each of 470 active SRAM address inputs.
The legalizer can move these buffers. The experiment changes both
placement and buffering, so it cannot isolate their individual effects.

Run `make -j1 grt-asic-se-channels` for a fresh build. To compare the
same mapped design against an existing baseline, run the following
from the repository root. The alternate layout uses `build/se-channels`
and preserves the baseline checkpoints.

```sh
for stage in floorplan power audit place legalize cts verify hold route; do
    SE_LAYOUT=channels scripts/se_floorplan.sh "$stage" || exit 1
done
python3 scripts/se_route_report.py build/se-area-sram build/se-channels
python3 scripts/se_floorplan_svg.py --work build/se-channels --stage route
```

![SE congestion with wider SRAM channels](assets/quarc_se_channels.png)

| Global route metric | Original | Wider channels + address buffers |
| --- | ---: | ---: |
| met1 overflow | 10,307 | 34,176 |
| met2 overflow | 71,835 | 110,064 |
| met3 overflow | 3,144 | 10,488 |
| met4 overflow | 9,806 | 36,955 |
| met5 overflow | 2,290 | 3,099 |
| **Total overflow** | **97,382** | **194,782** |
| Wire length | 12,675,106 µm | 14,160,366 µm |
| Nets with non-default rules disabled | 10 | 41 |
| Setup slack | +5.9234 ns | +7.0990 ns |
| Hold slack | −0.5748 ns | −0.1188 ns |
| Total negative hold slack | −16.8375 ns | −1.7325 ns |
| Transition violations | 8,378 | 9,646 |
| Capacitance violations | 667 | 552 |
| Address transition violations | 470 | 363 |
| Worst address transition | 11.89 ns | 0.21 ns |

**Keep the original floorplan as the default.** The wider layout used
62.42% of available routing resources, with more overflow on every
layer. Even the improved address transition exceeds the 0.04 ns limit.
Placement timing after 7,751 hold buffers was +8.0246 ns setup and
+0.0852 ns hold. The worst routed hold estimate moved to a register
in the SHA3 core. Both layouts need congestion and electrical repair
before detailed routing.

#### Address buffers on the original placement

For a fresh build run `make -j1 grt-asic-se-drivers`. For the controlled
comparison below, reuse the original global placement and macro
coordinates. Both files matched the baseline byte for byte.

```sh
mkdir -p build/se-drivers
cp build/se-area-sram/global.odb build/se-area-sram/macros.tsv build/se-drivers/
for stage in legalize cts verify hold route; do
    SE_LAYOUT=drivers scripts/se_floorplan.sh "$stage" || exit 1
done
python3 scripts/se_route_report.py build/se-area-sram build/se-drivers
```

First compare legal placement before clock-tree synthesis.

| Legal placement metric | Original | Original + buffers | Wider channels + buffers |
| --- | ---: | ---: | ---: |
| Worst address transition | 5.37 ns | 0.18 ns | 0.14 ns |
| Address transition violations | 470 | 358 | 355 |
| All transition violations | 1,438 | 1,284 | 2,383 |
| Capacitance violations | 216 | 216 | 45 |
| Setup slack | +6.9692 ns | +6.9659 ns | +7.6937 ns |
| Hold slack | −0.7984 ns | −0.7984 ns | −0.7984 ns |

The register clock tree retained 2,071 leaf buffers and 8–9 levels.
After inserting 7,995 hold buffers, the design had 142,864 standard
cells and used 58.28% of the rows. Placement and both supply checks
passed. Estimated setup and hold slack were +7.1871 and +0.0914 ns.

Global routing increased overflow by 8.8% relative to the original.
Of the 8,547 additional units, 6,517 were on met2. The worst address
transition fell from 11.89 to 0.80 ns, still 20 times the limit. The
two slowest address transitions were on the CPU transform's second
bank. The worst setup path starts at Ibex instruction bit 20.

#### Placing buffers beside the address pins

The first two buffer experiments chose only the top or bottom edge.
Many address pins are on the left or right. In the original layout
308 of the 470 buffer outputs ended up over 100 µm from their pins.
The median was 163.782 µm and the maximum was 425.430 µm. These are
Manhattan distances between pin centers, excluding routing detours.

The `edges` experiment chooses the nearest of all four edges using
placed pin coordinates. At the outer core boundary the available
row fragments are 4.60 and 5.06 µm wide. These use 4.14 µm wide
`buf_6` cells in place of 7.36 µm wide `buf_12` cells. The experiment
therefore changes both position and drive strength at the boundary.

For a fresh build run `make -j1 grt-asic-se-edges`. To start from the
original placement, use the commands below.

```sh
mkdir -p build/se-edges
cp build/se-area-sram/global.odb build/se-area-sram/macros.tsv build/se-edges/
for stage in legalize cts verify hold route; do
    SE_LAYOUT=edges scripts/se_floorplan.sh "$stage" || exit 1
done
for layout in drivers edges; do
    SE_LAYOUT="$layout" scripts/se_floorplan.sh address_distance || exit 1
done
python3 scripts/se_route_report.py build/se-area-sram build/se-drivers build/se-edges
```

After 8,022 hold buffers, placement and supply connectivity passed
with 142,891 standard cells, +6.9142 ns setup and +0.0948 ns hold.
The global route had 141,681 nets and used 54.62% of routing resources.
All three columns below use the original macro locations and the same
25 MHz constraints. The last two columns add local address drivers.

| Global route metric | Original | Top/bottom only | Nearest edge |
| --- | ---: | ---: | ---: |
| met1 overflow | 10,307 | 10,892 | 9,632 |
| met2 overflow | 71,835 | 78,352 | 71,741 |
| met3 overflow | 3,144 | 3,609 | 3,717 |
| met4 overflow | 9,806 | 10,844 | 9,919 |
| met5 overflow | 2,290 | 2,232 | 2,216 |
| **Total overflow** | **97,382** | **105,929** | **97,225** |
| Wire length (µm) | 12,675,106 | 12,813,693 | 12,730,037 |
| Nets with non-default rules disabled | 10 | 6 | 11 |
| Setup slack (ns) | +5.9234 | +2.7064 | +2.9700 |
| Hold slack (ns) | −0.5748 | −0.1013 | −0.2908 |
| Total negative hold slack (ns) | −16.8375 | −0.8298 | −2.0522 |
| Transition violations | 8,378 | 7,951 | 7,773 |
| Capacitance violations | 667 | 663 | 670 |
| Address transition violations | 470 | 361 | 175 |
| Worst address transition (ns) | 11.89 | 0.80 | 0.22 |

The nearest-edge run reduced median distance to 10.110 µm. Nine
connections still exceeded 100 µm. Seven were on bottom-row CPU
banks and two on the top vector bank. No legal rows sat directly
beside those pins. Two bank 0 buffers moved across the macro, up to
425.430 µm from the pin. The `address_distance` stage records each
connection in `address-distance.tsv`. Matching SRAM and pin names
against `route-electrical.txt` shows violations on 67 of 69 inputs
driven by `buf_6` and 108 of 401 driven by `buf_12`. Cell strength
and boundary location vary together in this comparison.

**Continue experiments from the nearest-edge variant.** Preserve the
original default for comparison. Overflow fell only 0.16% from baseline,
and hold and electrical checks still fail. Next reserve legal rows at
all four outer edges for full-width drivers within the same window.
Measure the remaining met2 congestion separately before detailed routing.

### Compact SE experiment

Set `quarc_top.Compact=1` for the smaller prototype. The default remains
32 KiB of data RAM and eight physical slots. Both profiles expose private
slots 1 through 7 in the SE. The compact profile makes two changes.

* Data RAM occupies 0x14000 through 0x17FFF. The phase-0 boot image
  sets its initial stack pointer to 0x18000. Its locked PMP table still
  permits data access to the second 16 KiB region, but the bus faults
  every read and write there. Never reuse that address range for a
  peripheral under this policy. The default C linker script assumes
  32 KiB. Limit it to 16 KiB and measure stack usage before bringing up
  application firmware.
* The two separate private banks each hold 3,808 words. Slot 1 starts
  at word zero. Reset scrubs all seven slots. Private commands for slot
  zero fail even with a grant. Public encapsulation still uses selector
  zero without opening either bank.

Run `make -j1 estimate-asic-se-compact` with the same prerequisites as
the baseline. Both targets run [the capacity report](../scripts/se_area.py)
on the inferred memory dimensions and mapped cell area. The compact
fixture retains 53.21875 KiB across 13 arrays and uses 1.2508 mm² of cells.
At 32% utilization the estimates are as follows.

| Profile | Macros | SRAM mm² | Total mm² | Margin against 15 mm² |
| --- | ---: | ---: | ---: | ---: |
| Standard | 45 | 12.804 | 16.71 | −1.71 |
| Compact | 35 | 9.959 | 13.87 | +1.13 |
| Compact with two extra read copies | 37 | 10.528 | 14.44 | +0.56 |

Each of the public key and ciphertext arrays has two synchronous read
ports and one write port. A 1RW1R macro can serve two reads only when
the shared port is free. The last row budgets one duplicate per buffer
for simultaneous access. Check write broadcast, collision semantics,
read latency and byte enables in the SRAM adapters. Then place macros
with power straps, halos and routing channels in the actual user area
and rerun timing at 25 MHz. A positive area margin alone cannot
establish shuttle fit.

Run `make -j1 test-se-compact` for slot isolation, RAM boundaries,
private ML-KEM known answers and the Ibex F-RAM boot and recovery test.
The private engine bench supplies its own provisioning grants. The
Locked boot fixture still has empty volatile key banks after reset.
Run `sby -f -j1 formal/kue_compact.sby` for slot policy and erasure
and `sby -f -j1 formal/bus_decoder.sby` for both address maps.

## Active clock and operation latency

Retain the 25 MHz FPGA and reference ASIC clock. Evaluate a faster
cryptographic clock only after mapping the engine with its SRAMs.
A separate clock requires verified command and result crossings, reset
sequencing, entropy delivery and timeout budgets. Check peak current,
energy per operation and physical leakage on the resulting implementation.
Keep external SPI within its device limits when changing internal clocks.

Run `make -j1 test-kem-private`. The [functional bench](../tb/tb_kem_private.sv)
measures command issue through completion for its test vectors. It excludes
host payload transfers, reset and external entropy acquisition. Times at
higher frequencies assume identical cycle counts and no additional stalls.

| ML-KEM-768 operation | Cycles | 25 MHz | 50 MHz | 100 MHz |
| --- | ---: | ---: | ---: | ---: |
| Key generation | 132,141 | 5.286 ms | 2.643 ms | 1.321 ms |
| Encapsulation | 149,706 | 5.988 ms | 2.994 ms | 1.497 ms |
| Decapsulation | 197,380 | 7.895 ms | 3.948 ms | 1.974 ms |

The historical [performance goal](prd.md#71-performance-targets) of
under 0.5 ms at 50 MHz permits fewer than 25,000 cycles. Decapsulation
would need about 7.9 times fewer cycles at that clock. Evaluate the
required end-to-end command latency before expanding the datapath.

## Clock sweep on extracted SKY130 layouts

Run `make -j1 sweep-asic-rot` after completing the five physical builds
in the [repository guide](../README.md#physical-design). This changes only
the period in copies of the final SDC, keeping uncertainty and I/O budgets
fixed. OpenROAD uses all five cell libraries with the same extracted SPEF
for each design. The reports in each build's `sweep/` directory show
which periods fail. Negative slack is an experiment result. The ordinary
25 MHz build still rejects negative slack.

| Block | 25 MHz | 32 MHz | 40 MHz | 50 MHz |
| --- | ---: | ---: | ---: | ---: |
| Policy core | +11.549 | +2.799 | −3.451 | −8.451 |
| Managed RoT | +11.038 | +2.288 | −3.962 | −8.962 |
| SPI NOR | +5.787 | −2.963 | −9.213 | −14.213 |
| Combined boot | +2.192 | −6.558 | −12.808 | −17.808 |
| Policy counter | +12.795 | +4.045 | −2.205 | −7.205 |

Values are worst setup slack in ns from the combined timing replay.
The main results table uses ORFS finish margins. All hold margins stayed
positive. These are existing layouts optimized for 25 MHz. A new clock
target warrants fresh synthesis, placement and routing. No row measures
the full SE, Ibex or the private ML-KEM engine.

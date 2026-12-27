# SPDX-License-Identifier: Apache-2.0
"""Check that the ORFS KLayout reader actually sees SRAM transistor models."""
import sys

import klayout.db as db

schematic = db.Netlist()
schematic.read(sys.argv[1], db.NetlistSpiceReader())
empty = set()
devices = 0
for circuit in schematic.each_circuit():
    count = sum(1 for _ in circuit.each_device())
    devices += count
    if not count and not any(circuit.each_subcircuit()):
        empty.add(circuit.name.split("(")[0])
print(f"SRAM reference device declarations recognized by KLayout: {devices}")
if empty or not devices:
    sys.exit("Cannot establish transistor-level LVS. Empty reference cells: " +
             ", ".join(sorted(empty)))

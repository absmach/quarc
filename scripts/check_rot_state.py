# SPDX-License-Identifier: Apache-2.0
"""Check the cold-reset lifecycle storage in ORFS SKY130 HD Verilog."""
import re
import sys
from pathlib import Path

for path in sys.argv[1:]:
    netlist = Path(path).read_text()
    flops = re.findall(r"sky130_fd_sc_hd__df\w+\s+[^;]+?\((.*?)\);", netlist, re.S)
    bits = []
    for pins in flops:
        match = re.search(r"\.Q\(\s*\\(?:u_managed\.)?(?:u_policy\.)?u_lifecycle\.code\[(\d+)\]\s*\)", pins)
        if match:
            bits.append(int(match[1]))
    if sorted(bits) != list(range(8)):
        sys.exit(f"{path} requires eight lifecycle Q outputs, found {sorted(bits)}")
    print(f"{path} preserves eight lifecycle registers")

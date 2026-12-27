# SPDX-License-Identifier: Apache-2.0
"""Expose mapped state for a two-copy cold reset convergence proof."""
from pathlib import Path
import re
import sys

rtl = Path(sys.argv[1]).read_text()
top = re.search(r"^module (quarc_policy_counter|quarc_rot_v1|quarc_rot_managed|quarc_rot_nor_storage|quarc_rot_boot)\(", rtl, re.M)[1]
ports = re.findall(r"^  input (\[\d+:0\] )?(\w+);", rtl, re.M)
cells = re.findall(r"^  (sky130_fd_sc_hd__\w+) [^;]+?\((.*?)\);", rtl, re.M | re.S)
state = []
# The staging array and synchronous read register intentionally hold data
# through reset. Check their exact mapped extent and prove the gated output
# converges even when the retained contents differ between copies.
retained = set()
if top == "quarc_rot_boot":
    retained = {fr"\u_image.memory[{word}][{bit}]" for word in range(64) for bit in range(32)}
    retained.update(fr"\u_image.result[{bit}]" for bit in range(32))
for cell, pins in cells:
    if ".Q(" in pins:
        signal = re.search(r"\.Q\(([^)]+)\)", pins)[1].strip()
        if signal in retained and cell == "sky130_fd_sc_hd__edfxtp_1" and ".CLK(clk_i)" in pins:
            retained.remove(signal)
            continue
        if cell != "sky130_fd_sc_hd__dfxtp_1" or ".CLK(clk_i)" not in pins:
            sys.exit(f"Review sequential cell {cell}")
        state.append(signal + " ")
if retained:
    sys.exit("Review missing staging registers")
if top == "quarc_rot_boot":
    state += ["valid_o"] + [f"data_o[{i}]" for i in range(32)]
if not state or not any(name == "cold_ni" for _, name in ports):
    sys.exit("Missing state or reset")
width = f"[{len(state)-1}:0]"
print(rtl.replace(");", f", snapshot);\n  output {width} snapshot;", 1)
      .replace("endmodule", "assign snapshot = {" + ",".join(state) + "};\nendmodule"))
# The SPI engine has its own power domain and drains through client resets.
resets = {"cold_ni", "por_ni"} if top == "quarc_policy_counter" else {"cold_ni"}
if not resets.issubset({name for _, name in ports}):
    sys.exit("Missing power-domain reset")
inputs = [f"input {size}{side}_{name}" for side in "ab" for size, name in ports
          if name not in resets]
print("module reset_miter(output same,", ", ".join(inputs), ");")
for side in "ab":
    print(f"wire {width} {side};")
    args = [f".{name}({side}_{name})" for _, name in ports if name not in resets]
    args.extend(f".{name}(1'b0)" for name in sorted(resets))
    print(f"{top} copy_{side}(.snapshot({side}),", ", ".join(args), ");")
print("assign same = a == b; endmodule")

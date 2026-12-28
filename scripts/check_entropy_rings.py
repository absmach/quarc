# SPDX-License-Identifier: Apache-2.0
"""Check the dedicated capture image before routing with loop checks disabled."""
import json
from pathlib import Path
import sys


def check(module):
    if set(module["ports"]) != {"clk_25mhz", "uart_tx", "led"}:
        raise ValueError("unexpected capture interface")
    cells = module["cells"]
    nets = set()
    for ring in range(8):
        prefix = f"rings.g_ring[{ring}]."
        chain = [cells[prefix + "u_inv"]] + [
            cells[prefix + f"g_buf[{n}].u_buf"] for n in range(1, ring+3)
        ]
        for n, lut in enumerate(chain):
            init = "01"*8 if n == 0 else "10"*8
            if lut["type"] != "LUT4" or lut["parameters"]["INIT"] != init:
                raise ValueError(f"unexpected function at ring {ring} stage {n}")
            wires = lut["connections"]
            net, = wires["Z"]
            if wires["A"] != chain[n-1]["connections"]["Z"]:
                raise ValueError(f"open ring {ring} at stage {n}")
            if not isinstance(net, int) or net in nets:
                raise ValueError(f"merged or constant ring net {net}")
            nets.add(net)
    print(f"PASS eight distinct ring loops, {len(nets)} LUT outputs")


if __name__ == "__main__":
    check(json.loads(Path(sys.argv[1]).read_text())["modules"]["ulx3s_entropy"])

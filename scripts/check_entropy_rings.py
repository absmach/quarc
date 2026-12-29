# SPDX-License-Identifier: Apache-2.0
"""Check independent ECP5 noise sources before routing with loop checks disabled."""
import json
from pathlib import Path
import sys


def check_bank(cells, bank, nets):
    for ring in range(8):
        prefix = f"{bank}.g_ring[{ring}]."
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


def check(module, banks=("rings",)):
    ports = {"clk_25mhz", "led"}
    if banks == ("rings",):
        ports.add("uart_tx")
    if set(module["ports"]) != ports:
        raise ValueError("unexpected board interface")
    nets = set()
    for bank in banks:
        check_bank(module["cells"], bank, nets)
    print(f"PASS {8*len(banks)} distinct ring loops, {len(nets)} LUT outputs")


if __name__ == "__main__":
    modules = json.loads(Path(sys.argv[1]).read_text())["modules"]
    if "ulx3s_crypto" in modules:
        check(modules["ulx3s_crypto"], ("soc.u_bus.u_noise",
                                         "soc.u_bus.private_entropy.rings",
                                         "soc.u_bus.signing_entropy.rings"))
    else:
        check(modules["ulx3s_entropy"])

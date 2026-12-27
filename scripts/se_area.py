#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Estimate SE capacity from Yosys arrays and mapped logic, before layout."""

import json
import re
import sys
from pathlib import Path

# sky130_sram_2kbyte_1rw1r_32x512_8 LEF dimensions in micrometres.
MACRO = "sky130_sram_2kbyte_1rw1r_32x512_8"
WIDTH, HEIGHT = 683.10, 416.54
SMALL_MACRO = "sky130_sram_1kbyte_1rw1r_32x256_8"
SMALL_WIDTH, SMALL_HEIGHT = 479.78, 397.50
TARGET_MM2 = 15.0


def report(directory):
    cells = json.loads((directory / "arrays.json").read_text())["modules"]["quarc_top"]["cells"]
    bits = macros = copies = 0
    instances = {name for name, cell in cells.items() if cell["type"] == MACRO}
    small_cells = {name for name, cell in cells.items() if cell["type"] == SMALL_MACRO}
    small_count = len(small_cells)
    if small_cells:
        engine = "u_bus.u_kem.engine"
        for bank, depth, width in (("public_key", 296, 32), ("ciphertext", 272, 32),
                                   ("vector_lo", 512, 24), ("vector_hi", 256, 24),
                                   ("accumulator", 256, 24)):
            size = "small" if depth == 256 else "large"
            path = f"{engine}.{bank}.{size}_bank.ram"
            group = small_cells if depth == 256 else instances
            if path not in group:
                raise ValueError(f"Missing KEM SRAM {path}")
            group.remove(path)
            macros += int(depth > 256)
            bits += depth * width
            print(f" 1 mapped  {depth:4} x {width}  1R1W  {path}")
        cores = ["u_bus.u_ntt.u_core"] + [
            f"u_bus.u_kem.engine.transforms.g_domain[{i}].core" for i in range(2)
        ]
        expected = {f"{core}.gen_bank[{i}].u_ram.ram" for core in cores for i in range(2)}
        if small_cells != expected:
            raise ValueError("Expected two independent SRAMs per transform core")
        for path in sorted(small_cells):
            print(f" 1 mapped   256 x 12  1R1W  {path}")
            bits += 256 * 12
    if instances:
        groups = {
            "u_bus.u_data_ram": (16, 8192),
            "u_bus.u_kem.slots.bank0": (8, 3808),
            "u_bus.u_kem.slots.bank1": (8, 3808),
        }
        for path, (count, depth) in groups.items():
            expected = {f"{path}.storage.g_bank[{i}].ram" for i in range(count)}
            if not expected <= instances:
                raise ValueError(f"Missing SRAM instances under {path}")
            print(f"{count:2} mapped  {depth:4} x 32  1RW   {path}")
            bits += depth * 32
            macros += count
        if sum(n for n, _ in groups.values()) != len(instances):
            raise ValueError("Unexpected SRAM instances")
    for name, cell in sorted(cells.items()):
        if cell["type"] != "$mem_v2":
            continue
        p = cell["parameters"]
        depth, width, reads, writes, clocks = (
            int(p[key], 2) for key in ("SIZE", "WIDTH", "RD_PORTS", "WR_PORTS", "RD_CLK_ENABLE")
        )
        if writes != 1 or reads < 1 or clocks != (1 << reads) - 1:
            raise ValueError(f"Review port requirements for {name}")
        count = ((depth + 511) // 512) * ((width + 31) // 32)
        bits += depth * width
        macros += count
        copies += count * (reads - 1)
        print(f"{count:2} macros  {depth:4} x {width}  {reads}R{writes}W  {name}")

    log = (directory / "map.log").read_text()
    area = re.findall(r"Chip area for top module .*?:\s*([0-9.]+)", log)
    if len(area) != 1 or not macros:
        raise ValueError("Missing or ambiguous area report")
    logic = float(area[0]) / 1e6
    print(f"{bits / 8192:.5f} KiB in large arrays, {logic:.4f} mm² mapped logic")
    print("Pre-layout estimates exclude routing channels and analog IP.")
    for large in sorted({macros, macros + copies}):
        count = large + small_count
        sram = (large * WIDTH * HEIGHT + small_count * SMALL_WIDTH * SMALL_HEIGHT) / 1e6
        print(f"{count} macros ({large - macros} extra read copies), {sram:.3f} mm² SRAM")
        for halo in (0, 5, 10):
            footprint = (WIDTH + 2 * halo) * (HEIGHT + 2 * halo) / 1e6
            small = (SMALL_WIDTH + 2 * halo) * (SMALL_HEIGHT + 2 * halo) / 1e6
            space = TARGET_MM2 - large * footprint - small_count * small
            minimum = f"{logic / space:.2%}" if space > 0 else "no room"
            total = TARGET_MM2 - space + logic / 0.45
            print(f"  {halo:2} µm halo per side  minimum utilization {minimum}  "
                  f"total at 45% {total:.3f} mm²")
        for utilization in (0.32, 0.45, 0.50):
            total = logic / utilization + sram
            print(f"  {utilization:.0%} utilization without halos  {total:.3f} mm²  "
                  f"{TARGET_MM2 - total:+.3f} mm² remaining against {TARGET_MM2:g} mm²")


if __name__ == "__main__":
    report(Path(sys.argv[1]))

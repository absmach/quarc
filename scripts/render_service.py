# SPDX-License-Identifier: Apache-2.0
"""Combine the APB service placement and power grid with the library artwork."""
from pathlib import Path

import klayout.db as db

from render_rot import render_gds

pdk = Path("flow/platforms/sky130hd").resolve()
memories = [Path("/large/sky130_sram_2kbyte_1rw1r_32x512_8"),
            Path("/small/sky130_sram_1kbyte_1rw1r_32x256_8")]
tech = db.Technology()
tech.load(str(pdk / "sky130hd.lyt"))
options = tech.load_layout_options
options.lefdef_config.lef_files = [
    str(pdk / "lef/sky130_fd_sc_hd.tlef"),
    str(pdk / "lef/sky130_fd_sc_hd_merged.lef"),
    *(str(path.with_suffix(".lef")) for path in memories),
]
layout = db.Layout()
layout.read("/work/service.def", options)
top = layout.cell("quarc_top")
for cell in layout.each_cell():
    if cell != top and not cell.name.startswith("VIA_"):
        cell.clear()
layout.read(str(pdk / "gds/sky130_fd_sc_hd.gds"))
# Read each memory separately so identically named OpenRAM subcells
# from different bank sizes do not overwrite each other.
for path in memories:
    bank = db.Layout()
    bank.read(str(path.with_suffix(".gds")))
    layout.cell(path.name).copy_tree(bank.cell(path.name))
result = db.Layout()
result.dbu = layout.dbu
result.create_cell(top.name).copy_tree(top)
for cell in result.each_cell():
    if cell.is_empty():
        raise ValueError(f"Missing library geometry for {cell.name}")
gds = "/work/service-placement.gds"
result.write(gds)
render_gds(gds, "quarc_top", "/assets/quarc_crypto_service.png", width=2880)

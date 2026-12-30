# SPDX-License-Identifier: Apache-2.0
"""Render the SKY130 HD OpenROAD layouts with KLayout's headless viewer."""
from pathlib import Path
import sys

import klayout.lay as lay

# SKY130 drawing layers, from local interconnect through metal 5.
COLORS = {67: 0x102443, 68: 0x1C4071, 69: 0x407DD6, 70: 0x35F4D6,
          71: 0xECAB58, 72: 0xCC8455}


def render(profile, top, suffix=""):
    gds = Path(f"build/asic-rot-{profile}/results/sky130hd/{top}/base/6_final.gds")
    render_gds(gds, top, f"docs/assets/{top}{suffix}.png")


def render_gds(gds, top, output, width=1440):
    view = lay.LayoutView()
    view.load_layout(str(gds))
    cell = view.active_cellview().cell
    if cell.name != top:
        raise ValueError(f"Unexpected top cell {cell.name} in {gds}")
    view.max_hier()
    view.set_config("background-color", "#071225")
    view.set_config("grid-visible", "false")
    view.set_config("text-visible", "false")
    for layer in view.each_layer():
        color = COLORS.get(layer.source_layer)
        layer.visible = color is not None and layer.source_datatype == 20
        if layer.visible:
            layer.fill_color = layer.frame_color = color
            layer.dither_pattern = 0
    box = cell.dbbox()
    print(top, box)
    view.save_image_with_options(output, width, round(width * box.height() / box.width()), 1, 2, 1,
                                 box.enlarged(box.width() * 0.02), False)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--crypto":
        name = sys.argv[2]
        render_gds(Path(f"/work/results/sky130hd/{name}/base/6_final.gds"),
                   name, f"docs/assets/quarc_crypto_{name}.png")
    elif sys.argv[1:] == ["--counter"]:
        render("counter", "quarc_policy_counter")
    elif sys.argv[1:] == ["--sram"]:
        render("sram32", "quarc_rot_boot", "_sram")
    else:
        render("mc", "quarc_rot_v1")
        render("managed", "quarc_rot_managed")
        render("nor", "quarc_rot_nor_storage")
        render("boot", "quarc_rot_boot")

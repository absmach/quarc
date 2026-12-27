# SPDX-License-Identifier: Apache-2.0
"""Reject overlapping SKY130 SRAM supplies before physical implementation."""
from pathlib import Path
import sys

import klayout.db as db


def lef_pads(path, metal, pins):
    pads = {pin: db.Region() for pin in pins}
    pin = layer = None
    with path.open() as stream:
        for line in stream:
            fields = line.split()
            if not fields:
                continue
            if fields[0] == "OBS":
                break
            if fields[0] == "PIN":
                pin = fields[1]
                layer = None
            elif fields[0] == "LAYER":
                layer = fields[1]
            elif fields[0] == "RECT" and pin in pads and layer == metal:
                pads[pin].insert(db.Box(*(round(float(x) * 1000) for x in fields[1:5])))
    return pads


def gds_pads(path, number, purpose, pins):
    layout = db.Layout()
    layout.read(str(path))
    cell = layout.top_cell()
    if layout.dbu != 0.001 or cell.name != path.stem:
        raise ValueError(f"Unexpected SKY130 GDS units or cell in {path}")
    # Match each top-level metal pad to its centered pin label. A label
    # inside two overlapping pads must not assign both to the same supply.
    labels = {}
    for shape in cell.shapes(layout.layer(number, purpose)).each():
        if shape.is_text() and shape.text_string in pins:
            point = shape.text.trans.disp
            labels.setdefault((point.x, point.y), set()).add(shape.text_string)
    pads = {pin: db.Region() for pin in pins}
    for shape in cell.shapes(layout.layer(number, 5 if purpose == 5 else 20)).each():
        if shape.is_text():
            continue
        point = shape.bbox().center()
        for pin in labels.get((point.x, point.y), ()):
            if not shape.is_box():
                raise ValueError("Expected rectangular metal supply pads")
            pads[pin].insert(shape.box)
    drawing = db.Region(cell.begin_shapes_rec(layout.layer(number, 20)))
    for pin in pins:
        if not (pads[pin] - drawing).is_empty():
            raise ValueError(f"{pin} pin missing physical metal on layer {number}")
    return pads


def main(base):
    # The ORFS variants use met3 drawing rectangles and labels on 70/16.
    # The VLSIDA 32-bit part uses pin rectangles and labels on purpose 5.
    ring = base.name == "sky130_sram_2kbyte_1rw1r_32x512_8"
    pins = ("vccd1", "vssd1") if ring else ("vdd", "gnd")
    for number in ([70, 71] if ring else [70]):
        metal = f"met{number - 67}"
        lef = lef_pads(base.with_suffix(".lef"), metal, pins)
        gds = gds_pads(base.with_suffix(".gds"), number, 5 if ring else 16, pins)
        for pin in pins:
            if lef[pin].is_empty() or not (lef[pin] ^ gds[pin]).is_empty():
                raise ValueError(f"Missing or inconsistent {metal} {pin} pads for {base.name}")
        shorts = lef[pins[0]] & lef[pins[1]]
        print(f"{base.name}: {shorts.count()} {metal} VDD/GND overlaps in LEF and GDS")
        if not shorts.is_empty():
            sys.exit(f"Unsafe SRAM view. First overlap in nm: {next(shorts.each()).bbox()}")


if __name__ == "__main__":
    main(Path(sys.argv[1]))

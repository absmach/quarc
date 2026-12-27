#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Render the exploratory SE macro placement from OpenROAD's exported boxes."""
import argparse
import csv
import re
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--stage", choices=("floorplan", "legalize", "verify", "hold", "route"), default="floorplan")
parser.add_argument("--work", type=Path, default=Path("build/se-area-sram"))
args = parser.parse_args()
stage = args.stage
placed = stage != "floorplan"
routing = stage == "route"
root = args.work
rows = list(csv.DictReader((root / "macros.tsv").open(), delimiter="\t"))
if len(rows) != 43:
    raise ValueError("Expected 43 placed SRAMs")

colors = ["#245885", "#047568", "#7956a3", "#ac5732", "#406175"]
legend = ["CPU data RAM", "Private share 0", "Private share 1", "ML-KEM buffers", "CPU transform"]
svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="1040" viewBox="0 0 1000 1040">',
       '<title>Quarc SE exploratory SKY130 macro floorplan</title>',
       '<rect width="1000" height="1040" fill="#091724"/>',
       '<g font-family="DejaVu Sans,sans-serif" fill="#eef6ff">']


def label(x, y, text, size, anchor="start", color="#eef6ff"):
    svg.append(f'<text x="{x}" y="{y}" text-anchor="{anchor}" fill="{color}" font-size="{size}">{text}</text>')


def box(x, y, w, h, color):
    svg.append(f'<rect x="{x:.2f}" y="{y:.2f}" width="{w:.2f}" height="{h:.2f}" fill="{color}"/>')


def identify(name):
    nums = re.findall(r'\[(\d+)\]', name.replace(chr(92), ""))
    if "u_data_ram" in name:
        return 0, f"RAM {int(nums[0]):02}"
    if "slots.bank" in name:
        share = int(name.split("slots.bank")[1][0])
        return 1 + share, f"Key {share} / {nums[0]}"
    if "g_domain" in name:
        return 1 + int(nums[0]), f"NTT {nums[0]} / {nums[1]}"
    if "u_ntt" in name:
        return 4, f"NTT {nums[0]}"
    return 3, {"ciphertext": "Ciphertext", "public_key": "Public key", "accumulator": "Acc.",
               "vector_lo": "Vector low", "vector_hi": "Vec. high"}[name.split("engine.")[1].split(".")[0]]


label(44, 49, "QUARC SE    /    SKY130", 18, color="#73dbcd")
label(44, 99, {"floorplan": "SRAM floorplan", "legalize": "Standard-cell placement",
               "verify": "Clock-tree placement", "hold": "Placement after hold repair",
               "route": "Global routing congestion"}[stage], 36)
label(954, 97, "OpenROAD   ·   exploratory placement", 16, "end", "#aec6d6")
scale = .2
box(44, 135, 3540*scale, 4230*scale, "#142638" if placed else "#dce6ec")
cell_colors = {"Logic": "#79a2c9", "Registers": "#f8c677", "Buffers": "#6ce9ce", "Clock cells": "#fa839b"}
if placed and not routing:
    paths = {kind: [] for kind in cell_colors}
    with (root / f"{stage}-cells.tsv").open() as stream:
        for cell in csv.DictReader(stream, delimiter="\t"):
            x, y, w, h = [float(cell[key]) * scale for key in ("x_um", "y_um", "width_um", "height_um")]
            master = cell["master"].split("__")[-1]
            kind = ("Clock cells" if master.startswith("clk") else
                    "Registers" if master.startswith(("df", "ed", "sd", "dl")) else
                    "Buffers" if master.startswith(("buf", "inv")) else "Logic")
            paths[kind].append(f"M{44+x:.3f} {981-y-h:.3f}h{w:.3f}v{h:.3f}h{-w:.3f}z")
    for kind, cmds in paths.items():
        svg.append(f'<path fill="{cell_colors[kind]}" d="{"".join(cmds)}"/>')
for row in rows:
    x, y, w, h = [float(row[key]) * scale for key in ("x_um", "y_um", "width_um", "height_um")]
    x, y = 44+x, 135+4230*scale-y-h
    color, name = identify(row["instance"])
    if routing:
        svg.append('<g opacity="0.45">')
    box(x, y, w, h, colors[color])
    if routing:
        svg.append("</g>")
    label(x+w/2, y+h/2+5, name, 14, "middle")
if routing:
    report = (root / "congestion.rpt").read_text()
    cell_colors = {"Horizontal": "#ffd357", "Vertical": "#ff6076"}
    n = 0
    for direction, color in cell_colors.items():
        cmds = []
        for marker in report.split(f"violation type: {direction} congestion")[1:]:
            coords = re.search(r"bbox = \(([.0-9]+), ([.0-9]+)\) - \(([.0-9]+), ([.0-9]+)\)", marker)
            x, y, right, top = (float(v) * scale for v in coords.groups())
            cmds.append(f"M{44+x:.2f} {981-top:.2f}h{right-x:.2f}v{top-y:.2f}h{x-right:.2f}z")
        n += len(cmds)
        svg.append(f'<path fill="{color}" d="{"".join(cmds)}"/>')
    if not n:
        raise ValueError("No congestion markers")
    label(780, 475, f"{n:,} markers", 16)
for i, title in enumerate(legend):
    box(780, 149+39*i, 19, 19, colors[i])
    label(809, 164+39*i, title, 15)
if placed:
    for i, (title, color) in enumerate(cell_colors.items()):
        box(780, 366+36*i, 19, 19, color)
        label(809, 381+36*i, title, 15)
else:
    box(780, 344, 19, 19, "#dce6ec")
    label(809, 359, "Unfilled area", 15)
for i, (metric, value) in enumerate([("SRAM macros", "43"), ("CPU RAM", "32 KiB"),
                                    ("Window", "3.54 × 4.23 mm"), ("Clearance", "5 µm / side")]):
    label(780, (560 if placed else 464)+i*99, metric, 15, color="#aec6d6")
    label(780, (594 if placed else 498)+i*99, value, 21)
note = ("Cell footprints from OpenROAD. No routed wires or pads are shown." if placed else
        "Floorplan before standard-cell placement, power distribution and routing.")
if routing:
    note = "Reported congestion markers only. Unmarked areas may also have routing overflow."
label(44, 1015, note, 15, color="#aec6d6")
svg.append("</g></svg>")
(root / f"{stage}.svg").write_text("\n".join(svg)+"\n")

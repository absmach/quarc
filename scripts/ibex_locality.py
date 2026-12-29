# SPDX-License-Identifier: Apache-2.0
"""Generate and audit an experimental ECP5 Ibex placement region."""
import argparse
import json
from pathlib import Path
import re
from statistics import median_low

from placement_path import placement_paths


def locations(placed):
    cells = json.loads(placed.read_bytes())["modules"]["top"]["cells"]
    for name, cell in cells.items():
        # Flattening can give an Ibex register the name of a bus consumer.
        origin = cell["attributes"].get("src", "")
        ibex_ff = cell["type"] == "TRELLIS_FF" and "build/ibex.v:" in origin
        if not ibex_ff and not name.startswith(("u_ibex.", "fetch_stage.")):
            continue
        if cell["type"] not in ("TRELLIS_COMB", "TRELLIS_FF"):
            continue
        bel = cell["attributes"]["NEXTPNR_BEL"]
        x, y = re.match(r"X(\d+)/Y(\d+)/", bel).groups()
        yield name, (int(x), int(y))


def select(placed, sdf):
    delays = {}
    with sdf.open() as stream:
        path, _ = placement_paths(stream, (), cell_delays=delays)
    points = dict(locations(placed))
    # Limit the region to a subset of timing-sensitive cells. Leave space
    # for associated carry chains and unrelated logic at high occupancy.
    ranked = sorted(points.keys() & delays.keys(), key=lambda n: (-delays[n], n))
    names = ranked[:2200]
    if len(names) != 2200:
        raise ValueError("Too few matching Ibex cells in placement and SDF")
    x, y = (median_low(axis) for axis in zip(*(points[n] for n in names)))
    left = min(max(x - 14, 2), 97)
    bottom = min(max(y - 14, 2), 66)
    print(f"Seed 1 longest path {path[-1][0]} ps, cutoff {delays[names[-1]]} ps")
    return {"bounds": [left, bottom, left + 27, bottom + 27], "cells": names}


def audit(placed, region):
    points = dict(locations(placed))
    x0, y0, x1, y1 = region["bounds"]
    coords = [points[n] for n in region["cells"]]
    inside = sum(x0 <= x <= x1 and y0 <= y <= y1 for x, y in coords)
    print(f"{placed.name}  {inside}/{len(coords)} selected cells inside {region['bounds']}")
    return inside == len(coords)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("placed", type=Path)
    parser.add_argument("region", type=Path)
    parser.add_argument("--from-sdf", type=Path)
    args = parser.parse_args()
    if args.from_sdf:
        region = select(args.placed, args.from_sdf)
        audit(args.placed, region)
        args.region.write_text(json.dumps(region) + "\n")
    elif not audit(args.placed, json.loads(args.region.read_text())):
        raise SystemExit("Placement did not honor all selected cell bounds")

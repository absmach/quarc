# SPDX-License-Identifier: Apache-2.0
"""Locate the busiest square in a nextpnr router2 ECP5 coordinate map."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re


def hotspot(grid, size):
    # nextpnr writes one row per X coordinate, one column per Y.
    width, height = len(grid), len(grid[0]) if grid else 0
    if not 0 < size <= min(width, height) or any(len(row) != height for row in grid):
        raise ValueError("expected a rectangular map at least as large as the window")
    return max(
        (sum(sum(row[y:y + size]) for row in grid[x:x + size]), x, y)
        for x in range(width - size + 1) for y in range(height - size + 1)
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("placed", type=Path)
    parser.add_argument("coordinates", type=Path)
    parser.add_argument("--size", type=int, default=20)
    args = parser.parse_args()
    grid = [list(map(int, line.rstrip(",").split(",")))
            for line in args.coordinates.read_text().splitlines()]
    score, x, y = hotspot(grid, args.size)
    if not score:
        print("No congestion in coordinate map")
        return
    print(f"X{x}–{x + args.size - 1} Y{y}–{y + args.size - 1} "
          f"contains {score}/{sum(map(sum, grid))} coordinate counts")
    sources = Counter()
    types = Counter()
    with args.placed.open() as stream:
        cells = json.load(stream)["modules"]["top"]["cells"]
    for cell in cells.values():
        attrs = cell["attributes"]
        bel = re.match(r"X(\d+)/Y(\d+)/", attrs["NEXTPNR_BEL"])
        if x <= int(bel[1]) < x + args.size and y <= int(bel[2]) < y + args.size:
            types[cell["type"]] += 1
            sources[attrs.get("src", "unknown").split("|")[0]] += 1
    print("Placed cells", dict(types))
    for src, count in sources.most_common(10):
        print(f"{count:5} {src}")


if __name__ == "__main__":
    main()

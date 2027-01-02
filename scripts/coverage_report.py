#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Sum the Verilator counts of all tests and print coverage per design file.

coverage_report.py DIRECTORY [--missed FILE] [--check docs/coverage.txt]

A point counts as covered if any test reached it in any instance. --missed
lists the unreached points of one file. --check compares with the accepted
numbers and fails if a file covers less than before.
"""
import argparse
import re
import sys
from collections import defaultdict
from pathlib import Path

p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
p.add_argument("directory", type=Path)
p.add_argument("--missed", default=None)
p.add_argument("--check", type=Path)
a = p.parse_args()
root = Path.cwd().resolve()
points = defaultdict(int)
for data in a.directory.glob("*.dat"):
    for line in data.read_text(errors="replace").splitlines():
        m = re.match(r"C '(.*)' (\d+)$", line)
        if not m:
            continue
        keys = dict(k.split("\x02", 1) for k in m[1].split("\x01") if "\x02" in k)
        name = Path(keys["f"])
        name = name.resolve().relative_to(root) if name.is_absolute() and name.resolve().is_relative_to(root) else name
        if str(name).startswith("rtl/"):
            kind = "line" if keys.get("o", "") in ("block", "") else "branch"
            points[str(name), kind, int(keys["l"]), int(keys["n"]), keys.get("o", "")] += int(m[2])
if a.missed:
    for (name, kind, line, _, what), count in sorted(points.items()):
        if name == a.missed and not count:
            print(f"{name}:{line}  {kind} {what}: {Path(name).read_text().splitlines()[line - 1].strip()}")
    sys.exit()
table = defaultdict(lambda: {"line": [0, 0], "branch": [0, 0]})
for (name, kind, *_), count in points.items():
    table[name][kind][0] += count > 0
    table[name][kind][1] += 1
accepted = {}
if a.check:
    for row in a.check.read_text().splitlines():
        if row.startswith("rtl/"):
            name, *numbers = row.split()
            accepted[name] = [int(n.split("/")[1]) - int(n.split("/")[0]) for n in numbers]
worse = []
print(f"{'File':44}{'Lines':>10}{'Branches':>12}")
for name in sorted(table):
    line, branch = table[name]["line"], table[name]["branch"]
    print(f"{name:44}{line[0]:>6}/{line[1]}{branch[0]:>8}/{branch[1]}")
    missed = [line[1] - line[0], branch[1] - branch[0]]
    if a.check and any(m > n for m, n in zip(missed, accepted.get(name, [0, 0]))):
        worse.append(name)
if worse:
    sys.exit("Less covered than accepted: " + ", ".join(worse))

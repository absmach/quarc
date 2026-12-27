# SPDX-License-Identifier: Apache-2.0
"""Attribute hierarchical KLayout markers without waiving any violations."""
from collections import Counter
from pathlib import Path
import sys
import xml.etree.ElementTree as ET


def markers(path, expected):
    top = None
    counts = Counter()
    for _, item in ET.iterparse(path):
        if item.tag == "top-cell":
            top = item.text
        if item.tag != "item":
            continue
        key = (item.findtext("cell"), item.findtext("category"),
               tuple(sorted(v.text for v in item.findall("values/value"))))
        if not all(key):
            raise ValueError(f"Incomplete DRC marker in {path}")
        counts[key] += int(item.findtext("multiplicity", "1"))
        item.clear()
    if top != expected:
        raise ValueError(f"{path} expected {expected}, found {top}")
    return counts


def main(macro, merged):
    standalone = markers(macro, "sky130_sram_2kbyte_1rw1r_32x512_8")
    combined = markers(merged, "quarc_rot_boot")
    extra = combined - standalone
    missing = standalone - combined
    print(f"Standalone SRAM markers {sum(standalone.values())}")
    print(f"Merged block markers {sum(combined.values())}")
    print(f"Additional markers {sum(extra.values())}, absent markers {sum(missing.values())}")
    for label, delta in (("added", extra), ("absent", missing)):
        for (cell, rule, geometry), count in delta.most_common(5):
            print(label, count, cell, rule, *geometry)
    if combined or missing:
        sys.exit("DRC is not clean. Marker attribution does not waive SRAM errors.")


if __name__ == "__main__":
    main(*map(Path, sys.argv[1:]))

# SPDX-License-Identifier: Apache-2.0
"""Reject an incomplete or mismatched Netgen comparison, including property errors."""
from collections import Counter
import json
from pathlib import Path
import re
import sys


def check(report, top):
    # A full-array mismatch can produce an enormous JSON report. Summarize
    # property errors from the text stream before loading any JSON.
    differences = Counter()
    with report.open() as stream:
        for line in stream:
            fields = line.split()
            if len(fields) >= 5 and fields[1] == "circuit1:" and fields[3] == "circuit2:":
                differences[(fields[0], fields[2], fields[4])] += 1
    if differences:
        for (key, layout, reference), count in differences.most_common(10):
            print(f"{count} {key} mismatches, extracted {layout}, reference {reference}")
        raise ValueError("LVS failed device property comparison")
    text = report.read_text()
    results = json.loads(report.with_suffix(".json").read_text())
    cells = [cell for cell in results if "name" in cell]
    if not cells or cells[-1]["name"] != [top, top]:
        raise ValueError(f"No comparison of {top}")
    # SKY130 ngspice(si) uses X devices. Only these four primitives may
    # terminate the hierarchy. Netgen compares connectivity and parameters.
    primitives = {"sky130_fd_pr__" + kind for kind in
                  ("nfet_01v8", "pfet_01v8", "special_nfet_latch", "special_pfet_pass")}
    for name in re.findall(r"cell (\S+) is a placeholder", text):
        if name not in primitives:
            raise ValueError(f"Unresolved circuit {name}")
    for cell in cells:
        for key in ("badnets", "badelements", "properties"):
            if cell.get(key):
                raise ValueError(f"{cell['name']} has {key} mismatches")
    if any(message in text for message in (
            "treated as black boxes", "had property errors", "Property errors were found")):
        raise ValueError("Unverified subcircuits or property errors")
    if "Final result: Circuits match uniquely." not in text:
        raise ValueError("No unique top-level match")
    print(f"Netgen matched {top} across {len(cells)} comparisons")


if __name__ == "__main__":
    try:
        check(Path(sys.argv[1]), sys.argv[2])
    except ValueError as exc:
        sys.exit(str(exc))

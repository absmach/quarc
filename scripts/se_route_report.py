#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Summarize SE diagnostic routing runs using the uncapped layer totals."""
import argparse
import re
from pathlib import Path


def summarize(root):
    raw = (root / "route.log").read_text()
    _, header, log = raw.rpartition("Final congestion report:")
    if not header or "tns min " not in log:
        raise ValueError(f"{root} missing final routing or timing report")
    result = {}
    for layer in ("met1", "met2", "met3", "met4", "met5", "Total"):
        match = re.search(rf"^{layer}\s+.*?/\s*\d+\s*/\s*(\d+)$", log, re.M)
        if not match:
            raise ValueError(f"{root} missing final {layer} overflow")
        result[f"{layer} overflow"] = int(match[1])
    if sum(result[f"met{i} overflow"] for i in range(1, 6)) != result["Total overflow"]:
        raise ValueError(f"{root} inconsistent layer totals")
    for field in ("worst slack max", "worst slack min", "tns min"):
        result[field + " (ns)"] = float(log.split(field + " ")[1].split()[0])
    result["Wire length (µm)"] = int(log.split("Total wirelength: ")[1].split()[0])
    result["Nets with NDR disabled"] = raw.count("[WARNING GRT-0273] Disabled NDR")
    slew, cap = (root / "route-electrical.txt").read_text().split("max capacitance")
    result["Slew violations"] = slew.count("(VIOLATED)")
    result["Capacitance violations"] = cap.count("(VIOLATED)")
    addr = [float(line.split()[-3]) for line in slew.splitlines()
            if re.search(r"/addr[01]\[\d+\]", line) and "(VIOLATED)" in line]
    result["SRAM address slew violations"] = len(addr)
    result["Other slew violations"] = result["Slew violations"] - len(addr)
    result["Worst violating address slew (ns)"] = max(addr, default="—")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runs", type=Path, nargs="+")
    runs = parser.parse_args().runs
    data = [summarize(path) for path in runs]
    print("| Metric |", " | ".join(path.name for path in runs), "|")
    print("| --- |" + " ---: |" * len(data))
    for metric in data[0]:
        print("|", metric, "|", " | ".join(str(run[metric]) for run in data), "|")

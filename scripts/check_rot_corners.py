# SPDX-License-Identifier: Apache-2.0
"""Check all independent OpenROAD replays, including slew and load limits."""
from pathlib import Path
import math
import re
import sys


def value(report, label, name):
    matches = re.findall(rf"^{label} (\S+)$", report, re.M)
    if len(matches) != 1 or not math.isfinite(float(matches[0])):
        raise SystemExit(f"Invalid {label} report for {name}")
    return float(matches[0])



directory = Path(sys.argv[1])
failed = False
worst = [math.inf, math.inf]
summary = ["corner,setup_ns,hold_ns,setup_tns_ns,hold_tns_ns,slew_errors,cap_errors"]
for line in Path("asic/rot/corners.sha256").read_text().splitlines():
    name = Path(line.split()[1]).stem.split("__")[1]
    report = (directory / f"{name}.log").read_text()

    if "Unused outputs without parasitics:" not in report or " time 1ns" not in report:
        raise SystemExit(f"Missing annotation or unexpected units for {name}")
    if re.search(r"^\[?(?:ERROR|WARNING|Warning:)", report, re.M):
        raise SystemExit(f"Review warnings in {name}.log")
    timing = [value(report, f"{metric} {mode}", name) for metric in ("worst slack", "tns")
              for mode in ("max", "min")]
    worst = [min(a, b) for a, b in zip(worst, timing[:2])]
    violations = [0, 0]
    section = None
    for row in report.splitlines():
        if row.strip() in ("max slew", "max capacitance"):
            section = int(row.strip() == "max capacitance")
        elif "(VIOLATED)" in row:
            failed = True
            if section is not None:
                violations[section] += 1
    summary.append(",".join(map(str, [name, *timing, *violations])))
    failed |= min(timing) < 0
report = (directory / "scenes.log").read_text()
if re.search(r"^\[?(?:ERROR|WARNING|Warning:)", report, re.M):
    raise SystemExit("Review warnings in scenes.log")
for mode, expected in zip(("max", "min"), worst):
    if abs(value(report, f"worst slack {mode}", "combined") - expected) > 1e-5:
        raise SystemExit(f"Independent and combined {mode} timing disagree")
failed |= "(VIOLATED)" in report
output = "\n".join(summary) + "\n"
(directory / "summary.csv").write_text(output)
print(output, end="")
if failed:
    raise SystemExit("Corner checks failed")

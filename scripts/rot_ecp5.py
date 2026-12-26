# SPDX-License-Identifier: Apache-2.0
"""Summarize routed nextpnr reports and require a timed 25 MHz clock."""
import argparse
import json
import math
from pathlib import Path


def summarize(path, clock_name="clk_i"):
    report = json.loads(path.read_text())
    if set(report["fmax"]) != {clock_name}:
        raise SystemExit(f"{path}: expected exactly one timed clock, {clock_name}")
    clock = report["fmax"][clock_name]
    mhz = clock["achieved"]
    if clock["constraint"] != 25 or not math.isfinite(mhz) or mhz < 25:
        raise SystemExit(f"{path}: failed 25 MHz check, {clock}")
    cells = report["utilization"]
    comb, ff, ram, dsp = (cells[k]["used"] for k in
                          ("TRELLIS_COMB", "TRELLIS_FF", "DP16KD", "MULT18X18D"))
    print(f"{path.stem:16} {comb:6} {ff:6} {ram:5} {dsp:5} {mhz:8.2f} {40-1000/mhz:10.2f}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--clock", help="expected name of the single timed clock")
    parser.add_argument("reports", type=Path, nargs="+")
    args = parser.parse_args()
    if args.clock is None and len(args.reports) != 2:
        parser.error("Supply core and extended nextpnr JSON reports")
    print("Profile-seed       COMB     FF  BRAM  MULT      MHz   Slack ns")
    for report in args.reports:
        summarize(report, args.clock or "clk_i")

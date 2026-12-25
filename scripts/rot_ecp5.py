# SPDX-License-Identifier: Apache-2.0
"""Summarize routed nextpnr reports and require a timed 25 MHz clock."""
import json
import math
from pathlib import Path
import sys


def summarize(path):
    report = json.loads(path.read_text())
    if set(report["fmax"]) != {"clk_i"}:
        raise SystemExit(f"{path}: expected exactly one timed clock, clk_i")
    clock = report["fmax"]["clk_i"]
    mhz = clock["achieved"]
    if clock["constraint"] != 25 or not math.isfinite(mhz) or mhz < 25:
        raise SystemExit(f"{path}: failed 25 MHz check, {clock}")
    cells = report["utilization"]
    comb, ff, ram, dsp = (cells[k]["used"] for k in
                          ("TRELLIS_COMB", "TRELLIS_FF", "DP16KD", "MULT18X18D"))
    print(f"{path.stem:16} {comb:6} {ff:6} {ram:5} {dsp:5} {mhz:8.2f} {40-1000/mhz:10.2f}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Supply core and extended nextpnr JSON reports")
    print("Profile-seed       COMB     FF  BRAM  MULT      MHz   Slack ns")
    for filename in sys.argv[1:]:
        summarize(Path(filename))

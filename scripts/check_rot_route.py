# SPDX-License-Identifier: Apache-2.0
"""Fail the evaluation build on missing results, negative slack or routing errors."""
import json
import math
import sys
from pathlib import Path

logs = Path(sys.argv[1])
# ORFS appends updated counts for successive repairs. Keep the final values.
route = json.loads((logs / "5_2_route.json").read_text())
finish = json.loads((logs / "6_report.json").read_text())
reroute = None
if "--sram" in sys.argv:
    reroute = json.loads((logs / "5_3_fillcell.json").read_text())
for metric in ("route__drc_errors", "antenna__violating__nets", "antenna__violating__pins"):
    if reroute is not None and reroute[metric] != 0:
        sys.exit(f"SRAM output reroute {metric} = {reroute[metric]}")
    count = route[f"detailedroute__{metric}"]
    if count != 0:
        sys.exit(f"{metric} = {count}")
for check in ("setup", "hold"):
    slack = finish[f"finish__timing__{check}__ws"]
    print(f"Extracted {check} slack {slack:.4f} ns")
    if not math.isfinite(slack) or slack < 0 or finish[f"finish__timing__drv__{check}_violation_count"]:
        sys.exit(f"{check} timing failed")
for check in ("max_slew", "max_cap"):
    count = finish[f"finish__timing__drv__{check}"]
    if count != 0:
        sys.exit(f"Extracted {check} violations = {count}")

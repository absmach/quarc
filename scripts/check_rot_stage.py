# SPDX-License-Identifier: Apache-2.0
"""Check estimated ORFS timing and violations before detailed routing."""
import json
import math
from pathlib import Path
import sys

path = Path(sys.argv[1])
stage = {"4_1_cts": "cts", "5_1_grt": "globalroute"}[path.stem]
metrics = json.loads(path.read_text())
if stage == "globalroute":
    for kind in ("nets", "pins"):
        if metrics[f"globalroute__antenna__violating__{kind}"] != 0:
            sys.exit(f"Global routing has antenna violations on {kind}")
for check in ("setup", "hold"):
    slack = metrics[f"{stage}__timing__{check}__ws"]
    print(f"{stage} {check} slack {slack:.4f} ns")
    if not math.isfinite(slack) or slack < 0:
        sys.exit(f"{stage} {check} timing failed")
for check in ("max_slew", "max_cap", "setup_violation_count", "hold_violation_count"):
    count = metrics[f"{stage}__timing__drv__{check}"]
    if count != 0:
        sys.exit(f"{stage} {check} = {count}")

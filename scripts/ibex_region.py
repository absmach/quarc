# SPDX-License-Identifier: Apache-2.0
"""nextpnr --pre-place hook for the optional Ibex locality experiment."""
import json
import os

with open(os.environ["QUARC_IBEX_REGION"]) as stream:
    region = json.load(stream)
ctx.createRectangularRegion("ibex", *region["bounds"])
for name in region["cells"]:
    ctx.constrainCellToRegion(name, "ibex")

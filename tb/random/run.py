# SPDX-License-Identifier: Apache-2.0
"""Build one block with Verilator and run its random cocotb test.

Run with the Python of the OSS CAD Suite, which includes cocotb:
tabbypy3 tb/random/run.py kue --top kue --seed 1 -GPairs=8 rtl/keystore.sv rtl/kue.sv
"""
import argparse
import os
import re
import sys
from pathlib import Path

from cocotb_tools.check_results import get_results
from cocotb_tools.runner import get_runner

p = argparse.ArgumentParser(description=__doc__)
p.add_argument("name")
p.add_argument("--top", required=True)
p.add_argument("--seed", type=int, action="append", required=True)
p.add_argument("--extra-seed", type=int, action="append", default=[],
               help="compare everything, but do not require the coverage goals")
p.add_argument("-G", action="append", default=[], metavar="NAME=VALUE")
p.add_argument("-D", action="append", default=[])
p.add_argument("sources", nargs="+")
a = p.parse_args()
here = Path(__file__).resolve().parent
parameters = dict(g.split("=") for g in a.G)
build = Path("build/random") / re.sub(r"\W+", "-", "-".join([a.name, *(g for g in a.G if "/" not in g)]))
coverage = os.environ.get("COVERAGE_DIR")      # set by make coverage
runner = get_runner("verilator")
# Verilator's build scripts must use the same Python, since its settings are exported.
os.environ["MAKEFLAGS"] = "PYTHON3=tabbypy3"
runner.build(sources=[Path(s).resolve() for s in a.sources], hdl_toplevel=a.top, build_dir=build,
             includes=[Path("rtl").resolve()], parameters=parameters, defines={d: 1 for d in a.D}, timescale=("1ns", "1ps"), always=True, clean=True,
             build_args=["-Wno-fatal", "-Wno-lint", "-Wno-style", "--public-flat-rw", "-O3", *(["--coverage-line", "--coverage-branch"] if coverage else [])])
for seed in a.seed + a.extra_seed:
    results = runner.test(hdl_toplevel=a.top, test_module="test_" + a.name, test_dir=here, build_dir=build,
                          seed=seed, extra_env={"GOALS": str(int(seed in a.seed))},
                          plusargs=[f"+verilator+coverage+file+{coverage}/{build.name}-{seed}.dat"] if coverage else [],
                          results_xml=str((build / f"results-{seed}.xml").resolve()))
    count, failed = get_results(results)
    if failed or not count:
        sys.exit(f"FAIL: {a.name} {parameters} seed {seed}")
    print(f"PASS: {a.name} {parameters} seed {seed}")

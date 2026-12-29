# SPDX-License-Identifier: Apache-2.0
"""Small nextpnr SDF fixtures for placement path selection."""
import io
import json
import sys
from contextlib import redirect_stdout
from tempfile import TemporaryDirectory
from unittest.mock import patch
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from placement_path import endpoint_locations, main, placement_paths, wire_delay
from ibex_locality import locations


class PlacementPathTest(unittest.TestCase):
    # A fork with different capture setup times, an asynchronous input and
    # a disconnected oscillator. The longer branch ends at q2.
    lines = r"""
(TIMESCALE 1ps)
(INTERCONNECT src/Q add\$1/A (1:2:3) (4:5:6))
(INTERCONNECT add\$1/F q1/D (1:2:3) (1:2:3))
(INTERCONNECT add\$1/F q2/D (1:2:2) (1:2:2))
(INTERCONNECT in/Y q3/D (1:2:100) (1:2:100))
(INTERCONNECT ring/Y ring/A (0:0:1) (0:0:1))
(INSTANCE ring)
(IOPATH A Y (1:2:3) (1:2:3))
(INSTANCE src)
(IOPATH CLK Q (2:3:4) (2:3:4))
(INSTANCE add\$1)
(IOPATH A F (1:2:5) (1:2:3))
(INSTANCE q1)
(SETUPHOLD (posedge D) (posedge CLK) (1:1:1) (1:1:1))
(INSTANCE q2)
(SETUPHOLD (posedge D) (posedge CLK) (1:2:4) (1:1:1))
(INSTANCE q3)
(SETUPHOLD (posedge D) (posedge CLK) (1:2:4) (1:1:1))
""".splitlines()

    def test_longest_path_through_each_cell(self):
        delays = {}
        path, selected = placement_paths(self.lines, ["q1/"], cell_delays=delays)
        self.assertEqual(path[-1], (21, "setup", "q2/D"))
        self.assertEqual(selected["q1/"][-1], (19, "setup", "q1/D"))
        self.assertEqual(wire_delay(path), 8)
        self.assertEqual(wire_delay(selected["q1/"]), 9)
        self.assertEqual(delays, {"src": 21, "add$1": 21, "q1": 19, "q2": 21})

    def test_clocked_setup_pins(self):
        delays = {}
        # The second setup edge and the asynchronous input add no pins.
        lines = self.lines + ["(INSTANCE q1)",
                              "(SETUPHOLD (negedge D) (posedge CLK) (0:0:0) (0:0:0))"]
        placement_paths(lines, (), endpoints=delays)
        self.assertEqual(delays, {"q1/D": (19, "src/Q"), "q2/D": (21, "src/Q")})

    def test_multiple_launches_per_pin(self):
        endpoints = {}
        lines = self.lines + ["(INSTANCE other)", "(IOPATH CLK Q (0:0:8) (0:0:5))",
                              "(INTERCONNECT other/Q q1/D (1:2:15) (1:2:10))"]
        placement_paths(lines, (), endpoints=endpoints)
        self.assertEqual(endpoints, {"q1/D": (24, "other/Q"), "q2/D": (21, "src/Q")})

        # Select before propagation so the shorter competing launch survives.
        subset = {}
        path, _ = placement_paths(lines, (), endpoints=subset, launch="src/")
        self.assertEqual(subset["q1/D"], (19, "src/Q"))
        self.assertEqual(path[-1][0], 21)
        with self.assertRaises(ValueError):
            placement_paths(lines, (), launch="absent/")

    def test_budget_and_clock_cross_check(self):
        with TemporaryDirectory() as tmp:
            sdf = Path(tmp) / "placed.sdf"
            log = Path(tmp) / "placement.log"
            sdf.write_text("\n".join(self.lines))
            args = ["placement_path", str(sdf), "--budget-ps", "19"]
            output = io.StringIO()
            with patch.object(sys, "argv", args), redirect_stdout(output):
                main()
            self.assertIn("Independent pre-route SDF", output.getvalue())
            self.assertIn("1/2 clocked setup pins over 19 ps", output.getvalue())
            log.write_text("Estimated post-place max frequency for clock 'clk': 25.00 MHz")
            with patch.object(sys, "argv", args[:2] + [str(log)] + args[2:]):
                with self.assertRaisesRegex(SystemExit, "does not match placement"):
                    main()

    def test_flattened_ibex_register(self):
        attrs = {"NEXTPNR_BEL": "X42/Y57/SLICEA.FF0", "src": "build/ibex.v:100.1-102.4"}
        cells = {"u_bus.err$1": {"type": "TRELLIS_FF", "attributes": attrs},
                 "u_bus.other": {"type": "TRELLIS_FF", "attributes": {"src": "rtl/bus.sv:1"}}}
        path = [(1, "launch", r"u_bus.err\$1/Q"), (2, "setup", r"u_bus.err\$1/M")]
        with TemporaryDirectory() as tmp:
            placed = Path(tmp) / "placed.json"
            placed.write_text(json.dumps({"modules": {"top": {"cells": cells}}}))
            self.assertEqual(dict(locations(placed)), {"u_bus.err$1": (42, 57)})
            self.assertEqual(list(endpoint_locations(placed, path)),
                             [(kind, attrs["NEXTPNR_BEL"], attrs["src"]) for kind in ("launch", "setup")])

    def test_missing_endpoint(self):
        with self.assertRaises(ValueError):
            placement_paths(self.lines, ["q3/"])

    def test_unknown_units(self):
        with self.assertRaises(ValueError):
            placement_paths(self.lines[2:], ())


if __name__ == "__main__":
    unittest.main()

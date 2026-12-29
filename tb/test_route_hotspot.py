# SPDX-License-Identifier: Apache-2.0
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from route_hotspot import hotspot


class HotspotTest(unittest.TestCase):
    def test_x_major_edge_window(self):
        grid = [[9, 0, 0, 0], [0, 0, 3, 3], [0, 0, 3, 3]]
        self.assertEqual(hotspot(grid, 2), (12, 1, 2))
        self.assertEqual(hotspot(grid, 1), (9, 0, 0))

    def test_bad_map_or_size(self):
        for grid, size in [([], 1), ([[1], []], 1), ([[1]], 0), ([[1]], 2)]:
            with self.assertRaises(ValueError):
                hotspot(grid, size)


if __name__ == "__main__":
    unittest.main()

# SPDX-License-Identifier: Apache-2.0
"""Compare independently decoded UART bytes and sampler history."""
import io
import os
import subprocess
import tempfile
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from entropy_capture import SIZE, capture, report, serial_reader


class CaptureTest(unittest.TestCase):
    wire = Path("build/entropy-uart.bin").read_bytes()
    samples = Path("build/entropy-expected.bin").read_bytes()

    def test_wire(self):
        src = io.BytesIO(self.wire[33:])
        first, data, bits = capture(lambda n: src.read(min(n, 3)), 3, sync=True)
        self.assertEqual((first, data, bits), (1, self.wire[SIZE:], self.samples[1024:]))
        self.assertEqual(capture(io.BytesIO(self.wire).read, 4), (0, self.wire, self.samples))
        self.assertEqual(self.samples[2048:3072], bytes(1024))
        stats = report(first, bits)
        self.assertTrue(stats["rct_alarm"])
        self.assertEqual(stats["apt_alarm_windows"], 1)

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux serial interface")
    def test_serial(self):
        master, slave = os.openpty()
        try:
            with serial_reader(os.ttyname(slave)) as read:
                os.write(master, self.wire)
                self.assertEqual(capture(read, 4, sync=True), (0, self.wire, self.samples))
        finally:
            os.close(slave)
            os.close(master)

    def test_cli(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)/"record"
            cmd = [sys.executable, "scripts/entropy_capture.py", "--input",
                   "build/entropy-uart.bin", "--frames", "4", str(path)]
            self.assertEqual(subprocess.run(cmd, capture_output=True).returncode, 2)
            self.assertEqual((path/"samples.bin").read_bytes(), self.samples)
            self.assertEqual((path/"frames.bin").read_bytes(), self.wire)
            self.assertIn(b"new output directory", subprocess.run(cmd, capture_output=True).stderr)

    def test_bad_streams(self):
        damaged = bytearray(self.wire)
        damaged[25] ^= 1
        for data in (damaged, self.wire[:-1], self.wire[:SIZE] + self.wire[2*SIZE:],
                     self.wire[:SIZE] + self.wire, self.wire[:SIZE+1] + self.wire[SIZE+2:]):
            with self.assertRaises(ValueError):
                capture(io.BytesIO(data).read, 4)

    def test_thresholds(self):
        for run in (60, 61):
            self.assertEqual(report(0, bytes(run) + (bytes([1, 0])*512)[:1024-run])["rct_alarm"], run == 61)
        for matches in (809, 810):
            bits = bytes(matches) + bytes([1])*(1024-matches)
            self.assertEqual(report(0, bits)["apt_alarm_windows"], int(matches == 810))


if __name__ == "__main__":
    unittest.main()

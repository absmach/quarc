"""Regression tests for the ROM format read by boot_guard."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

PACK = Path(__file__).resolve().parents[1] / "scripts" / "pack_boot.py"


class BootImage(unittest.TestCase):
    def pack(self, data, version):
        with tempfile.TemporaryDirectory() as tmp:
            binary = Path(tmp) / "boot.bin"
            rom = binary.with_suffix(".hex")
            pin = binary.with_suffix(".hex.pin")
            binary.write_bytes(data)
            result = subprocess.run(
                [sys.executable, PACK, binary, rom, "--version", str(version)],
                capture_output=True, text=True,
            )
            if result.returncode:
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse(rom.exists() or pin.exists())
                return None
            return rom.read_text().splitlines(), pin.read_text().splitlines()

    def test_partial_word(self):
        rom, pin = self.pack(bytes.fromhex("123456789a"), 0x01020304)
        self.assertEqual(rom, ["78563412", "0000009a"] + ["00000000"] * 8190)
        # OpenSSL SHA3-256 of 04 03 02 01 12 34 56 78 9a and 32763 zeros.
        self.assertEqual(pin, [
            "01020304", "44da9128", "31e96f54", "1ebae000", "005556b8",
            "51da9813", "71a0bce9", "03804c5a", "d0a4b316",
        ])

    def test_bounds(self):
        for size, version in [(1, 1), (32768, 0xffffffff)]:
            self.assertIsNotNone(self.pack(bytes(size), version))
        for size, version in [(0, 1), (32769, 1), (1, 0), (1, -1), (1, 1 << 32)]:
            with self.subTest(size=size, version=version):
                self.assertIsNone(self.pack(bytes(size), version))


if __name__ == "__main__":
    unittest.main()

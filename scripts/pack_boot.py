#!/usr/bin/env python3
"""Emit the fixed-size ROM and a separate build-time SHA3-256 pin."""
import argparse
import hashlib
from pathlib import Path
import struct


def words(data):
    return "".join(f"{word:08x}\n" for word, in struct.iter_unpack("<I", data))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("hex", type=Path)
    parser.add_argument("--version", type=lambda s: int(s, 0), required=True)
    args = parser.parse_args()
    image = args.binary.read_bytes()
    if not 0 < len(image) <= 32768:
        parser.error("ROM must contain 1 to 32768 bytes")
    if not 1 <= args.version <= 0xffffffff:
        parser.error("version must be a nonzero 32-bit integer")
    image = image.ljust(32768, b"\0")
    version = struct.pack("<I", args.version)
    digest = hashlib.sha3_256(version + image).digest()
    Path(str(args.hex) + ".pin").write_text(words(version + digest), encoding="ascii")
    args.hex.write_text(words(image), encoding="ascii")


if __name__ == "__main__":
    main()

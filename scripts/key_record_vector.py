#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Generate a synthetic slot record with an independent AES-GCM implementation."""
from pathlib import Path
import argparse
from cryptography.hazmat.primitives.ciphers.aead import AESGCM


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    path = Path(__file__).resolve().parents[1] / "tb/vectors/key_record.mem"
    plaintext = b"".join((0x1122334400000000 + i).to_bytes(8, "big") for i in range(544))
    iv = b"QK01" + (1).to_bytes(8, "big")
    aad = b"QK01" + bytes.fromhex("00000011 01010e00 00000001")
    sealed = AESGCM(bytes(range(32))).encrypt(iv, plaintext, aad)
    expected = "".join(sealed[i:i+16].hex() + "\n" for i in range(0, len(sealed), 16))
    if args.check:
        if path.read_text() != expected:
            raise SystemExit("key record vector mismatch")
    else:
        path.write_text(expected)


if __name__ == "__main__":
    main()

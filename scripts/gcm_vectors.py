#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Generate public packet test vectors independently of the RTL."""
import argparse
from pathlib import Path
from cryptography.hazmat.primitives.ciphers.aead import AESGCM


def vectors():
    cases = [(0, 0), (0, 16), (16, 0), (17, 33), (32, 32), (0, 4096)]
    cases.extend((n, 32 - n) for n in range(1, 16))
    yield str(len(cases))
    for i, (alen, size) in enumerate(cases):
        key = bytes(32) if i == 0 else bytes(range(32))
        iv = i.to_bytes(12, "big")
        aad = bytes(range(alen))
        data = bytes((n + 128) % 256 for n in range(size))
        sealed = AESGCM(key).encrypt(iv, data, aad)
        yield f"{alen} {size} {key.hex()} {iv.hex()} {sealed[size:].hex()}"
        for offset in range(0, size, 16):
            yield sealed[offset:min(offset+16, size)].ljust(16, b"\0").hex()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    path = Path(__file__).resolve().parents[1] / "tb/vectors/gcm.mem"
    content = "".join(line + "\n" for line in vectors())
    if parser.parse_args().check:
        if path.read_text() != content:
            raise SystemExit("AES-GCM packet vector mismatch")
    else:
        path.write_text(content)

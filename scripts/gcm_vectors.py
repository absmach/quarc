#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Generate public packet test vectors independently of the RTL."""
import argparse
import random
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


def random_vectors(count=40, seed=1):
    # Independent keys reach every S-box and key schedule path.
    rng = random.Random(seed)
    yield str(count)
    for i in range(count):
        alen, size = rng.choice([0, 1, 15, 16, 17, 40, 255]), rng.choice([0, 1, 15, 16, 17, 64, 500])
        key = b"\xff" * 32 if i == 1 else rng.randbytes(32)
        iv = b"\xff" * 12 if i == 2 else rng.randbytes(12)
        aad, data = rng.randbytes(alen), rng.randbytes(size)
        sealed = AESGCM(key).encrypt(iv, data, aad)
        yield f"{alen} {size} {key.hex()} {iv.hex()} {sealed[size:].hex()}"
        for o in range(0, alen, 16):
            yield aad[o:o+16].ljust(16, b"\0").hex()
        for o in range(0, size, 16):
            yield " ".join(x[o:min(o+16, size)].ljust(16, b"\0").hex() for x in (sealed, data))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    check = parser.parse_args().check
    folder = Path(__file__).resolve().parents[1] / "tb/vectors"
    for name, lines in (("gcm.mem", vectors()), ("gcm_random.mem", random_vectors())):
        content = "".join(line + "\n" for line in lines)
        if not check:
            (folder / name).write_text(content)
        elif (folder / name).read_text() != content:
            raise SystemExit(f"{name} mismatch")

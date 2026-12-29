#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Public fixtures for the provisional private session profile."""
import argparse
from hashlib import sha256
from pathlib import Path

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.kdf.hkdf import HKDF


def vectors():
    kem, x, transcript = (sha256(name).digest() for name in (b"kem", b"x", b"transcript"))
    for i in range(5):
        def changed(value, index):
            return bytes([value[0] ^ (i == index)]) + value[1:]

        k, u, t = changed(kem, 1), changed(x, 2), changed(transcript, 3)
        mask = sha256(bytes([i])).digest()
        masked = bytes(a ^ b for a, b in zip(k, mask))
        keys = [HKDF(hashes.SHA256(), 32, None, b"Quarc traffic v1" + t + direction)
                .derive(k + u) for direction in (b"\x01", b"\x02")]
        yield " ".join(v.hex() for v in (mask[::-1], masked[::-1], u[::-1], t, *keys)) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    path = Path(__file__).resolve().parents[1] / "tb/vectors/session.mem"
    content = "".join(vectors())
    if parser.parse_args().check:
        if path.read_text() != content:
            raise SystemExit("session fixture mismatch")
    else:
        path.write_text(content)

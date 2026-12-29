#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Generate peer packets from the public session fixtures."""
import argparse
from pathlib import Path
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from session_vectors import vectors


def packets():
    aad = b"hdr"
    msg = bytes(range(20))
    for index, row in enumerate(vectors()):
        if index == 2:
            break
        *inputs, tx, rx = row.split()

        def seal(key, seq, data=msg):
            result = AESGCM(bytes.fromhex(key)).encrypt(seq.to_bytes(12, "big"), data, aad)
            return result.hex()

        yield " ".join([*inputs, seal(tx, 2 * index), seal(rx, 0), seal(rx, 7),
                        seal(rx, 8, b""), seal(rx, 2**64 - 2)]) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    path = Path(__file__).resolve().parents[1] / "tb/vectors/packets.mem"
    content = "".join(packets())
    if parser.parse_args().check:
        if path.read_text() != content:
            raise SystemExit("packet fixture mismatch")
    else:
        path.write_text(content)

#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Reproduce the public X25519 fixture using cryptography's X25519 API."""
import argparse
from hashlib import sha256
from pathlib import Path
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat


def vectors():
    # RFC 7748 sections 5.2 and 6.1, then deterministic synthetic inputs.
    alice = bytes.fromhex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
    bob = bytes.fromhex("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb")
    a = bytes.fromhex("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")
    b = bytes.fromhex("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f")
    secret = bytes.fromhex("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742")
    nine = bytes([9]) + bytes(31)
    cases = [(alice, None, a), (bob, None, b), (alice, b, secret), (bob, a, secret),
             (nine, nine, bytes.fromhex("422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079"))]
    for i in range(3):
        cases.append((sha256(bytes([i])).digest(), sha256(bytes([i+3])).digest(), None))
    for k, u, expected in cases:
        private = X25519PrivateKey.from_private_bytes(k)
        if u is None:
            result = private.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
        else:
            result = private.exchange(X25519PublicKey.from_public_bytes(u))
        if expected is not None and result != expected:
            raise ValueError("RFC 7748 mismatch")
        yield f"{int(u is None)} {k[::-1].hex()} {(u or bytes(32))[::-1].hex()} {result[::-1].hex()}\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    path = Path(__file__).resolve().parents[1] / "tb/vectors/x25519.mem"
    content = "".join(vectors())
    if parser.parse_args().check:
        if path.read_text() != content:
            raise SystemExit("X25519 fixture mismatch")
    else:
        path.write_text(content)

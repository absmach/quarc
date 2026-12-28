# SPDX-License-Identifier: Apache-2.0
"""Independent reference for the fixed-width private entropy adapter."""
import hashlib
import hmac
from pathlib import Path


def batch(start):
    return hashlib.sha256(b"".join(i.to_bytes(4, "big") for i in range(start, start + 32))).digest()


def mac(key, data):
    return hmac.digest(key, data, "sha256")


def update(key, value, seed=b""):
    for tag in (b"\x00", b"\x01") if seed else (b"\x00",):
        key = mac(key, value + tag + seed)
        value = mac(key, value)
    return key, value


def vectors():
    key, value = bytes(32), b"\x01" * 32
    for seed in (batch(0) + batch(32)[:16], batch(64)):
        key, value = update(key, value, seed)
        for _ in range(4):
            value = mac(key, value)
            for i in range(0, 32, 4):
                yield value[i:i+4].hex()
        key, value = update(key, value)


if __name__ == "__main__":
    Path("build/crypto-random.mem").write_text("\n".join(vectors()) + "\n")

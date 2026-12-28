# SPDX-License-Identifier: Apache-2.0
"""Independent reference for the fixed-width private entropy adapter."""
import argparse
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


def generate(seed, count, reseed):
    key, value = bytes(32), b"\x01" * 32
    for material, requests in ((seed, count), (reseed, 1)):
        key, value = update(key, value, material)
        for _ in range(requests):
            for _ in range(4):
                value = mac(key, value)
                for i in range(0, 32, 4):
                    yield value[i:i+4].hex()
            key, value = update(key, value)


def vectors():
    return generate(batch(0) + batch(32)[:16], 1, batch(64))


def check_trace(path):
    # Reconstruct the accepted simulated input batches, including their
    # order relative to output. No generator state comes from the DUT.
    records = path.read_text().splitlines()
    tags = "S"*64 + "O"*(1024*32) + "S"*32 + "O"*32
    if len(records) != len(tags):
        raise ValueError(f"expected {len(tags)} transfers, got {len(records)}")
    raw = bytearray()
    outputs = []
    for i, (line, tag) in enumerate(zip(records, tags)):
        if len(line) != 10 or not line.startswith(tag + " "):
            raise ValueError(f"bad transfer {i}, expected {tag}")
        word = bytes.fromhex(line[2:])
        if len(word) != 4:
            raise ValueError(f"malformed word at {i}")
        if tag == "S":
            raw.extend(word)
        else:
            outputs.append(word.hex())
    first, nonce, fresh = (hashlib.sha256(raw[i:i+128]).digest()
                           for i in range(0, len(raw), 128))
    expected = generate(first + nonce[:16], 1024, fresh)
    for i, (actual, reference) in enumerate(zip(outputs, expected, strict=True)):
        if actual != reference:
            raise ValueError(f"output mismatch at request {i//32 + 1}, word {i%32}")
    print(f"PASS {len(outputs)} output words, 1024 requests plus one after reseed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-trace", type=Path)
    args = parser.parse_args()
    if args.check_trace:
        check_trace(args.check_trace)
    else:
        Path("build/crypto-random.mem").write_text("\n".join(vectors()) + "\n")

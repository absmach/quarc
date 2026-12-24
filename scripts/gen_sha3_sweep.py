#!/usr/bin/env python3
"""Generate kat/sha3/sweep.mem: SHA-3/SHAKE vectors around block edges and buffer limits.

Format, one 32-bit hex word per line: mode, message bytes, output bytes,
message words (little endian), output words; ends with ffffffff.
"""
import hashlib
import os
import random

# (function, rate in bytes, fixed output bytes or None for SHAKE), indexed by MODE
MODES = [(hashlib.sha3_256, 136, 32), (hashlib.sha3_512, 72, 64),
         (hashlib.shake_128, 168, None), (hashlib.shake_256, 136, None)]
MSG_MAX = 2560


def words(data):
    data += bytes(-len(data) % 4)
    return [int.from_bytes(data[i:i + 4], "little") for i in range(0, len(data), 4)]


def main():
    rng = random.Random(202)
    cases = []
    for mode, (_, rate, fixed) in enumerate(MODES):
        lengths = [0, 1, 2, 3, 4, 5]
        lengths += [rate + d for d in range(-5, 6)] + [2 * rate + d for d in (-1, 0, 1)]
        lengths += [2047, 2048, 2049, 2272, MSG_MAX - 1, MSG_MAX]
        for n in lengths:
            cases.append((mode, n, fixed or 32))
        if fixed is None:
            for out in (1, rate - 4, rate, rate + 1, 2 * rate, 768, 1024):
                cases.append((mode, 34, out))
    out = []
    for mode, n, n_out in cases:
        msg = rng.randbytes(n)
        h = MODES[mode][0](msg)
        digest = h.digest() if MODES[mode][2] else h.digest(n_out)
        out += [mode, n, n_out] + words(msg) + words(digest)
    os.makedirs("kat/sha3", exist_ok=True)
    with open("kat/sha3/sweep.mem", "w", encoding="ascii") as f:
        f.writelines(f"{w:08x}\n" for w in out + [0xFFFFFFFF])
    print(f"wrote kat/sha3/sweep.mem ({len(cases)} cases)")


if __name__ == "__main__":
    main()

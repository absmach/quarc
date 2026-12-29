# SPDX-License-Identifier: Apache-2.0
"""Compare streamed SHAKE responses with hashlib across rate boundaries."""
import hashlib
from pathlib import Path


def main():
    lines = Path("build/lane-xof.txt").read_text().splitlines()
    cases = [(wide, length) for wide, rate in enumerate((136, 168))
             for length in (0, 1, 7, 8, rate - 1, rate, rate + 1, rate * 2, 513)]
    if len(lines) != len(cases):
        raise SystemExit("Missing or extra SHAKE results")
    for line, (wide, length) in zip(lines, cases):
        mode, size, data = line.split()
        shake = hashlib.shake_128 if wide else hashlib.shake_256
        message = bytes(i % 256 for i in range(length))
        if (int(mode), int(size)) != (wide, length) or data != shake(message).hexdigest(400):
            raise SystemExit(f"SHAKE mismatch for mode {wide}, length {length}")
    print(f"PASS {len(cases)} SHAKE128/256 cases with 400 bytes per response")


if __name__ == "__main__":
    main()

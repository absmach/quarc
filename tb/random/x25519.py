# SPDX-License-Identifier: Apache-2.0
"""X25519 from RFC 7748. For tests only: not constant time."""
from pathlib import Path

P = 2**255 - 19


def x25519(k, u):
    """Scalar and coordinate as little-endian integers, as on the hardware ports."""
    k = k & ~7 & (1 << 255) - 1 | 1 << 254
    u = u & (1 << 255) - 1
    a, b, c, d, swap = 1, 0, u, 1, 0
    for t in range(254, -1, -1):
        bit = k >> t & 1
        if swap ^ bit:
            a, c, b, d = c, a, d, b
        swap = bit
        e, f, g, h = (a + b) % P, (a - b) % P, (c + d) % P, (c - d) % P
        aa, bb, da, cb = e * e % P, f * f % P, h * e % P, g * f % P
        c, d = (da + cb) ** 2 % P, u * (da - cb) ** 2 % P
        a, b = aa * bb % P, (aa - bb) * (aa + 121665 * (aa - bb)) % P
    if swap:
        a, b = c, d
    return a * pow(b, P - 2, P) % P


def check(path):
    """Compare with tb/vectors/x25519.mem, which comes from RFC 7748 and the
    Python cryptography package. Mode 1 rows hold a public key operation."""
    for row in Path(path).read_text().splitlines():
        mode, *values = row.split()
        k, u, want = (int(v, 16) for v in values)
        assert x25519(k, 9 if mode == "1" else u) == want, "X25519 vector"
    return True

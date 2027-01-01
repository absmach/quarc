# SPDX-License-Identifier: Apache-2.0
"""Plain AES-256-GCM and HKDF-SHA-256 models, written from FIPS 197, SP 800-38D
and RFC 5869. Slow and not constant time: for tests only.

Run this file to check the cipher against tb/vectors/gcm_random.mem, which
comes from the Python cryptography package.
"""
import hashlib
import hmac


def _xtime(a):
    return (a << 1) ^ (0x11b if a & 0x80 else 0)


def _tables():
    exp, log, x = [0] * 255, [0] * 256, 1
    for i in range(255):
        exp[i], log[x] = x, i
        x ^= _xtime(x)
    box = []
    for a in range(256):
        b = exp[-log[a] % 255] if a else 0
        box.append(0x63 ^ b ^ (b << 1 | b >> 7) & 255 ^ (b << 2 | b >> 6) & 255
                   ^ (b << 3 | b >> 5) & 255 ^ (b << 4 | b >> 4) & 255)
    return box


SBOX = _tables()


def expand(key):
    w, rcon = [list(key[i:i + 4]) for i in range(0, 32, 4)], 1
    for i in range(8, 60):
        t = list(w[-1])
        if i % 8 == 0:
            t = [SBOX[b] for b in t[1:] + t[:1]]
            t[0] ^= rcon
            rcon = _xtime(rcon)
        elif i % 8 == 4:
            t = [SBOX[b] for b in t]
        w.append([a ^ b for a, b in zip(w[i - 8], t)])
    return [sum(w[i:i + 4], []) for i in range(0, 60, 4)]


def encrypt(keys, block):
    s = [a ^ b for a, b in zip(block, keys[0])]
    for r in range(1, 15):
        s = [SBOX[s[(i + 4 * (i % 4)) % 16]] for i in range(16)]
        if r < 14:
            mixed = []
            for c in range(0, 16, 4):
                col = s[c:c + 4]
                total = col[0] ^ col[1] ^ col[2] ^ col[3]
                mixed += [col[i] ^ total ^ _xtime(col[i] ^ col[(i + 1) % 4]) for i in range(4)]
            s = mixed
        s = [a ^ b for a, b in zip(s, keys[r])]
    return bytes(s)


def _multiply(x, h):
    z = 0
    for i in range(127, -1, -1):
        if x >> i & 1:
            z ^= h
        h = h >> 1 ^ (0xe1 << 120 if h & 1 else 0)
    return z


def blocks(data):
    return [data[i:i + 16].ljust(16, b"\0") for i in range(0, len(data), 16)]


class Gcm:
    def __init__(self, key):
        self.keys = expand(key)
        self.h = int.from_bytes(encrypt(self.keys, bytes(16)), "big")

    def crypt(self, iv, data):
        out = b""
        for n in range(0, len(data), 16):
            pad = encrypt(self.keys, iv + (n // 16 + 2).to_bytes(4, "big"))
            out += bytes(a ^ b for a, b in zip(data[n:n + 16], pad))
        return out

    def tag(self, iv, aad, cipher):
        y = 0
        sizes = (8 * len(aad)).to_bytes(8, "big") + (8 * len(cipher)).to_bytes(8, "big")
        for block in blocks(aad) + blocks(cipher) + [sizes]:
            y = _multiply(y ^ int.from_bytes(block, "big"), self.h)
        mask = encrypt(self.keys, iv + (1).to_bytes(4, "big"))
        return bytes(a ^ b for a, b in zip(y.to_bytes(16, "big"), mask))


def hkdf(ikm, info):
    """One 32-byte output with the default zero salt."""
    prk = hmac.digest(bytes(32), ikm, hashlib.sha256)
    return hmac.digest(prk, info + b"\x01", hashlib.sha256)


def check(path="tb/vectors/gcm_random.mem"):
    words = iter(open(path).read().split())
    count = int(next(words))
    for _ in range(count):
        alen, size = int(next(words)), int(next(words))
        key, iv, tag = (bytes.fromhex(next(words)) for _ in range(3))
        aad = b"".join(bytes.fromhex(next(words)) for _ in range(0, alen, 16))[:alen]
        # Each row holds ciphertext, then plaintext.
        rows = [(bytes.fromhex(next(words)), bytes.fromhex(next(words))) for _ in range(0, size, 16)]
        cipher, plain = (b"".join(r[i] for r in rows)[:size] for i in (0, 1))
        gcm = Gcm(key)
        assert gcm.crypt(iv, plain) == cipher and gcm.tag(iv, aad, cipher) == tag
    return count


if __name__ == "__main__":
    print(f"PASS: {check()} AES-256-GCM vectors")

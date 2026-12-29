#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""QuarcH02 software peer. Uses only public deterministic simulation seeds."""
import argparse
from hashlib import sha256, shake_256
from itertools import islice
from pathlib import Path

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import mldsa, mlkem, x25519
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from crypto_random_vectors import batch, generate


def derive(start):
    words = generate(batch(start) + batch(start + 32)[:16], 1, batch(start + 64))
    return [bytes.fromhex(w) for w in islice(words, 8)]


def fixture(existing, response, reply=None):
    raw = b"".join(int(w, 16).to_bytes(4, "little")
                   for w in Path("kat/kem_private.mem").read_text().split())
    entropy = b"".join(i.to_bytes(4, "little") for i in range(375, 423))
    kem = mlkem.MLKEM768PrivateKey.from_seed_bytes(shake_256(entropy).digest(64))
    if kem.public_key().public_bytes_raw() != raw[:1184]:
        raise ValueError("device KEM key")
    secret = kem.decapsulate(raw[1184:2272])
    device = mldsa.MLDSA65PrivateKey.from_seed_bytes(b"".join(w[::-1] for w in derive(0)))
    identity = shake_256(device.public_key().public_bytes_raw()).digest(32)
    binding = sha256(identity + raw[:2272]).digest()
    local = x25519.X25519PrivateKey.from_private_bytes(b"".join(derive(1000))[::-1])
    peer = x25519.X25519PrivateKey.from_private_bytes(sha256(b"channel peer").digest())
    local_pub = local.public_key().public_bytes_raw()
    peer_pub = peer.public_key().public_bytes_raw()
    signer = mldsa.MLDSA65PrivateKey.from_seed_bytes(sha256(b"channel signer").digest())
    pk = signer.public_key().public_bytes_raw()
    pin = shake_256(pk).digest(32)
    digest = sha256(b"QuarcH02" + (1).to_bytes(8, "big") + pin + binding + local_pub + peer_pub).digest()
    sig = signer.sign(digest) if existing is None else existing[-3309:]
    signer.public_key().verify(sig, digest)
    if response:
        device.public_key().verify(response.read_bytes(), b"QuarcD02" + digest)
    ikm = secret + peer.exchange(local.public_key())

    def cipher(direction):
        info = b"Quarc traffic v1" + digest + bytes([direction])
        return AESGCM(HKDF(hashes.SHA256(), 32, None, info).derive(ikm))

    tx, rx = cipher(1), cipher(2)
    if reply:
        record = bytes.fromhex(reply.read_text())
        if len(record) != 32 or record[:12] != (1).to_bytes(12, "big"):
            raise ValueError("unexpected reply length or sequence number")
        if tx.decrypt(record[:12], record[12:], None) != b"pong":
            raise ValueError("unexpected application reply")
    return (identity + pin + peer_pub[::-1] + local_pub[::-1] + digest +
            tx.encrypt(bytes(12), b"", None) + rx.encrypt(bytes(12), b"", None) +
            rx.encrypt((1).to_bytes(12, "big"), b"ping", None) + pk + sig)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--response", type=Path)
    parser.add_argument("--reply", type=Path)
    args = parser.parse_args()
    if args.reply and not args.response:
        parser.error("--reply requires --response")
    path = Path(__file__).resolve().parents[1] / "tb/vectors/channel.mem"
    if args.check or args.response:
        data = bytes.fromhex(path.read_text())
        if data != fixture(data, args.response, args.reply):
            raise SystemExit("channel fixture mismatch")
    else:
        data = fixture(None, None)
        path.write_text("".join(data[i:i+32].hex(" ") + "\n" for i in range(0, len(data), 32)))

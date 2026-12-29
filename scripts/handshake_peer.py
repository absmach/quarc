#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Public simulation keys only. Build the peer proof and first protected command."""
import argparse
from hashlib import sha256, shake_256
from pathlib import Path
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import mldsa, mlkem, x25519
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF


def fixture(existing=None):
    raw = b"".join(int(w, 16).to_bytes(4, "little")
                   for w in Path("kat/kem_private.mem").read_text().split())
    binding = sha256(raw[:2272]).digest()
    # Match the deterministic entropy stream of the private RTL fixture.
    entropy = b"".join(i.to_bytes(4, "little") for i in range(375, 423))
    keypair = mlkem.MLKEM768PrivateKey.from_seed_bytes(shake_256(entropy).digest(64))
    kem = keypair.decapsulate(raw[1184:2272])
    if keypair.public_key().public_bytes_raw() != raw[:1184] or kem != raw[2272:2304]:
        raise ValueError("ML-KEM fixture mismatch")
    device = x25519.X25519PrivateKey.from_private_bytes(sha256(b"device").digest())
    peer = x25519.X25519PrivateKey.from_private_bytes(sha256(b"peer").digest())
    device_pub = device.public_key().public_bytes_raw()
    peer_pub = peer.public_key().public_bytes_raw()
    signer = mldsa.MLDSA65PrivateKey.from_seed_bytes(sha256(b"test signer").digest())
    pk = signer.public_key().public_bytes_raw()
    pin = shake_256(pk).digest(32)
    def proof(identity, serial, offset):
        message = b"QuarcH01" + serial.to_bytes(8, "big") + pin + binding + device_pub + peer_pub
        digest = sha256(message).digest()
        signature = (identity.sign(digest) if existing is None else
                     existing[offset+1952:offset+5261])
        identity.public_key().verify(signature, digest)
        return digest, identity.public_key().public_bytes_raw() + signature

    digest, authorized = proof(signer, 1, 212)
    other = mldsa.MLDSA65PrivateKey.from_seed_bytes(sha256(b"untrusted test signer").digest())
    _, unauthorized = proof(other, 3, 5473)
    ikm = kem + peer.exchange(device.public_key())
    key = HKDF(hashes.SHA256(), 32, None, b"Quarc traffic v1" + digest + b"\x02").derive(ikm)
    packet = AESGCM(key).encrypt(bytes(12), b"test", None)
    return (device.private_bytes_raw()[::-1] + peer_pub[::-1] + pin + binding +
            device_pub[::-1] + digest + packet + authorized + unauthorized)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    path = Path(__file__).resolve().parents[1] / "tb/vectors/handshake.mem"
    if parser.parse_args().check:
        data = bytes.fromhex(path.read_text())
        if data != fixture(data):
            raise SystemExit("handshake fixture mismatch")
    else:
        data = fixture()
        path.write_text("".join(data[i:i+32].hex(" ") + "\n" for i in range(0, len(data), 32)))

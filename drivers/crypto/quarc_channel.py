# SPDX-License-Identifier: Apache-2.0
"""Experimental QuarcH02 host. The caller supplies enrolled keys and transport."""
from hashlib import sha256, shake_256
from typing import Protocol

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import mldsa, mlkem, x25519
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF


class Transport(Protocol):
    """Blocking exchanges of public bytes. Implement deadlines in the adapter."""
    def begin(self, ephemeral: bytes) -> bytes: ...
    def challenge(self, ciphertext: bytes) -> bytes: ...
    def authenticate(self, proof: bytes) -> tuple[bytes, bytes]: ...
    def confirm(self, tag: bytes) -> None: ...


def identity(public_key: bytes) -> bytes:
    return shake_256(public_key).digest(32)


_LIMIT = (1 << 64) - 1


def _serial(iv: bytes) -> int:
    value = int.from_bytes(iv, "big")
    if len(iv) != 12 or value >= _LIMIT:
        raise ValueError("invalid IV domain or sequence")
    return value


class Session:
    """Single-owner, ordered records. Do not copy, persist or share across threads."""

    def __init__(self, send: AESGCM, receive: AESGCM, finish_serial: int):
        self._send, self._receive = send, receive
        self._next, self._floor = 1, finish_serial + 1

    def close(self):
        self._send = self._receive = None

    def seal(self, plaintext: bytes, aad: bytes = b"") -> bytes:
        if self._send is None:
            raise RuntimeError("session closed")
        if len(plaintext) > 4096 or len(aad) > 65535:
            raise ValueError("record exceeds default service limits")
        if self._next >= _LIMIT:
            raise OverflowError("sequence exhausted")
        iv = self._next.to_bytes(12, "big")
        self._next += 1
        return iv + self._send.encrypt(iv, plaintext, aad)

    def open(self, record: bytes, aad: bytes = b"") -> bytes:
        if self._receive is None:
            raise RuntimeError("session closed")
        if not 28 <= len(record) <= 4096 + 28 or len(aad) > 65535:
            raise ValueError("invalid record length")
        iv = record[:12]
        serial = _serial(iv)
        if serial < self._floor:
            raise ValueError("replayed record")
        plaintext = self._receive.decrypt(iv, record[12:], aad)
        self._floor = serial + 1
        return plaintext


def connect(link: Transport, device: mldsa.MLDSA65PublicKey,
            signer: mldsa.MLDSA65PrivateKey) -> Session:
    """Start a fresh exchange. Discard the transport on any exception."""
    private = x25519.X25519PrivateKey.generate()
    local = private.public_key().public_bytes_raw()
    pk = link.begin(local)
    secret, ciphertext = mlkem.MLKEM768PublicKey.from_public_bytes(pk).encapsulate()
    challenge = link.challenge(ciphertext)
    if len(challenge) != 40 or challenge[:8] == bytes(8):
        raise ValueError("invalid challenge")
    remote = challenge[8:]
    shared = private.exchange(x25519.X25519PublicKey.from_public_bytes(remote))
    public = signer.public_key().public_bytes_raw()
    binding = sha256(identity(device.public_bytes_raw()) + pk + ciphertext).digest()
    digest = sha256(b"QuarcH02" + challenge[:8] + identity(public) +
                    binding + remote + local).digest()
    signature, finish = link.authenticate(public + signer.sign(digest))
    device.verify(signature, b"QuarcD02" + digest)
    if len(finish) != 28:
        raise ValueError("invalid device confirmation")
    serial = _serial(finish[:12])

    def traffic(direction):
        info = b"Quarc traffic v1" + digest + bytes([direction])
        return AESGCM(HKDF(hashes.SHA256(), 32, None, info).derive(secret + shared))

    receive, send = traffic(1), traffic(2)
    receive.decrypt(finish[:12], finish[12:], b"")
    link.confirm(send.encrypt(bytes(12), b"", b""))
    return Session(send, receive, serial)

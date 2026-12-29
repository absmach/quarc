# SPDX-License-Identifier: Apache-2.0
"""Host contract checks independent of the simulator."""
from hashlib import sha256
import unittest

from cryptography.exceptions import InvalidSignature, InvalidTag
from cryptography.hazmat.primitives.asymmetric import mldsa, mlkem, x25519
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from quarc_channel import Session, connect, identity


class Unconfirmed:
    """Sign the public transcript, then supply an invalid confirmation."""
    def __init__(self):
        self.signer = mldsa.MLDSA65PrivateKey.generate()
        self.device = self.signer.public_key()
        self.pk = mlkem.MLKEM768PrivateKey.generate().public_key().public_bytes_raw()
        self.prefix = b"QuarcD02"
        self.confirmed = False

    def begin(self, ephemeral):
        self.host = ephemeral
        return self.pk

    def challenge(self, ciphertext):
        self.binding = sha256(identity(self.device.public_bytes_raw()) + self.pk + ciphertext).digest()
        self.remote = x25519.X25519PrivateKey.generate().public_key().public_bytes_raw()
        return (3).to_bytes(8, "big") + self.remote

    def authenticate(self, proof):
        public = proof[:1952]
        digest = sha256(b"QuarcH02" + (3).to_bytes(8, "big") + identity(public) +
                        self.binding + self.remote + self.host).digest()
        mldsa.MLDSA65PublicKey.from_public_bytes(public).verify(proof[1952:], digest)
        return self.signer.sign(self.prefix + digest), bytes(28)

    def confirm(self, tag):
        self.confirmed = True


class HostTest(unittest.TestCase):
    def test_authentication(self):
        for prefix, error in [(b"QuarcD02", InvalidTag), (b"incorrect", InvalidSignature)]:
            link = Unconfirmed()
            link.prefix = prefix
            with self.assertRaises(error):
                connect(link, link.device, mldsa.MLDSA65PrivateKey.generate())
            self.assertFalse(link.confirmed)

    def test_records(self):
        send, receive = (AESGCM(AESGCM.generate_key(256)) for _ in range(2))
        session = Session(send, receive, 4)
        iv = (6).to_bytes(12, "big")
        response = iv + receive.encrypt(iv, b"reply", b"aad")
        with self.assertRaises(InvalidTag):
            session.open(response, b"changed")
        self.assertEqual(session.open(response, b"aad"), b"reply")
        with self.assertRaises(ValueError):
            session.open(response, b"aad")
        with self.assertRaises(ValueError):
            session.seal(bytes(4097))
        for i in (1, 2):
            record = session.seal(b"command", b"aad")
            self.assertEqual(record[:12], i.to_bytes(12, "big"))
            self.assertEqual(send.decrypt(record[:12], record[12:], b"aad"), b"command")
        session.close()
        with self.assertRaises(RuntimeError):
            session.seal(b"")
        with self.assertRaises(RuntimeError):
            session.open(response)

    def test_reserved_serials(self):
        cipher = AESGCM(AESGCM.generate_key(256))
        session = Session(cipher, cipher, 7)
        for n in (0, 7, (1 << 64) - 1, 1 << 64):
            iv = n.to_bytes(12, "big")
            with self.assertRaises(ValueError):
                session.open(iv + cipher.encrypt(iv, b"", b""))
        session._next = (1 << 64) - 1
        with self.assertRaises(OverflowError):
            session.seal(b"")


if __name__ == "__main__":
    unittest.main()

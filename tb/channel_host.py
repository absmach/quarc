# SPDX-License-Identifier: Apache-2.0
"""Live QuarcH02 test over simulator pipes, without device secrets or KAT files."""
import signal
import subprocess
import sys

from cryptography.hazmat.primitives.asymmetric import mldsa
from quarc_channel import connect, identity

# Trusted pin for the testbench's fixed public device identity only.
DEVICE = bytes.fromhex("d5ae05337325a9baeae34a5eff80506f62bef7d0bc7e0cbdf122fab9bf1a278b")


class Bridge:
    def __init__(self, proc):
        self.proc = proc

    def read(self, label, size):
        line = self.proc.stdout.readline(2 * size + len(label) + 4)
        name, _, data = line.strip().partition(" ")
        if name != label or len(data) != 2 * size:
            raise RuntimeError(f"expected {label}, got {line[:80]!r}")
        return bytes.fromhex(data)

    def send(self, data):
        self.proc.stdin.write(data.hex(" ") + "\n")
        self.proc.stdin.flush()

    def begin(self, ephemeral):
        self.send(ephemeral)
        return self.read("kem", 1184)

    def challenge(self, ciphertext):
        self.send(ciphertext)
        return self.read("challenge", 40)

    def authenticate(self, proof):
        self.send(proof)
        return self.read("signature", 3309), self.read("finish", 28)

    def confirm(self, tag):
        self.send(tag)
        self.read("connected", 0)


def provision(link):
    enrolled = link.read("identity", 1952)
    if identity(enrolled) != DEVICE:
        raise ValueError("unexpected test device")
    signer = mldsa.MLDSA65PrivateKey.generate()
    # Test supervisor provisions both pins separately from the peer exchange.
    link.send(DEVICE + identity(signer.public_key().public_bytes_raw()))
    return mldsa.MLDSA65PublicKey.from_public_bytes(enrolled), signer


def exercise(proc):
    link = Bridge(proc)
    session = connect(link, *provision(link))
    try:
        command = session.seal(b"ping")
        if command[:12] != (1).to_bytes(12, "big"):
            raise ValueError("unexpected first application IV")
        link.send(command)
        if session.open(link.read("reply", 32)) != b"pong":
            raise ValueError("unexpected reply")
    finally:
        session.close()
    output = proc.stdout.read()
    if proc.wait() or "PASS channel complete" not in output:
        raise RuntimeError(output[:200])


def timeout(*_):
    raise TimeoutError("simulator deadline")


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, timeout)
    with subprocess.Popen([*sys.argv[1:], "+host"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as proc:
        signal.alarm(300)
        try:
            exercise(proc)
        finally:
            signal.alarm(0)
            if proc.poll() is None:
                proc.kill()
    print("PASS live QuarcH02 host, mutual confirmation and encrypted ping/pong")

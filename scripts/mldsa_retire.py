#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Encode the fixed QMR1 retirement message and generate public test evidence."""
import argparse
from pathlib import Path
import struct
import subprocess
import tempfile

from mldsa_boot import manifest, signer


def request(device, challenge, attempt, epoch, retire, primary, backup, release, recovery):
    if any(len(x) != 16 or not any(x) for x in (device, challenge)):
        raise ValueError("device and challenge must be nonzero 16-byte values")
    if retire not in (1, 2) or primary == backup or len(primary) != 32 or len(backup) != 32:
        raise ValueError("invalid retirement or anchor pair")
    if len(release) != 52 or len(recovery) != 52 or release[:4] != b"QMB1" or release[:8] != recovery[:8]:
        raise ValueError("expected two QMB1 manifests for the same target")
    return (b"QMR1" + release[4:8] + struct.pack(">3I", attempt, epoch, retire)
            + device + challenge + primary + backup + release[8:] + recovery[8:])


def fixture():
    anchors = (Path(__file__).resolve().parents[1] / "tb/vectors/mldsa-boot.bin").read_bytes()[:64]
    message = request(bytes(range(16)), bytes(range(16, 32)), 1, 1, 1,
                      anchors[32:], anchors[:32], manifest(bytes(range(52)), 1, 0, 5),
                      manifest(bytes(range(60)), 1, 2, 7))
    key = subprocess.check_output(["openssl", "genpkey", "-algorithm", "ML-DSA-65"])
    der = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"], input=key)
    public = der[-1952:]
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        (path/"message").write_bytes(message)
        (path/"public").write_bytes(der)
        args = ["openssl", "pkeyutl", "-rawin", "-in", "message"]
        sig = subprocess.check_output(args + ["-sign", "-inkey", "/dev/stdin"], input=key, cwd=tmp)
        (path/"signature").write_bytes(sig)
        subprocess.run(args + ["-verify", "-pubin", "-inkey", "public", "-keyform", "DER",
                               "-sigfile", "signature"], check=True, cwd=tmp)
    if len(sig) != 3309 or len(message) != 204:
        raise ValueError("unexpected fixture size")
    return signer(public) + public + sig


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture", type=Path, required=True)
    with parser.parse_args().fixture.open("xb") as out:
        out.write(fixture())

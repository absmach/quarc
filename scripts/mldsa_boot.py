#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Build a QMB1 boot manifest for offline pure ML-DSA-65 signing."""
import argparse
import hashlib
from pathlib import Path
import struct
import subprocess
import tempfile


def manifest(image, target, source, version):
    if not image or len(image) % 4 or len(image) > 0xfffffffc:
        raise ValueError("firmware must contain complete 32-bit words")
    if source not in range(3) or not 1 <= version <= 0xffffffff or not 0 <= target <= 0xffffffff:
        raise ValueError("invalid source, version or target")
    return struct.pack(">4s4I", b"QMB1", target, source, version, len(image)//4) + hashlib.sha256(image).digest()


def signer(public):
    if len(public) != 1952:
        raise ValueError("expected a raw ML-DSA-65 public key")
    return hashlib.shake_256(public).digest(32)


def fixtures():
    # Keep temporary private keys in the OpenSSL subprocess inputs.
    keys = [subprocess.check_output(["openssl", "genpkey", "-algorithm", "ML-DSA-65"])
            for _ in range(2)]
    public = []
    for key in keys:
        der = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"], input=key)
        if der[:22].hex() != "308207b2300b0609608648016503040312038207a100":
            raise ValueError("unexpected public key encoding")
        public.append(der[22:])
    output = bytearray(signer(public[0]) + signer(public[1]))
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        for words, source, version, which, target in (
                (13, 0, 5, 0, 1), (14, 1, 6, 1, 1), (15, 2, 7, 0, 1),
                (16, 0, 8, 0, 1), (17, 0, 9, 0, 1), (17, 0, 9, 0, 2)):
            image = bytes(range(words*4))
            msg = manifest(image, target, source, version)
            (path/"message").write_bytes(msg)
            args = ["openssl", "pkeyutl", "-rawin", "-in", "message"]
            sig = subprocess.check_output(args + ["-sign", "-inkey", "/dev/stdin"],
                                          input=keys[which], cwd=tmp)
            if len(sig) != 3309:
                raise ValueError("unexpected signature length")
            (path/"signature").write_bytes(sig)
            subprocess.run(args + ["-verify", "-pubin", "-inkey", "/dev/stdin",
                                   "-sigfile", "signature"], input=subprocess.check_output(
                ["openssl", "pkey", "-pubout"], input=keys[which]), cwd=tmp, check=True)
            output.extend(msg + image + public[which] + sig)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    which = parser.add_mutually_exclusive_group(required=True)
    which.add_argument("--fixtures", action="store_true", help="generate public simulation inputs")
    which.add_argument("--image", type=Path)
    which.add_argument("--public", type=Path, help="derive signer ID from raw public key")
    for field in ("version", "target", "source"):
        parser.add_argument("--" + field, type=lambda s: int(s, 0))
    args = parser.parse_args()
    if args.image:
        if None in (args.target, args.version, args.source):
            parser.error("image needs --target, --version and --source")
        data = manifest(args.image.read_bytes(), args.target, args.source, args.version)
    elif args.public:
        data = signer(args.public.read_bytes())
    else:
        data = fixtures()
    with args.output.open("xb") as out:
        out.write(data)


if __name__ == "__main__":
    main()

# SPDX-License-Identifier: Apache-2.0
"""Check the managed signer bench against the independent DRBG and OpenSSL."""
import argparse
from itertools import islice
from pathlib import Path
import subprocess
import tempfile

from crypto_random_vectors import vectors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("packet", nargs="?", type=Path, default=Path("build/managed-sign.bin"))
    data = parser.parse_args().packet.read_bytes()
    if len(data) != 1952 + 3309:
        raise ValueError("expected one public key and signature")
    seed = b"".join(bytes.fromhex(word)[::-1] for word in islice(vectors(), 8))
    key = bytes.fromhex("3034020100300b060960864801650304031204228020") + seed
    public = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"],
                                     input=key)
    if len(public) != 1974 or public[22:] != data[:1952]:
        raise ValueError("wrong public key for the conditioned test seed")
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        (path/"public.der").write_bytes(public)
        (path/"signature").write_bytes(data[1952:])
        (path/"message").write_bytes(bytes(range(16)))
        subprocess.run(["openssl", "pkeyutl", "-verify", "-rawin", "-pubin",
                        "-inkey", "public.der", "-sigfile", "signature",
                        "-in", "message"], cwd=tmp, check=True)


if __name__ == "__main__":
    main()

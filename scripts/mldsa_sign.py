# SPDX-License-Identifier: Apache-2.0
"""OpenSSL interop for the public ML-DSA-65 signing test key only."""
import argparse
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", type=Path, help="check the two signatures from simulation")
    args = parser.parse_args()
    key = bytes.fromhex("3034020100300b060960864801650304031204228020") + bytes(range(32))
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        public = subprocess.check_output(["openssl", "pkey", "-pubout"], input=key)
        (path/"public").write_bytes(public)
        command = ["openssl", "pkeyutl", "-rawin", "-in", "message"]
        if args.check:
            data = args.check.read_bytes()
            if len(data) != 6618:
                raise ValueError("expected exactly two signatures")
            for message, sig in [(bytes(range(70)), data[:3309]), (b"", data[3309:])]:
                (path/"message").write_bytes(message)
                (path/"signature").write_bytes(sig)
                subprocess.run(command + ["-verify", "-pubin", "-inkey", "public",
                                         "-sigfile", "signature"], cwd=tmp, check=True)
        else:
            (path/"message").write_bytes(bytes(range(70)))
            sig = subprocess.check_output(command + ["-sign", "-inkey", "/dev/stdin",
                                          "-pkeyopt", "deterministic:1"], input=key, cwd=tmp)
            if len(sig) != 3309:
                raise ValueError("unexpected signature length")
            Path("tb/vectors/mldsa-sign.bin").write_bytes(sig)


if __name__ == "__main__":
    main()

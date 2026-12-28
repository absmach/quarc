# SPDX-License-Identifier: Apache-2.0
"""Generate public ML-DSA-65 boundary cases with ML-DSA capable OpenSSL."""
from pathlib import Path
import struct
import subprocess
import tempfile


def main():
    key = subprocess.check_output(["openssl", "genpkey", "-algorithm", "ML-DSA-65"])
    der = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"], input=key)
    if len(der) != 1974 or der[:22].hex() != "308207b2300b0609608648016503040312038207a100":
        raise ValueError("unexpected ML-DSA-65 public key encoding")
    cases = bytearray()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        (path/"public.der").write_bytes(der)
        # 64 bytes tr and two domain bytes precede the message in SHAKE256.
        for i, size in enumerate((0, 69, 70, 71, 206), 1):
            message = bytes(range(size))
            (path/"message").write_bytes(message)
            args = ["openssl", "pkeyutl", "-rawin", "-in", "message"]
            sig = subprocess.check_output(args + ["-sign", "-inkey", "/dev/stdin"],
                                          input=key, cwd=tmp)
            if len(sig) != 3309:
                raise ValueError("unexpected signature length")
            (path/"sig").write_bytes(sig)
            subprocess.run(args + ["-verify", "-pubin", "-inkey", "public.der",
                                   "-sigfile", "sig"], check=True, cwd=tmp)
            cases.extend(struct.pack(">BBBH", i, 1, 0, size))
            cases.extend(der[22:] + sig + message)
    Path("build/mldsa-openssl.bin").write_bytes(cases)


if __name__ == "__main__":
    main()

# SPDX-License-Identifier: Apache-2.0
"""Generate deliberately public deterministic ML-DSA-65 keygen test records."""
import subprocess
from itertools import islice
from pathlib import Path

from crypto_random_vectors import vectors


def record(seed):
    # PKCS#8 seed-only, id-ml-dsa-65
    key = bytes.fromhex("3034020100300b060960864801650304031204228020") + seed
    args = ["openssl", "pkey", "-outform", "DER"]
    public = subprocess.check_output(args + ["-pubout"], input=key)
    private = subprocess.check_output(args + ["-provparam", "ml-dsa.output_formats=priv-only"],
                                      input=key)
    if (len(public) != 1974 or len(private) != 4060 or
            public[:22].hex() != "308207b2300b0609608648016503040312038207a100" or
            private[:28].hex() != "30820fd8020100300b060960864801650304031204820fc404820fc0"):
        raise ValueError("unexpected ML-DSA-65 encoding")
    return seed + public[22:] + private[28:]


if __name__ == "__main__":
    conditioned = b"".join(bytes.fromhex(word)[::-1] for word in islice(vectors(), 8))
    Path("tb/vectors/mldsa-keygen.bin").write_bytes(
        record(bytes(range(32))) + record(bytes([0xff]) * 32) + record(conditioned))

# SPDX-License-Identifier: Apache-2.0
"""OpenSSL peer for the one-shot signing supervisor simulation."""
import argparse
from pathlib import Path
import subprocess
import tempfile

from mldsa_boot import signer

PREFIX = bytes.fromhex("308207b2300b0609608648016503040312038207a100")



def exercise(check, soc, board):
    if board and not check:
        packet = Path("build/soc-request.bin").read_bytes()
        if len(packet) != 5293 or signer(packet[32:1984]) != packet[:32]:
            raise ValueError("invalid authority fixture")
        Path("build/ulx3s-anchor.mem").write_text(packet[:32].hex() + "\n")
        Path("build/ulx3s-proof.mem").write_text(packet[32:].hex("\n", 1) + "\n")
        return
    name = "ulx3s" if board else "soc" if soc else "supervisor"
    challenge = bytes(range(24)) + (1).to_bytes(8, "big") if soc or board else bytes(range(32))
    body = (7).to_bytes(4, "big") + challenge + bytes(range(16))
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        msg = path / "message"
        args = ["openssl", "pkeyutl", "-rawin", "-in", str(msg)]
        if check:
            packet = Path(f"build/{name}-response.bin").read_bytes()
            if len(packet) != 5261:
                raise ValueError("invalid response length")
            msg.write_bytes(b"QSR1" + body)
            sig = path / "signature"
            sig.write_bytes(packet[1952:])
            subprocess.run(args + ["-verify", "-pubin", "-inkey", "/dev/stdin",
                                   "-keyform", "DER", "-sigfile", str(sig)],
                           input=PREFIX + packet[:1952], check=True)
        else:
            msg.write_bytes(b"QSA1" + body)
            key = subprocess.check_output(["openssl", "genpkey", "-algorithm", "ML-DSA-65"])
            public = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"],
                                             input=key)
            proof = subprocess.check_output(args + ["-sign", "-inkey", "/dev/stdin"], input=key)
            if not public.startswith(PREFIX) or len(proof) != 3309:
                raise ValueError("unexpected ML-DSA encoding")
            pk = public[len(PREFIX):]
            Path(f"build/{name}-request.bin").write_bytes(signer(pk) + pk + proof)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--board", action="store_true")
    parser.add_argument("--soc", action="store_true")
    exercise(**vars(parser.parse_args()))

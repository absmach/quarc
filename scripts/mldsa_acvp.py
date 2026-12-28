#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Reproduce the offline pure ML-DSA-65 external signature verification fixture."""
import hashlib
import json
from pathlib import Path
import struct
import urllib.request

REVISION = "c719d09ba78c58c8a2083f0967c23fafb2e088bc"
BASE = f"https://raw.githubusercontent.com/usnistgov/ACVP-Server/{REVISION}/gen-val/json-files/ML-DSA-sigVer-FIPS204"


def group(name, digest):
    with urllib.request.urlopen(f"{BASE}/{name}.json", timeout=30) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"{name} digest mismatch")
    return next(g for g in json.loads(data)["testGroups"] if g["tgId"] == 3)


def main():
    prompt = group("prompt", "c079f98addbde09bb8a577fa37683fa592a32e82ea116f1de21c91eda8c8c9bb")
    results = group("expectedResults", "09404115e6ae01df4d7da39d26923f5e7d0f4f4aa8337968e06151ec322e4013")
    if (prompt["parameterSet"], prompt["signatureInterface"], prompt["preHash"]) != (
            "ML-DSA-65", "external", "pure"):
        raise ValueError("unexpected test group")
    answers = {t["tcId"]: t["testPassed"] for t in results["tests"]}
    fixture = bytearray()
    for t in prompt["tests"]:
        pk, sig, ctx, msg = (bytes.fromhex(t[k]) for k in ("pk", "signature", "context", "message"))
        if len(pk) != 1952 or len(sig) != 3309 or len(msg) > 8192:
            raise ValueError("unexpected vector length")
        fixture.extend(struct.pack(">BBBH", t["tcId"], answers[t["tcId"]], len(ctx), len(msg)))
        fixture.extend(pk + sig + ctx + msg)
    Path("tb/vectors/mldsa65.bin").write_bytes(fixture)


if __name__ == "__main__":
    main()

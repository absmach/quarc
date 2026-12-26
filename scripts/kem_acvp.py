#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Pack pinned NIST ACVP samples for the simulation-only ML-KEM engine bench."""
import hashlib
import json
from pathlib import Path
import struct
import urllib.request

REVISION = "3adf0837732eab0f801b387692b2db2166687208"
BASE = f"https://raw.githubusercontent.com/usnistgov/ACVP-Server/{REVISION}/gen-val/json-files"
DIGESTS = {
    "keyGen": "1708c2d54d17a53577cd56694c002ef7a6687baaf05d567a077fee770a56d713",
    "encapDecap": "42d4cf0816c9998fd43259ffd28773944be096a94dff2140346fa3f6de75f055",
}
OUTPUT = Path("build/acvp")


def samples(mode):
    source = OUTPUT / f"{mode}.json"
    if source.exists():
        data = source.read_bytes()
    else:
        url = f"{BASE}/ML-KEM-{mode}-FIPS203/internalProjection.json"
        with urllib.request.urlopen(url, timeout=30) as response:
            data = response.read()
    if hashlib.sha256(data).hexdigest() != DIGESTS[mode]:
        raise ValueError(f"{source} differs from pinned NIST sample")
    if not source.exists():
        source.write_bytes(data)
    for group in json.loads(data)["testGroups"]:
        if group["parameterSet"] == "ML-KEM-768":
            yield group.get("function", mode), group["tests"]


def field(case, name, size):
    value = bytes.fromhex(case[name])
    if len(value) != size:
        raise ValueError(f"tcId {case['tcId']} malformed {name}")
    return value


def record(operation, case):
    # Fixed record of 994 little-endian words. Private slot input/output
    # follows the public data. Each 12-bit coefficient uses a 16-bit lane.
    keygen = operation == "keyGen"
    encaps = operation == "encapsulation"
    check = operation == "encapsulationKeyCheck"
    op = 2 if keygen else 5 if encaps or check else 1
    reject = check and not case["testPassed"]
    seed = bytes(64)
    if keygen:
        seed = field(case, "d", 32) + field(case, "z", 32)
    elif encaps:
        seed = field(case, "m", 32) + bytes(32)
    ek = field(case, "ek", 1184)
    ct = bytes(1088) if keygen or check else field(case, "c", 1088)
    session = bytes(32) if keygen or check else field(case, "k", 32)
    private = bytes(1600)
    if keygen or op == 1:
        dk = field(case, "dk", 2400)
        if dk[1152:2336] != ek:
            raise ValueError("inconsistent embedded public key")
        packed = int.from_bytes(dk[:1152], "little")
        coeffs = [(packed >> (12*i)) & 4095 for i in range(768)]
        private = struct.pack("<768H", *coeffs) + dk[-32:] + dk[-64:-32]
    return struct.pack("<II", case["tcId"], op | (reject << 8) | (check << 9)) + seed + ek + ct + session + private


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    counts = {}
    records = []
    for mode in DIGESTS:
        for operation, cases in samples(mode):
            counts[operation] = counts.get(operation, 0) + len(cases)
            # There is no private-key import or corresponding check command.
            if operation != "decapsulationKeyCheck":
                records.extend(record(operation, case) for case in cases)
    if counts != dict(keyGen=25, encapsulation=25, decapsulation=10,
                      encapsulationKeyCheck=10, decapsulationKeyCheck=10):
        raise ValueError(f"unexpected sample groups {counts}")
    with (OUTPUT / "kem.mem").open("w") as out:
        for data in records:
            for word in struct.unpack("<994I", data):
                out.write(f"{word:08x}\n")
    print(f"Packed {len(records)} ML-KEM-768 cases. Excluded 10 private-key import checks.")


if __name__ == "__main__":
    main()

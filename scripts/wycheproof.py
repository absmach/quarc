#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Convert the pinned Wycheproof vectors for the hardware benches.

Writes build/wycheproof/BENCH.N, N parts per bench so they can run side by
side. Cases outside the hardware interface, such as wrong lengths, are counted
and printed. The Python models of the random tests are checked as well.
"""
import hashlib
import hmac
import json
import struct
import sys
import urllib.request
from collections import Counter
from pathlib import Path

from gen_mlkem_kat import decaps, keygen
from kem_acvp import record
sys.path.insert(0, "tb/random")
import aesgcm
from x25519 import x25519

REVISION = "cb2308fa39a7451e03405ef4796d62dc9924d82d"
BASE = f"https://raw.githubusercontent.com/C2SP/wycheproof/{REVISION}/testvectors_v1"
DIGESTS = {
    "aes_gcm": "985e5ecc172e181eaf49e89508b9470dcf478002eb7e8559c707eb42dc97dfe7",
    "hkdf_sha256": "bb2b462a38b251cb52a2aede706d6d4b62b26864f4e80c95497507ddb07c5f1e",
    "mldsa_65_sign_seed": "e26b2bb9ab8d45ed570ba6828c7e40b6fa3e1545bb8bc2c449c77531760133e0",
    "mldsa_65_verify": "1ca235f61928421a173a171780beb00264ae9155dc33c52a11e1766cc7979034",
    "mlkem_768_encaps": "9d4381f94c40853bba430245b94968b7390d9175aacd9f1ae4e250a71c78b713",
    "mlkem_768_keygen_seed": "fde5abe284396f4cb3c4610b90d680f0b57782e94c3365c97aee59e24881ebe4",
    "mlkem_768": "c59c067ae794c343df575dd90f6f7458f51881b11a22d6e9d8677c8d9ee21e90",
    "x25519": "35c3f5231cf25cc640b524d403461deee9e49441d5d915a3a25b2c8ff5adbe7d",
}
OUTPUT = Path("build/wycheproof")
PARTS = 4
skipped = Counter()


def cases(name):
    source = OUTPUT / f"{name}.json"
    if not source.exists():
        with urllib.request.urlopen(f"{BASE}/{name}_test.json", timeout=60) as response:
            source.write_bytes(response.read())
    data = source.read_bytes()
    if hashlib.sha256(data).hexdigest() != DIGESTS[name]:
        raise ValueError(f"{source} differs from the pinned file")
    for group in json.loads(data)["testGroups"]:
        for case in group["tests"]:
            yield group, case, {k: bytes.fromhex(v) for k, v in case.items()
                                if isinstance(v, str) and k not in ("result", "comment")}


def write(bench, records, header=lambda n: b""):
    for part in range(PARTS):
        chosen = records[part::PARTS]
        (OUTPUT / f"{bench}.{part}").write_bytes(header(len(chosen)) + b"".join(chosen))
    print(f"{bench:8} {len(records):4} cases, skipped {sum(n for (b, _), n in skipped.items() if b == bench)}:",
          ", ".join(f"{n} {why}" for (b, why), n in skipped.items() if b == bench) or "none")


def curve():
    out = []
    for _, case, f in cases("x25519"):
        k, u, want = (int.from_bytes(f[n], "little") for n in ("private", "public", "shared"))
        assert x25519(k, u) == want, "model"
        out.append(f"0 {k:064x} {u:064x} {want:064x}\n".encode())
    write("x25519", out)


def gcm():
    out = []
    for group, case, f in cases("aes_gcm"):
        if (group["keySize"], group["ivSize"]) != (256, 96):
            skipped["gcm", "other key or nonce size"] += 1
            continue
        model = aesgcm.Gcm(f["key"])
        text = model.crypt(f["iv"], f["msg"])
        tag = model.tag(f["iv"], f["aad"], text)
        good = case["result"] == "valid"
        assert text == f["ct"] and (tag == f["tag"]) == good, "model"
        assert len(f["aad"]) <= 4096 and len(text) <= 4096
        rows = [f"{len(f['aad'])} {len(text)} {f['key'].hex()} {f['iv'].hex()} {tag.hex()} {(b'' if good else f['tag']).hex() or '0'}"]
        rows += [f["aad"][i:i + 16].ljust(16, b"\0").hex() for i in range(0, len(f["aad"]), 16)]
        rows += [f"{text[i:i + 16].ljust(16, bytes(1)).hex()} {f['msg'][i:i + 16].ljust(16, bytes(1)).hex()}" for i in range(0, len(text), 16)]
        out.append(("\n".join(rows) + "\n").encode())
    write("gcm", out, lambda n: f"{n}\n".encode())


def kdf():
    """No hardware accepts free HKDF inputs. This checks the model."""
    for _, case, f in cases("hkdf_sha256"):
        if case["result"] == "valid":

            prk = hmac.digest(f["salt"] or bytes(32), f["ikm"], "sha256")
            okm = block = b""
            for i in range(1, -(-case["size"] // 32) + 1):
                block = hmac.digest(prk, block + f["info"] + bytes([i]), "sha256")
                okm += block
            assert okm[:case["size"]] == f["okm"]


def verify():
    out = []
    for group, case, f in cases("mldsa_65_verify"):
        key, context = bytes.fromhex(group["publicKey"]), f.get("ctx", b"")
        if len(key) != 1952 or len(f["sig"]) != 3309 or len(context) > 255:
            assert case["result"] == "invalid"
            skipped["verify", "wrong lengths"] += 1
            continue
        out.append(struct.pack(">BBBH", case["tcId"], case["result"] == "valid", len(context), len(f["msg"]))
                   + key + f["sig"] + context + f["msg"])
    write("verify", out)


def sign():
    """Record: case, message length, seed, rnd, message, signature."""
    out = []
    for group, case, f in cases("mldsa_65_sign_seed"):
        seed = bytes.fromhex(group["privateSeed"])
        if case["result"] != "valid" or "msg" not in f or f.get("ctx"):
            skipped["sign", "with a context, outside hash or bad key"] += 1
            continue
        out.append(struct.pack(">BH", case["tcId"], len(f["msg"])) + seed + f.get("rnd", bytes(32)) + f["msg"] + f["sig"])
    write("sign", out)


def kem():
    out = []

    def add(operation, case, **fields):
        row = {"tcId": case["tcId"], "testPassed": case["result"] == "valid"}
        data = record(operation, row | {k: v.hex() for k, v in fields.items()})
        out.append("".join(f"{w:08x}\n" for w in struct.unpack("<994I", data)).encode())

    for _, case, f in cases("mlkem_768_keygen_seed"):
        d, z = f["seed"][:32], f["seed"][32:]
        assert tuple(keygen(d, z)) == (f["ek"], f["dk"]), "model"
        add("keyGen", case, d=d, z=z, ek=f["ek"], dk=f["dk"])
    for _, case, f in cases("mlkem_768_encaps"):
        if len(f["ek"]) != 1184:
            skipped["kem", "wrong lengths"] += 1
        elif case["result"] == "valid":
            add("encapsulation", case, m=f["m"], ek=f["ek"], c=f["c"], k=f["K"])
        else:
            add("encapsulationKeyCheck", case, ek=f["ek"])
    for _, case, f in cases("mlkem_768"):
        if len(f["seed"]) != 64 or len(f["c"]) != 1088:
            skipped["kem", "wrong lengths"] += 1
            continue
        assert case["result"] == "valid"
        ek, dk = keygen(f["seed"][:32], f["seed"][32:])
        assert ek == f["ek"] and decaps(dk, f["c"]) == f["K"], "model"
        add("decapsulation", case, ek=ek, dk=dk, c=f["c"], k=f["K"])
    write("kem", out)


if __name__ == "__main__":
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for convert in (kdf, curve, gcm, verify, sign, kem):
        convert()

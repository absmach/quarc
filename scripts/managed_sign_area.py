#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Attribute flattened ECP5 cells by retained name. No timing claims."""

import json
import sys
from collections import Counter
from pathlib import Path


def report(path):
    cells = json.loads(path.read_bytes())["modules"]["quarc_managed_sign"]["cells"]
    blocks = {"signer.slot.": "Key generation", "signer.": "Signing",
              "verifier.": "Verification", "random_source.": "Conditioner and DRBG",
              "shared_engine.": "Shared SHAKE", "": "Other"}
    counts = {label: Counter() for label in blocks.values()}
    shake = Counter()
    total = Counter()
    for name, cell in cells.items():
        kind = cell["type"]
        label = next(label for prefix, label in blocks.items() if name.startswith(prefix))
        counts[label][kind] += 1
        total[kind] += 1
        if ".xof." in name:
            shake[kind] += 1

    types = ("LUT4", "TRELLIS_FF", "DP16KD", "MULT18X18D")
    if not all(total[k] for k in types):
        raise ValueError("Expected an ECP5 mapped signing netlist")
    print("Estimated attribution by flattened cell name")
    print(f"{'Block':24}", *(f"{k:>11}" for k in types))
    for label, count in [*counts.items(), ("Total", total), ("Of which SHAKE", shake)]:
        print(f"{label:24}", *(f"{count[k]:11,d}" for k in types))
    print("LUT4 counts precede packing and exclude dedicated carry logic.")


if __name__ == "__main__":
    report(Path(sys.argv[1]))

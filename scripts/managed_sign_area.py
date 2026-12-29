#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Attribute flattened ECP5 cells by retained name. No timing claims."""

import json
import sys
from collections import Counter
from pathlib import Path


def mapped_cells(modules, cells, prefix=""):
    for name, cell in cells.items():
        kind = cell["type"]
        # Masked Keccak preserves hierarchy even after synth_ecp5.
        if kind in modules and kind.startswith(("$paramod", "keccak_")):
            yield from mapped_cells(modules, modules[kind]["cells"], prefix + name + ".")
        else:
            yield prefix + name, kind


def report(path):
    modules = json.loads(path.read_bytes())["modules"]
    if "quarc_top" in modules:
        cells = modules["quarc_top"]["cells"]
        blocks = {"u_bus.signing_service.random_source.": "Signing random",
                  "u_bus.signing_service.service.random_source.": "Signing random",
                  "u_bus.signing_service.": "Other signing logic",
                  "u_bus.private_random.": "KEM random",
                  "u_bus.u_kem.": "Private KEM", "u_ibex.": "Ibex", "": "Other"}
    else:
        cells = modules["quarc_managed_sign"]["cells"]
        blocks = {"signer.slot.": "Key generation", "signer.": "Signing",
                  "verifier.": "Verification", "random_source.": "Conditioner and DRBG",
                  "shared_engine.": "Shared SHAKE", "": "Other"}
    counts = {label: Counter() for label in blocks.values()}
    shake = Counter()
    total = Counter()
    for name, kind in mapped_cells(modules, cells):
        label = next(label for prefix, label in blocks.items() if name.startswith(prefix))
        counts[label][kind] += 1
        total[kind] += 1
        if ".xof." in name:
            shake[kind] += 1

    types = ("LUT4", "TRELLIS_FF", "DP16KD", "MULT18X18D")
    required = "Signing random" if "quarc_top" in modules else "Signing"
    if not all(total[k] for k in types) or not counts[required]["LUT4"]:
        raise ValueError("Expected an ECP5 mapped signing netlist")
    print("Estimated attribution by flattened cell name")
    print(f"{'Block':24}", *(f"{k:>11}" for k in types))
    for label, count in [*counts.items(), ("Total", total), ("Of which SHAKE", shake)]:
        print(f"{label:24}", *(f"{count[k]:11,d}" for k in types))
    print("LUT4 counts precede packing and exclude dedicated carry logic.")


if __name__ == "__main__":
    report(Path(sys.argv[1]))

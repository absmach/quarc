# SPDX-License-Identifier: Apache-2.0
"""Package the processor-independent APB core from reviewed inputs."""
import argparse

from package_ip import finish, git, package, read_sources

VERSION = "0.2.0-draft.1"
FILELIST = "rtl/crypto/quarc_crypto.f"
# This allowlist is also the CI boundary. The source list cannot silently
# acquire a CPU, a board wrapper, a firmware image or extra compiler flags.
RTL = """
rtl/ntt_pkg.sv rtl/prim_ram_1r1w.sv rtl/ntt_mulmod.sv rtl/ntt_core.sv
rtl/kem_ntt.sv rtl/mask_prng.sv rtl/keccak_masked.sv rtl/keystore.sv
rtl/kue.sv rtl/cbd_masked.sv rtl/range_masked.sv rtl/kem_sponge.sv
rtl/kem_engine.sv rtl/kem_private.sv rtl/crypto/quarc_crypto_mailbox.sv
rtl/crypto/quarc_crypto_watchdog.sv rtl/crypto/quarc_crypto.sv
""".split()
SUPPORT = """
LICENSE LICENSE-HARDWARE rtl/ntt_zetas.vh ip/crypto/core.mk
scripts/gen_mlkem_kat.py scripts/rot_ecp5.py tb/tb_quarc_crypto.sv
drivers/crypto/quarc_crypto.h drivers/crypto/quarc_crypto.c
""".split()


def collect():
    sources = {f: f for f in [FILELIST, *RTL, *SUPPORT]}
    sources.update({"README.md": "docs/crypto-core.md", "Makefile": "ip/crypto/core-package.mk"})
    data = read_sources(sources, set())
    if data[FILELIST].decode().splitlines() != ["+incdir+rtl", *RTL]:
        raise ValueError("Unexpected dependency in the CPU-independent Crypto file list")
    return finish(data, {
        "name": "quarc-crypto", "version": VERSION, "status": "evaluation",
        "base_commit": git("rev-parse", "HEAD"),
        "modified_inputs": bool(git("status", "--porcelain", "--untracked-files=all",
                                    "--", *sources.values(), "scripts/package_crypto_core.py",
                                    "scripts/package_ip.py")),
        "systemverilog_file_lists": {"quarc_crypto": FILELIST},
        "dependencies": {}, "clock": "clk_i", "target_hz": 25000000, "host": "APB4",
        "licenses": {"rtl": "CERN-OHL-P-2.0", "support": "Apache-2.0"},
    })


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true")
    package(f"quarc-crypto-{VERSION}", collect, parser.parse_args().test, ["test-crypto-core"])

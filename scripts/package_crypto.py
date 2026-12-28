# SPDX-License-Identifier: Apache-2.0
"""Package the Crypto reference SoC without bundling third-party RTL."""
import argparse

from package_ip import ROOT, finish, git, package, read_sources

VERSION = "0.1.0-draft.1"
FILELIST = "rtl/crypto/quarc_crypto_v1.f"
FILES = """
LICENSE LICENSE-HARDWARE ip/common/soc.mk ip/crypto/targets.mk
rtl/ibex_prims.sv rtl/ntt_zetas.vh
rtl/ntt_pkg.sv rtl/prim_ram_1r1w.sv rtl/ntt_mulmod.sv rtl/ntt_core.sv
rtl/ntt.sv rtl/kem_ntt.sv rtl/mask_prng.sv rtl/keccak_masked.sv rtl/sha3_masked.sv
rtl/keystore.sv rtl/kue.sv rtl/cbd_masked.sv rtl/range_masked.sv rtl/kem_sponge.sv
rtl/kem_engine.sv rtl/kem_private.sv rtl/policy_store.sv rtl/boot_guard.sv
rtl/rollback.sv rtl/lifecycle.sv rtl/kem_entropy.sv rtl/boot_rom.sv rtl/data_ram.sv
rtl/uart.sv rtl/timer.sv rtl/trng.sv rtl/noise_source.sv rtl/clock_gen.sv
rtl/crypto/quarc_sha256_block.sv rtl/crypto/quarc_hmac_drbg.sv rtl/crypto/quarc_random.sv
rtl/crypto/quarc_crypto_mailbox.sv rtl/crypto/quarc_crypto_service.sv
rtl/crypto/quarc_crypto_watchdog.sv rtl/bus.sv rtl/top.sv
fw/boot_crypto.S fw/pmp.h fw/link.ld fw/Makefile fw/boot.version
scripts/pack_boot.py scripts/gen_mlkem_kat.py scripts/kem_acvp.py
scripts/rot_ecp5.py scripts/check_sim.sh
tb/tb_crypto_soc.sv tb/tb_crypto_mailbox.sv tb/tb_kem_acvp.sv
drivers/crypto/quarc_crypto.h drivers/crypto/quarc_crypto.c tb/crypto_driver.cpp
tb/crypto_driver_soc.cpp tb/tb_crypto_driver_soc.sv
tb/tb_hmac_drbg.sv tb/tb_crypto_random.sv tb/tb_crypto_reseed.sv tb/vectors/hmac_drbg.mem scripts/crypto_random_vectors.py
formal/keccak_schedule.sby formal/keccak_schedule.sv
formal/kem_entropy.sby formal/kem_cleanup.sby formal/kem_cleanup.svh formal/kem_memories.sby
formal/kem_memories.sv formal/kem_scrub.sby formal/kem_scrub.svh
formal/kue_scrub.sby formal/kue_scrub.svh formal/kue_paths.ys formal/kue_policy.sby
formal/crypto_service.sby formal/crypto_mailbox.sby formal/crypto_watchdog.sby
formal/boot_policy.sby formal/bus_decoder.sby formal/request.sby
formal/pmp_map.sby formal/pmp_map.sv
formal/pmp_lock.sby formal/pmp_lock.sv formal/pmp_policy.svh formal/pmp_setup.mem scripts/check_pmp_boot.py
docs/crypto-random.md docs/crypto-mailbox.md docs/key-slots.md docs/policy-store.md
""".split()


def collect():
    sources = {f: f for f in [*FILES, FILELIST]}
    sources.update({"README.md": "ip/crypto/README.md", "Makefile": "ip/crypto/Makefile"})
    data = read_sources(sources, {"docs/boot.md", "docs/rot.md"})
    lines = data[FILELIST].decode().splitlines()
    rtl = [f for f in FILES if f.startswith("rtl/") and f.endswith(".sv") and f != "rtl/ibex_prims.sv"]
    if lines[:2] != ["+define+QUARC_CRYPTO", "+incdir+rtl"] or sorted(lines[2:]) != sorted(rtl):
        raise ValueError("Crypto RTL list and reviewed package inputs disagree")
    revision = git("rev-parse", "HEAD:ibex")
    data["IBEX_REVISION"] = (revision + "\n").encode()
    return finish(data, {
        "name": "quarc-crypto", "version": VERSION, "status": "evaluation",
        "base_commit": git("rev-parse", "HEAD"),
        "modified_inputs": bool(git("status", "--porcelain", "--untracked-files=all",
                                    "--", *sources.values(), "scripts/package_crypto.py",
                                    "scripts/package_ip.py", "ibex")),
        "systemverilog_file_lists": {"quarc_top": FILELIST},
        "dependencies": {"ibex": {"url": "https://github.com/lowRISC/ibex", "commit": revision}},
        "clock": "clk_25mhz", "target_hz": 25000000,
        "firmware": "fw/boot_crypto.S", "host": "APB4",
        "licenses": {"rtl": "CERN-OHL-P-2.0", "support": "Apache-2.0"},
    })


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true")
    args = parser.parse_args()
    package(f"quarc-crypto-{VERSION}", collect, args.test,
            ["check-crypto", "lint-crypto", f"IBEX_DIR={ROOT / 'ibex'}"])

# SPDX-License-Identifier: Apache-2.0
"""Build a standalone evaluation archive for the authenticated Crypto channel."""
import argparse
import re

from package_ip import ROOT, finish, git, package, read_sources

VERSION = "0.1.0-draft.1"
FILELIST = "rtl/crypto/quarc_channel_service.f"
SUPPORT = """
LICENSE LICENSE-HARDWARE ip/common/soc.mk ip/channel/targets.mk
rtl/ntt_zetas.vh rtl/crypto/mldsa_zetas.mem
scripts/check_sim.sh scripts/channel_peer.py scripts/crypto_random_vectors.py
scripts/gen_mlkem_kat.py scripts/rot_ecp5.py scripts/placement_path.py
tb/tb_channel.sv tb/vectors/channel.mem docs/channel.md
drivers/crypto/quarc_channel.py tb/channel_host.py tb/test_channel_host.py
formal/channel.sby formal/channel_kem.sby formal/channel_sign.sby
formal/handshake.sby formal/x25519.sby formal/session.sby
formal/session_packets.sby formal/gcm.sby formal/gcm_packets.sby
""".split()


def collect():
    # The reviewed compiler list is the RTL allowlist. Reject other directives,
    # absolute paths, parent traversal, duplicate files and unexpected extensions.
    lines = (ROOT / FILELIST).read_text().splitlines()
    rtl = lines[3:]
    if (lines[:3] != ["+define+QUARC_CHANNEL_SHARED", "+define+QUARC_SIGN_LANE_XOF",
                      "+incdir+rtl"] or not rtl or len(set(rtl)) != len(rtl)
            or any(not re.fullmatch(r"rtl/(crypto/)?[a-zA-Z0-9_]+[.]s?v", f) for f in rtl)):
        raise ValueError("Invalid channel RTL list")
    sources = {f: f for f in [FILELIST, *rtl, *SUPPORT]}
    sources.update({"README.md": "ip/channel/README.md", "Makefile": "ip/channel/Makefile"})
    data = read_sources(sources, {"docs/" + f + ".md" for f in (
        "crypto-random", "handshake", "managed-sign", "session-packets", "session", "x25519")})
    return finish(data, {
        "name": "quarc-channel", "version": VERSION, "status": "evaluation",
        "base_commit": git("rev-parse", "HEAD"),
        "modified_inputs": bool(git("status", "--porcelain", "--untracked-files=all",
                                    "--", *sources.values(), "scripts/package_channel.py",
                                    "scripts/package_ip.py")),
        "systemverilog_file_lists": {"quarc_channel_service": FILELIST},
        "profile": "QuarcH02", "clock": "clk", "target_hz": 25000000,
        "licenses": {"rtl": "CERN-OHL-P-2.0", "support": "Apache-2.0"},
    })


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true")
    args = parser.parse_args()
    package(f"quarc-channel-{VERSION}", collect, args.test,
            ["lint-channel-service", "prove-channel-service", "check-channel-host", "check-channel-peer"])

# SPDX-License-Identifier: Apache-2.0
"""Build a deterministic, explicitly scoped Quarc RoT evaluation archive."""
import argparse

from package_ip import finish, git, package, read_sources

VERSION = "0.1.0-draft.1"
NAME = f"quarc-rot-{VERSION}"
LISTS = {
    "quarc_rot_v1": "rtl/rot/quarc_rot_v1.f",
    "quarc_rot_storage": "rtl/rot/quarc_rot_storage.f",
}
# No directory scans. New design files and fixtures require explicit review.
FILES = """
LICENSE LICENSE-HARDWARE
rtl/policy_store.sv rtl/lifecycle.sv rtl/rollback.sv rtl/rot/quarc_rot_v1.sv
rtl/rot/quarc_rot_anchors.sv rtl/rot/quarc_rot_provision.sv
rtl/rot/quarc_rot_retire.sv rtl/rot/quarc_rot_storage.sv
tb/tb_quarc_rot.sv tb/vectors/rot-handoff.csv tb/tb_rot_anchors.sv
tb/tb_rot_provision.sv tb/tb_rot_retire.sv tb/tb_rot_storage.sv
tb/synth/rot_extended.sv scripts/rot_ecp5.py
formal/rot.sby formal/rot_storage.sby formal/rot_anchors.sby
formal/rot_provision.sby formal/rot_retire.sby formal/policy_store.sby
formal/policy_store_proof.sv formal/lifecycle_fsm.sby formal/rollback.sby
docs/rot.md docs/rot-storage.md docs/rot-anchors.md docs/rot-handoff.md
docs/rot-provision.md docs/rot-retire.md docs/rot-ecp5.md docs/rot-design-record.md
docs/policy-store.md docs/ip-decisions.md
""".split()
EXCLUDED_LINKS = {"docs/ip-family.md", "docs/rot-rom.md", "docs/boot.md",
                  "rtl/boot_guard.sv", "fw/pmp.h"}


def collect():
    sources = {f: f for f in [*FILES, *LISTS.values()]}
    sources.update({"README.md": "ip/rot/README.md", "Makefile": "ip/rot/Makefile"})
    data = read_sources(sources, EXCLUDED_LINKS)
    rtl = [f for path in LISTS.values() for f in data[path].decode().splitlines()]
    if sorted(rtl) != sorted(f for f in FILES if f.startswith("rtl/")):
        raise ValueError("RTL manifests and package allowlist disagree")
    manifest = {
        "name": "quarc-rot", "version": VERSION, "status": "evaluation",
        "base_commit": git("rev-parse", "HEAD"),
        "modified_inputs": bool(git("status", "--porcelain", "--untracked-files=all",
                                    "--", *sources.values(), "scripts/package_rot.py", "scripts/package_ip.py")),
        "systemverilog_file_lists": LISTS,
        "clock": "clk_i", "active_low_resets": ["cold_ni", "rst_ni"],
        "licenses": {"rtl": "CERN-OHL-P-2.0", "support": "Apache-2.0"},
    }
    return finish(data, manifest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true")
    args = parser.parse_args()
    package(NAME, collect, args.test, ["check-rot"])


if __name__ == "__main__":
    main()

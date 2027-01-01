# SPDX-License-Identifier: Apache-2.0
"""Build a deterministic, explicitly scoped Quarc RoT evaluation archive."""
import argparse

from package_ip import finish, git, package, read_sources

VERSION = "0.1.0-draft.2"
NAME = f"quarc-rot-{VERSION}"
LISTS = {
    "quarc_rot_boot": "rtl/rot/quarc_rot_boot.f",
    "quarc_rot_nor": "rtl/rot/quarc_rot_nor.f",
    "quarc_rot_flash": "rtl/rot/quarc_rot_flash.f",
    "quarc_rot_supervisor": "rtl/rot/quarc_rot_supervisor.f",
    "quarc_rot_repair": "rtl/rot/quarc_rot_repair.f",
    "quarc_rot_fallback": "rtl/rot/quarc_rot_fallback.f",
    "quarc_rot_health": "rtl/rot/quarc_rot_health.f",
    "quarc_rot_managed": "rtl/rot/quarc_rot_managed.f",
    "quarc_rot_slots": "rtl/rot/quarc_rot_slots.f",
    "quarc_rot_image": "rtl/rot/quarc_rot_image.f",
    "quarc_rot_recovery": "rtl/rot/quarc_rot_recovery.f",
    "quarc_policy_init": "rtl/rot/quarc_policy_init.f",
    "quarc_policy_otp": "rtl/rot/quarc_policy_otp.f",
    "quarc_policy_counter": "rtl/rot/quarc_policy_counter.f",
    "quarc_policy_fram": "rtl/rot/quarc_policy_fram.f",
    "quarc_policy_media": "rtl/rot/quarc_policy_media.f",
    "quarc_policy_nvm": "rtl/rot/quarc_policy_nvm.f",
    "quarc_rot_v1": "rtl/rot/quarc_rot_v1.f",
    "quarc_rot_maintenance": "rtl/rot/quarc_rot_maintenance.f",
    "quarc_rot_storage": "rtl/rot/quarc_rot_storage.f",
}
# No directory scans. New design files and fixtures require explicit review.
FILES = """
LICENSE LICENSE-HARDWARE
rtl/rot/quarc_rot_boot.sv tb/tb_rot_combined.sv docs/rot-combined.md
rtl/rot/quarc_rot_nor.sv rtl/rot/quarc_rot_spi_nor.sv rtl/rot/quarc_rot_nor_storage.sv
formal/rot_nor.sby formal/rot_nor_storage.sby formal/rot_spi_nor.sby tb/rot_nor_device.sv tb/tb_rot_nor.sv docs/rot-nor.md
rtl/rot/quarc_rot_flash.sv formal/rot_flash.sby tb/tb_rot_platform.sv docs/rot-platform.md
rtl/rot/quarc_rot_supervisor.sv formal/rot_supervisor.sby
rtl/rot/quarc_rot_repair.sv formal/rot_repair.sby tb/tb_rot_repair.sv docs/rot-repair.md
rtl/rot/quarc_rot_fallback.sv formal/rot_fallback.sby tb/tb_rot_fallback.sv tb/tb_rot_powercut.sv docs/rot-fallback.md
rtl/rot/quarc_rot_health.sv formal/rot_health.sby tb/tb_rot_health.sv docs/rot-health.md
rtl/rot/quarc_rot_managed.sv formal/rot_managed.sby tb/tb_rot_managed.sv docs/rot-managed.md
rtl/rot/quarc_rot_slots.sv formal/rot_slots.sby tb/tb_rot_slots.sv docs/rot-slots.md
rtl/rot/quarc_rot_image.sv formal/rot_image.sby tb/tb_rot_image.sv docs/rot-image.md
rtl/rot/quarc_rot_recovery.sv formal/rot_recovery.sby docs/rot-recovery.md
rtl/rot/quarc_policy_init.sv tb/tb_policy_init.sv formal/policy_init.sby
rtl/rot/quarc_policy_otp.sv formal/policy_otp.sby tb/tb_policy_otp.sv
rtl/rot/quarc_policy_counter.sv formal/policy_counter.sby docs/policy-counter.md
rtl/rot/quarc_policy_fram.sv tb/tb_policy_fram.sv tb/policy_fram_device.svh formal/policy_fram.sby docs/policy-fram.md
rtl/rot/quarc_policy_media.sv tb/tb_policy_media.sv formal/policy_media.sby
rtl/rot/quarc_policy_nvm.sv tb/tb_policy_nvm.sv formal/policy_nvm.sby
rtl/policy_store.sv rtl/lifecycle.sv rtl/rollback.sv rtl/rot/quarc_rot_v1.sv
rtl/rot/quarc_rot_anchors.sv rtl/rot/quarc_rot_provision.sv
rtl/rot/quarc_rot_retire.sv rtl/rot/quarc_rot_storage.sv
rtl/rot/quarc_rot_freeze.sv rtl/rot/quarc_rot_maintenance.sv formal/rot_maintenance.sby formal/rot_freeze.sby tb/tb_rot_maintenance.sv
tb/tb_quarc_rot.sv tb/vectors/rot-handoff.csv tb/tb_rot_anchors.sv
tb/tb_rot_provision.sv tb/tb_rot_retire.sv tb/tb_rot_storage.sv
tb/synth/rot_extended.sv scripts/rot_ecp5.py
formal/rot.sby formal/rot_storage.sby formal/rot_anchors.sby
formal/rot_provision.sby formal/rot_retire.sby formal/policy_store.sby
formal/policy_store_proof.sv formal/lifecycle_fsm.sby formal/rollback.sby
docs/rot.md docs/rot-storage.md docs/rot-anchors.md docs/rot-handoff.md
docs/rot-provision.md docs/rot-retire.md docs/rot-ecp5.md docs/rot-design-record.md
docs/policy-store.md docs/ip-decisions.md docs/policy-nvm.md
""".split()
EXCLUDED_LINKS = {"docs/ip-family.md", "docs/rot-rom.md", "docs/rot-managed-asic.md", "docs/boot.md",
                  "docs/crypto-core.md", "docs/crypto-package.md", "rtl/boot_guard.sv", "fw/pmp.h"}


def collect():
    sources = {f: f for f in [*FILES, *LISTS.values()]}
    sources.update({"README.md": "ip/rot/README.md", "Makefile": "ip/rot/Makefile"})
    data = read_sources(sources, EXCLUDED_LINKS)
    lists = {name: data[path].decode().splitlines() for name, path in LISTS.items()}
    counter = lists.pop("quarc_policy_counter")
    if counter != lists["quarc_policy_media"] + lists["quarc_policy_fram"] + ["rtl/rot/quarc_policy_counter.sv"]:
        raise ValueError("Counter configuration has inconsistent dependencies")
    managed = lists.pop("quarc_rot_managed")
    expected = (lists["quarc_rot_v1"] + lists["quarc_policy_init"]
                + lists["quarc_policy_nvm"] + ["rtl/rot/quarc_rot_managed.sv"])
    if managed != expected:
        raise ValueError("Managed configuration has inconsistent dependencies")
    boot = lists.pop("quarc_rot_boot")
    expected_boot = (managed + lists["quarc_rot_flash"] + lists["quarc_rot_nor"]
                     + lists["quarc_rot_slots"] + lists["quarc_rot_image"]
                     + ["rtl/rot/quarc_rot_boot.sv"])
    if boot != expected_boot:
        raise ValueError("Combined boot configuration has inconsistent dependencies")
    rtl = [f for files in lists.values() for f in files] + [managed[-1], boot[-1], counter[-1]]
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

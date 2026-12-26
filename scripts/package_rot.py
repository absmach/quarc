# SPDX-License-Identifier: Apache-2.0
"""Build a deterministic, explicitly scoped Quarc RoT evaluation archive."""
import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path
import posixpath
import re
import subprocess
import tarfile
import tempfile

VERSION = "0.1.0-draft.1"
NAME = f"quarc-rot-{VERSION}"
ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "dist"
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


def digest(data):
    return hashlib.sha256(data).hexdigest()


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def collect():
    sources = {f: f for f in [*FILES, *LISTS.values()]}
    sources.update({"README.md": "ip/rot/README.md", "Makefile": "ip/rot/Makefile"})
    data = {}
    for dest, src in sources.items():
        path = ROOT / src
        if path.resolve() != path or not path.is_file():
            raise ValueError(f"Expected regular file without symbolic links: {src}")
        data[dest] = path.read_bytes()

    # Make repository-only references plain text. Reject new dangling links.
    for name in data:
        if not name.endswith(".md"):
            continue

        def link(match):
            target = posixpath.normpath(posixpath.join(posixpath.dirname(name),
                                                       match[2].split("#")[0]))
            if target in EXCLUDED_LINKS:
                return match[1] + " (full repository)"
            if target not in data:
                raise ValueError(f"Unresolved link in {name}: {target}")
            return match[0]

        data[name] = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", link, data[name].decode()).encode()

    rtl = [f for path in LISTS.values() for f in data[path].decode().splitlines()]
    if sorted(rtl) != sorted(f for f in FILES if f.startswith("rtl/")):
        raise ValueError("RTL manifests and package allowlist disagree")
    manifest = {
        "name": "quarc-rot", "version": VERSION, "status": "evaluation",
        "base_commit": git("rev-parse", "HEAD"),
        "modified_inputs": bool(git("status", "--porcelain", "--untracked-files=all",
                                    "--", *sources.values(), "scripts/package_rot.py")),
        "systemverilog_file_lists": LISTS,
        "clock": "clk_i", "active_low_resets": ["cold_ni", "rst_ni"],
        "licenses": {"rtl": "CERN-OHL-P-2.0", "support": "Apache-2.0"},
    }
    data["manifest.json"] = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode()
    data["SHA256SUMS"] = "".join(f"{digest(data[f])}  {f}\n" for f in sorted(data)).encode()
    return data


def archive(data):
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            for name, content in sorted(data.items()):
                entry = tarfile.TarInfo(f"{NAME}/{name}")
                entry.size = len(content)
                tar.addfile(entry, io.BytesIO(content))
    return buf.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true")
    args = parser.parse_args()
    data = collect()
    payload = archive(data)
    filename = NAME + ".tar.gz"
    checksum = f"{digest(payload)}  {filename}\n"
    if args.test:
        if archive(collect()) != payload:
            raise ValueError("Archive rebuild differs")
        with tempfile.TemporaryDirectory() as tmp:
            with tarfile.open(fileobj=io.BytesIO(payload)) as tar:
                tar.extractall(tmp, filter="data")
            root = Path(tmp) / NAME
            subprocess.run(["sha256sum", "--quiet", "-c", "SHA256SUMS"], cwd=root, check=True)
            subprocess.run(["make", "-j1", "check-rot"], cwd=root, check=True)
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / filename).write_bytes(payload)
    (OUT / (filename + ".sha256")).write_text(checksum)
    print(checksum, end="")


if __name__ == "__main__":
    main()

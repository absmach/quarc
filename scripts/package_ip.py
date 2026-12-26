# SPDX-License-Identifier: Apache-2.0
"""Build deterministic Quarc evaluation archives from explicit input lists."""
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

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "dist"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def read_sources(sources, excluded_links):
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
            if match[2].startswith("https://"):
                return match[0]
            target = posixpath.normpath(posixpath.join(posixpath.dirname(name),
                                                       match[2].split("#")[0]))
            if target in excluded_links:
                return match[1] + " (full repository)"
            if target not in data:
                raise ValueError(f"Unresolved link in {name}: {target}")
            return match[0]

        data[name] = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", link, data[name].decode()).encode()

    return data


def finish(data, manifest):
    data["manifest.json"] = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode()
    data["SHA256SUMS"] = "".join(f"{digest(data[f])}  {f}\n" for f in sorted(data)).encode()
    return data


def archive(data, profile):
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            for name, content in sorted(data.items()):
                entry = tarfile.TarInfo(f"{profile}/{name}")
                entry.size = len(content)
                tar.addfile(entry, io.BytesIO(content))
    return buf.getvalue()


def package(name, collect, test, checks):
    data = collect()
    payload = archive(data, name)
    filename = name + ".tar.gz"
    checksum = f"{digest(payload)}  {filename}\n"
    if test:
        if archive(collect(), name) != payload:
            raise ValueError("Archive rebuild differs")
        with tempfile.TemporaryDirectory() as tmp:
            with tarfile.open(fileobj=io.BytesIO(payload)) as tar:
                tar.extractall(tmp, filter="data")
            root = Path(tmp) / name
            subprocess.run(["sha256sum", "--quiet", "-c", "SHA256SUMS"], cwd=root, check=True)
            subprocess.run(["make", "-j1", *checks], cwd=root, check=True)
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / filename).write_bytes(payload)
    (OUT / (filename + ".sha256")).write_text(checksum)
    print(checksum, end="")

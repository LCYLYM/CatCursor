#!/usr/bin/env python3
"""Package tracked source tree using strict git allowlist; no third-party modules.

Run from any directory: python3 Tools/package_source.py [output.zip]
Only git-tracked files are included, with normalized timestamps and permissions
so untracked logs, backups, caches, or machine metadata cannot leak.
"""
from __future__ import annotations

import hashlib
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = os.environ.get("CC_VERSION", "2.1.0")
FIXED_TIME = (2026, 1, 1, 0, 0, 0)
FORBIDDEN_NAMES = {".DS_Store", "SHA256SUMS.txt"}
FORBIDDEN_PARTS = {".git", "build", "dist", "__pycache__", ".pytest_cache", "xcuserdata", "DerivedData"}


def tracked_source_files() -> list[Path]:
    raw = subprocess.check_output(["git", "-C", str(ROOT), "ls-files", "-z"])
    rels = [entry.decode("utf-8") for entry in raw.split(b"\0") if entry]
    result: list[Path] = []
    seen: set[str] = set()
    root_real = ROOT.resolve()
    for rel in sorted(rels):
        if rel in seen:
            raise RuntimeError(f"Duplicate path in source package: {rel}")
        seen.add(rel)
        p = ROOT / rel
        if any(part in FORBIDDEN_PARTS for part in Path(rel).parts):
            raise RuntimeError(f"Forbidden path tracked in git: {rel}")
        if p.name in FORBIDDEN_NAMES or p.name.startswith("._") or p.suffix == ".pyc":
            raise RuntimeError(f"Forbidden artifact tracked in git: {rel}")
        if p.is_symlink():
            raise RuntimeError(f"Refusing symlink in source package: {rel}")
        if not p.is_file():
            continue
        if not p.resolve().is_relative_to(root_real):
            raise RuntimeError(f"Path escapes repository root: {rel}")
        result.append(p)
    return result


def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def add_normalized(archive: zipfile.ZipFile, arcname: str, data: bytes, executable: bool) -> None:
    info = zipfile.ZipInfo(arcname, date_time=FIXED_TIME)
    info.compress_type = zipfile.ZIP_DEFLATED
    mode = 0o755 if executable else 0o644
    info.external_attr = (stat.S_IFREG | mode) << 16
    archive.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)


def main() -> int:
    if len(sys.argv) > 2:
        print("Usage: python3 Tools/package_source.py [output.zip]", file=sys.stderr)
        return 2
    output = Path(sys.argv[1]).expanduser().resolve() if len(sys.argv) == 2 else ROOT.parent / f"CatCursor-{VERSION}-source.zip"
    if output == ROOT or ROOT in output.parents:
        raise ValueError("Put the output ZIP outside the source tree to avoid recursive inclusion.")
    output.parent.mkdir(parents=True, exist_ok=True)
    paths = tracked_source_files()
    sums_text = "".join(f"{digest(p)}  {p.relative_to(ROOT).as_posix()}\n" for p in paths)
    fd, temporary = tempfile.mkstemp(prefix=output.stem + ".", suffix=".tmp", dir=output.parent)
    os.close(fd)
    try:
        with zipfile.ZipFile(temporary, "w") as archive:
            for path in paths:
                rel = path.relative_to(ROOT).as_posix()
                is_exec = bool(path.stat().st_mode & 0o111)
                add_normalized(archive, f"CatCursor-{VERSION}/{rel}", path.read_bytes(), is_exec)
            add_normalized(archive, f"CatCursor-{VERSION}/SHA256SUMS.txt", sums_text.encode("utf-8"), False)
        with zipfile.ZipFile(temporary) as archive:
            bad = archive.testzip()
            if bad:
                raise RuntimeError(f"ZIP integrity failed: {bad}")
        os.replace(temporary, output)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    checksum = digest(output)
    output.with_suffix(output.suffix + ".sha256").write_text(f"{checksum}  {output.name}\n", encoding="utf-8")
    print(f"Packaged {len(paths) + 1} files, {output.stat().st_size:,} bytes")
    print(f"ZIP: {output}")
    print(f"SHA-256: {checksum}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile, subprocess.CalledProcessError) as exc:
        print(f"Packaging failed: {exc}", file=sys.stderr)
        raise SystemExit(1)

#!/usr/bin/env python3
"""Package the complete source tree without build products; no third-party modules.

Run from any directory: python3 Tools/package_source.py [output.zip]
SHA256SUMS.txt is regenerated for the files actually included in the archive.
"""
from __future__ import annotations

import hashlib
import os
from pathlib import Path
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
EXCLUDED_DIRS = {"build", "dist", "__pycache__", ".git", ".pytest_cache"}
EXCLUDED_NAMES = {".DS_Store", "SHA256SUMS.txt"}


def source_files() -> list[Path]:
    result: list[Path] = []
    for path in ROOT.rglob("*"):
        rel = path.relative_to(ROOT)
        if any(part in EXCLUDED_DIRS for part in rel.parts):
            continue
        if path.is_symlink():
            raise RuntimeError(f"Refusing symlink in source package: {rel}")
        if not path.is_file() or path.name in EXCLUDED_NAMES or path.suffix == ".pyc":
            continue
        result.append(path)
    return sorted(result, key=lambda p: p.relative_to(ROOT).as_posix())


def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    if len(sys.argv) > 2:
        print("Usage: python3 Tools/package_source.py [output.zip]", file=sys.stderr)
        return 2
    output = Path(sys.argv[1]).expanduser().resolve() if len(sys.argv) == 2 else ROOT.parent / "CatCursor-1.2.0-source.zip"
    if output == ROOT or ROOT in output.parents:
        raise ValueError("Put the output ZIP outside the source tree to avoid recursive inclusion.")
    output.parent.mkdir(parents=True, exist_ok=True)
    paths = source_files()
    sums = ROOT / "SHA256SUMS.txt"
    sums.write_text("".join(f"{digest(p)}  {p.relative_to(ROOT).as_posix()}\n" for p in paths), encoding="utf-8")
    paths.append(sums)
    fd, temporary = tempfile.mkstemp(prefix=output.stem + ".", suffix=".tmp", dir=output.parent)
    os.close(fd)
    try:
        with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            for path in paths:
                archive.write(path, f"{ROOT.name}/{path.relative_to(ROOT).as_posix()}")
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
    print(f"Packaged {len(paths)} files, {output.stat().st_size:,} bytes")
    print(f"ZIP: {output}")
    print(f"SHA-256: {checksum}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile) as exc:
        print(f"Packaging failed: {exc}", file=sys.stderr)
        raise SystemExit(1)

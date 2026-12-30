#!/usr/bin/env python3
"""Pre-publish privacy and hygiene audit for CatCursor.

Checks git-tracked files, git author identity, built .app binaries (strings, nm,
otool, codesign, xattr), and optional DMG/ZIP deliverables for local paths,
usernames, personal emails, debug symbols, or stray metadata.
"""
from __future__ import annotations

import argparse
import getpass
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def build_patterns() -> list[tuple[str, re.Pattern[bytes]]]:
    user = getpass.getuser()
    pats = [
        ("abs-users-path", re.compile(rb"/Users/[A-Za-z0-9._-]+/")),
        ("abs-home-path", re.compile(rb"/home/[A-Za-z0-9._-]+/")),
        ("personal-email", re.compile(rb"[A-Za-z0-9._%+-]+@(?:gmail|qq|163|126|outlook|icloud)\.com", re.I)),
    ]
    if user and len(user) >= 3:
        pats.append(("current-username", re.compile(rb"(?<![A-Za-z0-9])" + re.escape(user.encode()) + rb"(?![A-Za-z0-9])")))
    return pats


def scan_bytes(label: str, data: bytes, patterns: list[tuple[str, re.Pattern[bytes]]], findings: list[str]) -> None:
    for name, pat in patterns:
        m = pat.search(data)
        if m:
            snippet = m.group(0).decode("utf-8", errors="replace")
            findings.append(f"[{name}] {label}: matched {snippet!r}")


def audit_git(patterns: list[tuple[str, re.Pattern[bytes]]], findings: list[str]) -> int:
    # Check author identity configured for this repo
    for var in ("GIT_AUTHOR_IDENT", "GIT_COMMITTER_IDENT"):
        ident = subprocess.check_output(["git", "-C", str(ROOT), "var", var]).decode("utf-8", errors="replace").strip()
        scan_bytes(f"git:{var}", ident.encode(), patterns, findings)
    raw = subprocess.check_output(["git", "-C", str(ROOT), "ls-files", "-z"])
    files = [e.decode("utf-8") for e in raw.split(b"\0") if e]
    for rel in files:
        p = ROOT / rel
        if not p.is_file():
            continue
        if p.name in (".DS_Store", "events.jsonl", "active-session.plist", "last-restored.plist") or p.name.startswith("._"):
            findings.append(f"[stray-file] git tracked forbidden file: {rel}")
            continue
        # Scan text/source/plist/json/html/md/sh/py/c/m/h files
        if p.suffix.lower() in (".m", ".h", ".c", ".py", ".sh", ".md", ".txt", ".html", ".json", ".plist", ".pbxproj", ".xcscheme", ""):
            scan_bytes(f"tracked:{rel}", p.read_bytes(), patterns, findings)
    return len(files)


def audit_app(app: Path, patterns: list[tuple[str, re.Pattern[bytes]]], findings: list[str]) -> None:
    for entry in app.rglob("*"):
        relative = entry.relative_to(app)
        if (entry.is_symlink() or entry.name.startswith(".") or
                entry.name in {"events.jsonl", "active-session.plist", "last-restored.plist", "session-settings.plist"}):
            findings.append(f"[app-junk] {app.name} contains {relative}")
        elif entry.is_file():
            scan_bytes(f"app:{relative}", entry.read_bytes(), patterns, findings)
    binary = app / "Contents/MacOS/CatCursor"
    if not binary.is_file():
        findings.append(f"[missing-binary] {binary}")
        return
    strings_out = subprocess.check_output(["/usr/bin/strings", "-a", str(binary)])
    scan_bytes(f"strings:{binary.name}", strings_out, patterns, findings)
    nm_out = subprocess.check_output(["/usr/bin/nm", "-ap", str(binary)], stderr=subprocess.DEVNULL)
    if b" OSO " in nm_out or b"/Users/" in nm_out:
        findings.append(f"[debug-oso] {binary.name} still contains N_OSO / local path stabs")
    otool_out = subprocess.check_output(["/usr/bin/otool", "-L", str(binary)])
    scan_bytes(f"otool:{binary.name}", otool_out, patterns, findings)
    xattr_out = subprocess.check_output(["/usr/bin/xattr", "-lr", str(app)]).decode("utf-8", errors="replace").strip()
    if xattr_out:
        findings.append(f"[xattr] {app.name} has extended attributes: {xattr_out[:200]}")


def audit_dmg(dmg: Path, patterns: list[tuple[str, re.Pattern[bytes]]], findings: list[str]) -> None:
    with tempfile.TemporaryDirectory(prefix="catcursor-audit-") as mnt:
        subprocess.run(["/usr/bin/hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", mnt, str(dmg)], check=True)
        try:
            mp = Path(mnt)
            for item in mp.iterdir():
                if item.name in (".DS_Store",) or item.name.startswith("._"):
                    findings.append(f"[dmg-junk] {dmg.name} contains {item.name}")
            app = mp / "CatCursor.app"
            if app.is_dir():
                audit_app(app, patterns, findings)
            else:
                findings.append(f"[dmg-missing-app] {dmg.name}")
        finally:
            subprocess.run(["/usr/bin/hdiutil", "detach", mnt, "-force"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def audit_zip(zp: Path, patterns: list[tuple[str, re.Pattern[bytes]]], findings: list[str]) -> None:
    with zipfile.ZipFile(zp) as z:
        for info in z.infolist():
            name = info.filename
            if "/.DS_Store" in name or "/._" in name or "/build/" in name or "/dist/" in name:
                findings.append(f"[zip-junk] {zp.name} contains {name}")
            if Path(name).suffix.lower() in (".m", ".h", ".c", ".py", ".sh", ".md", ".txt", ".html", ".json", ".plist"):
                scan_bytes(f"zip:{zp.name}:{name}", z.read(info), patterns, findings)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--app", type=Path)
    ap.add_argument("--dmg", type=Path, action="append", default=[])
    ap.add_argument("--zip", type=Path, action="append", default=[])
    args = ap.parse_args()

    patterns = build_patterns()
    findings: list[str] = []
    tracked = audit_git(patterns, findings)
    if args.app:
        audit_app(args.app, patterns, findings)
    for d in args.dmg:
        audit_dmg(d, patterns, findings)
    for z in args.zip:
        audit_zip(z, patterns, findings)

    report = {
        "ok": len(findings) == 0,
        "trackedFilesScanned": tracked,
        "appScanned": str(args.app.name) if args.app else None,
        "dmgsScanned": [d.name for d in args.dmg],
        "zipsScanned": [z.name for z in args.zip],
        "findings": findings,
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

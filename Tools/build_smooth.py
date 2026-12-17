"""Motion-aware crisp 24-frame sampling for smooth native playback.

Compresses long static idle runs (e.g. 58-70 identical frames in Normal/Diagonal)
so native 24-frame cursors devote frame budget to real cat motion without ghosting.
"""
from __future__ import annotations
import hashlib
import json
from pathlib import Path
from PIL import Image

MAX_IDLE_RUN = 3
MIN_SPF = 0.055
MAX_SPF = 0.125


def motion_aware_indices(frames: list[Image.Image], target: int) -> tuple[list[int], int]:
    """Return monotonically non-decreasing source frame indices of length `target`
    and the compressed cycle length (in original 30 fps frames)."""
    n = len(frames)
    if n <= target:
        return list(range(n)), n
    raw = [f.tobytes() for f in frames]
    compressed: list[int] = []
    run = 0
    prev = None
    for idx, payload in enumerate(raw):
        if payload == prev:
            run += 1
        else:
            prev = payload
            run = 1
        if run <= MAX_IDLE_RUN:
            compressed.append(idx)
    if len(compressed) < target:
        # Gently widen idle allowance until we have at least `target` distinct slots.
        cap = MAX_IDLE_RUN + 1
        while len(compressed) < target and cap <= n:
            compressed = []
            run = 0
            prev = None
            for idx, payload in enumerate(raw):
                if payload == prev:
                    run += 1
                else:
                    prev = payload
                    run = 1
                if run <= cap:
                    compressed.append(idx)
            cap += 1
    m = len(compressed)
    indices = [compressed[int(i * m / target)] for i in range(target)]
    indices[0] = 0
    return indices, m


def main() -> None:
    root = Path(__file__).resolve().parents[1] / "Resources/Theme"
    manifest_path = root / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    for role in manifest["roles"]:
        full = role["variants"]["full"]
        count = full["frames"]
        target = min(24, count)
        orig_sheet = Image.open(root / role["originalSheet"]["file"]).convert("RGBA")
        sw, sh = role["sourceWidth"], role["sourceHeight"]
        orig_frames = [orig_sheet.crop((0, i * sh, sw, (i + 1) * sh)) for i in range(count)]
        indices, compressed_len = motion_aware_indices(orig_frames, target)
        if target <= 1:
            spf = 1.0 / 30.0
        else:
            # Preserve natural cadence of compressed motion, bounded to lively 8-18 fps.
            natural_spf = (compressed_len * role["sourceFrameSeconds"]) / target
            spf = min(MAX_SPF, max(MIN_SPF, natural_spf))
        variant = dict(
            frames=target,
            secondsPerFrame=round(spf, 6),
            sourceFrameIndices=indices,
            method="motion-aware crisp keyframe sampling (idle-run cap 3, LANCZOS)",
            sheets={},
        )
        for size in ("24", "32", "48", "64", "96"):
            side = int(size)
            sheet = Image.new("RGBA", (side, side * target))
            for i, src_idx in enumerate(indices):
                im = orig_frames[src_idx].resize((side, side), Image.Resampling.LANCZOS)
                sheet.paste(im, (0, i * side))
            rel = f'smooth/{role["id"]}-{size}.png'
            dest = root / rel
            dest.parent.mkdir(exist_ok=True)
            sheet.save(dest, optimize=True)
            variant["sheets"][size] = dict(
                file=rel,
                sha256=hashlib.sha256(dest.read_bytes()).hexdigest(),
                width=side,
                height=side * target,
            )
        role["variants"]["smooth"] = variant
        uniq = len({orig_frames[i].tobytes() for i in indices})
        print(
            f'{role["id"]:12s}: {count:3d} -> {target:2d} frames ({uniq:2d} unique) @ {spf:.3f}s ({1/spf:.1f} fps)',
            flush=True,
        )
    manifest["appAssetVersion"] = "2.1.0"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("Generated crisp motion-aware smooth variant for", len(manifest["roles"]), "roles.")


if __name__ == "__main__":
    main()

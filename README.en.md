<p align="center">
  <img src="Docs/media/cover.png" alt="CatCursor — Your favorite cat cursors, now on Mac." width="100%">
</p>

<p align="center">
  <b>A little cat for your Mac pointer.</b><br>
  happycatdogt's V1.7 animated cursors on macOS, powered by a system-cursor-layer 30 fps full-frame engine and a lightweight 24-frame mode.
</p>

<p align="center">
  <a href="https://github.com/LCYLYM/CatCursor/releases/latest"><b>Download</b></a> ·
  <a href="#choosing-a-mode">Modes</a> ·
  <a href="README.md">中文</a> ·
  <a href="https://b23.tv/9GbiRGo">Original artist: happycatdogt</a>
</p>

<p align="center">
  <img alt="Source 2.1.5" src="https://img.shields.io/badge/source-2.1.5-61733c?style=flat-square">
  <img alt="macOS" src="https://img.shields.io/badge/platform-macOS-34382e?style=flat-square">
  <a href="LICENSE-CODE.txt"><img alt="Code license MIT" src="https://img.shields.io/badge/code-MIT-61733c?style=flat-square"></a>
</p>

## Preview

<img src="Docs/media/everyday.gif" alt="Normal, Working, and Busy original cat cursor animations" width="720">

<img src="Docs/media/details.gif" alt="Text, Link, and Move animations on a dark surface" width="720">

CatCursor 2.1.5 brings [happycatdogt](https://b23.tv/9GbiRGo)'s **V1.7** cursor pack (17 roles, 1,128 original frames including the 206-frame normal cat and animated diagonal resize pointers, with updated hotspots) to macOS using a **system-cursor-layer 30 fps direct in-place engine**.

- **System Full-Frame 30 fps (default, formerly Full-Frame Skin)**: Removes the floating overlay window and `CGDisplayHideCursor` completely. Combines a 17-role atomic frame-0 anti-flicker base with live 30 fps in-place updates on the active system cursor slot, cross-process zero-flicker anti-reset protection, and a stationary anti-fight guard (automatically falling back to per-connection private frames for uncovered slots or custom web CSS cursors). Pointer movement is handled 100% natively by macOS `WindowServer`, delivering smooth 30 fps full-frame animation (206-frame normal cat) with zero flicker during high-speed text hovering, zero stutter during Skydive recording/dragging, and zero blind spots on Touch ID, Bluetooth, and Control Center dialogs. Full single-cat pinning is preserved.
- **Lightweight 24-Frame (formerly Stable Native)**: Registers 29 active system cursor slots once with motion-aware crisp 24-frame sampling and zero background frame switching.
- **Reversible by design**: 20-second confirmation trial, tri-state slot verification with atomic backup journal, independent `--guardian` crash recovery with zero residue, automatic Secure Input (password field) protection with deferred activation, UU Remote yielding, global restore shortcut (`⌃⌥⌘R`), and optional login autostart.

<img src="Docs/media/gallery.png" alt="All 17 cat cursor roles and frame counts" width="100%">

## Choosing a Mode

| Mode | Characteristics | Best For |
| :-- | :-- | :-- |
| **System Full-Frame (default)** | Runs directly on the macOS system cursor layer with zero overlay and zero hidden cursor; 17-role atomic frame-0 base + live 30 fps in-place active-slot streaming (all 1,128 frames, 206-frame normal cat) + single-cat pinning | Everyday full-fidelity 30 fps animation with zero flicker on text hover and zero lag under Skydive, Control Center, and Touch ID |
| **Lightweight 24-Frame** | One-shot system cursor registration (29 slots, motion-aware 24-frame optimization), zero background switching, display/wake self-healing | Minimalists who do not need 206-frame loops and want zero background frame ticks |

### What changed in 2.1.5: Control Center, Touch ID, and screenshots

Starting in **2.1.5**, System Full-Frame runs entirely on the macOS system cursor plane without a floating overlay window:

- **Control Center, Bluetooth, and menu bar**: Uses the exact same system cursor plane as the desktop, so moving into the menu bar, opening Control Center, picking a Bluetooth device, or dragging volume sliders needs zero mode switching and never flickers.
- **Touch ID and system permission prompts**: Because the system pointer is never hidden, protected security dialogs (`CoreAuthentication` / `SecurityAgent`) have zero cursor blind spots. When Secure Input (password fields) or a security layer reclaims the pointer, CatCursor backs off cleanly and resumes once you leave.
- **Screenshots and third-party screen recorders**: The checkbox next to the size slider ("Keep cat during system screenshots", off by default) automatically yields to the original system pointer whenever macOS's built-in screenshot tool (`screencaptureui`) opens, unless enabled. Because the system cursor plane shares macOS's standard cursor capture pipeline (`sharing=1`), whether third-party recorders (such as Skydive or OBS) capture the cat is controlled by each recorder's own "Show cursor" setting. Use one-click "Pause" in the menu bar whenever you need a guaranteed cursor-free recording.

### Shake mouse pointer to locate

Both modes operate on the system cursor layer, so macOS's built-in Accessibility feature ("System Settings → Accessibility → Display → Shake mouse pointer to locate") scales the pointer natively with accurate hotspots and zero extra CPU overhead.

### UU Remote and Skydive

- **UU Remote safety yielding**: Both modes detect when UU Remote's server holds a display wake assertion, immediately stopping frame switches, clearing private cursors, and atomically restoring the original system pointers (with a 5-second reconnect verification grace window; manual pause always takes precedence, and `⌃⌥⌘R` restores immediately). Detection relies on indirect signals and may miss some setups; use `⌃⌥⌘R` on the controlled Mac if the pointer is not visible remotely.
- **Skydive runs at full 30 fps without stutter**: 2.1.5 no longer withdraws the cat or drops frames during Skydive activity. Because pointer tracking is handled directly by `WindowServer`, dragging windows and playing full 206-frame 30 fps animations stay smooth whether Skydive is running or paused. If UU Remote is active at the same time, UU Remote yielding still takes priority and resumes cleanly once UU disconnects.

## Download

See the [2.1.5 release notes and SHA-256 checksums](https://github.com/LCYLYM/CatCursor/releases/tag/v2.1.5). If you are unsure which chip you have, choose Universal.

| Your Mac | Package | Minimum Build Target |
| :-- | :-- | :-- |
| Apple Silicon (M-series) | [Apple Silicon DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.5/CatCursor-2.1.5-AppleSilicon.dmg) | macOS 11.0 |
| Intel | [Intel DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.5/CatCursor-2.1.5-Intel.dmg) | macOS 10.15 |
| Both architectures | [Universal DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.5/CatCursor-2.1.5-Universal.dmg) | Per architecture |

**Verified on hardware: Apple Silicon / macOS 27.0.1 (System Full-Frame 30 fps direct in-place engine, zero-flicker text hover, Skydive recording/drag, Control Center/Touch ID, Lightweight 24-Frame, atomic rollback, and safety transactions).** Intel and older macOS releases remain unverified on physical hardware; see [Docs/TESTING.md](Docs/TESTING.md).

## Build & Verify from Source

Requires macOS and Apple Command Line Tools.

```sh
git clone https://github.com/LCYLYM/CatCursor.git
cd CatCursor
bash Scripts/build.sh
bash Scripts/test.sh
python3 Tools/package_variants.py
python3 Tools/privacy_audit.py --app dist/CatCursor.app
```

## Credits & License

**Original cursor artwork: [happycatdogt](https://b23.tv/9GbiRGo)**<br>
**macOS adaptation · 改装 by [生鱼安乐](https://github.com/LCYLYM)**

New program code is licensed under [MIT](LICENSE-CODE.txt). Cursor artwork, derived sheets, icons, and previews remain subject to the original creator's [notice](Originals/公主の话.txt) (free for learning and sharing with attribution; non-commercial). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

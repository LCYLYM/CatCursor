<p align="center">
  <img src="Docs/media/cover.png" alt="CatCursor — Your favorite cat cursors, now on Mac." width="100%">
</p>

<p align="center">
  <b>A little cat for your Mac pointer.</b><br>
  happycatdogt's V1.7 animated cursors on macOS, with native hardware cursor support and full-frame skin mode.
</p>

<p align="center">
  <a href="https://github.com/LCYLYM/CatCursor/releases/latest"><b>Download</b></a> ·
  <a href="#choosing-a-mode">Modes</a> ·
  <a href="README.md">中文</a> ·
  <a href="https://b23.tv/9GbiRGo">Original artist: happycatdogt</a>
</p>

<p align="center">
  <img alt="Source 2.1.4" src="https://img.shields.io/badge/source-2.1.4-61733c?style=flat-square">
  <img alt="macOS" src="https://img.shields.io/badge/platform-macOS-34382e?style=flat-square">
  <a href="LICENSE-CODE.txt"><img alt="Code license MIT" src="https://img.shields.io/badge/code-MIT-61733c?style=flat-square"></a>
</p>

## Preview

<img src="Docs/media/everyday.gif" alt="Normal, Working, and Busy original cat cursor animations" width="720">

<img src="Docs/media/details.gif" alt="Text, Link, and Move animations on a dark surface" width="720">

CatCursor 2.1 brings [happycatdogt](https://b23.tv/9GbiRGo)'s **V1.7** cursor pack (17 roles, 1,128 frames, animated diagonal resize pointers, and updated hotspots) to macOS.

- **Full-Frame Skin mode (default)**: Plays all 1,128 frames at full 30 fps and allows pinning any single cat desktop-wide, hardened with unconstrained edge tracking, Dock/app-switch cursor retention, automatic conflict yielding on secure input or screenshots, and one-click pause.
- **Stable Native mode**: Registers 29 active system cursor slots directly with macOS WindowServer without hiding the system pointer or drawing an overlay. Restores the original cursors when a UU Remote session is detected. Uses motion-aware crisp 24-frame sampling.
- **Reversible by design**: 20-second confirmation trial, atomic backup journal, independent crash-recovery guardian, global restore shortcut (`⌃⌥⌘R`), and optional login autostart.

<img src="Docs/media/gallery.png" alt="All 17 cat cursor roles and frame counts" width="100%">

## Choosing a Mode

| Mode | Characteristics | Best For |
| :-- | :-- | :-- |
| **Full-Frame Skin (default)** | Full 30 fps (all 1,128 frames), single-cat pinning, secure input handoff and screenshot visibility control | Full original animation fidelity or pinning a single favorite cat |
| **Stable Native** | Hardware cursor plane (29 slots), zero overlay, near-zero idle CPU, motion-aware 24-frame optimization, display/wake self-healing | Screenshot tools, multi-display dragging, avoiding overlays |

**Source version 2.1.1** checks that the old overlay has left the onscreen window list before enabling Stable Native. This fixes a stale second cat after a mode switch. Full-Frame checks less often at rest, and the preview timer stops when the panel is hidden.

Full-Frame retries ordering when macOS reports complete occlusion. If the cat remains covered, the system pointer takes over until the overlay is visible again. Protected dialogs may display the system arrow.

### Control Center and screenshots

Starting in **2.1.4**, Full-Frame hands the animation to macOS as the pointer enters the menu bar, before you open Control Center. The same cat, size and hotspot stay in use while you adjust sound or choose a Bluetooth device. The desktop overlay resumes once you leave the menu bar and close the panel.

The checkbox next to the size slider allows the cat to appear in screenshots. It is off by default and takes effect immediately in Full-Frame. In the menu bar, in Control Center and in Stable Native, the capture tool’s own pointer setting also affects visibility. Single-window captures can omit the overlay, and some tools ignore window sharing preferences. Pause CatCursor from the menu bar if the cat must stay out of the capture.

### Shake mouse pointer to locate

Starting in **2.1.3**, quickly moving the mouse or a finger on the trackpad back and forth temporarily enlarges the Full-Frame cat to three times its usual size. The click point stays in place. Dragging does not activate the effect. To turn it off, disable “Shake mouse pointer to locate” in System Settings → Accessibility → Display. Stable Native leaves this behavior to macOS.

### UU Remote and Skydive

Starting in **2.1.2**, both modes yield when UU Remote’s server holds a display wake assertion. Stable Native restores the original cursors. Full-Frame withdraws its overlay and releases its cursor hide. The menu bar shows the reason. Both desktop and mobile connections can trigger this behavior.

CatCursor waits at least five seconds and checks again before resuming confirmed settings. Manual pause stays in effect. Interrupted trials require a new activation. Restoring the system pointer cancels automatic resumption.

Full-Frame also yields for about three seconds after the last global mouse event attributed to Skydive. Both signals must clear before it resumes. Detection is indirect and can miss sessions. Use ⌃⌥⌘R on the controlled Mac to restore the system pointer.

## Download

See the [2.1.4 release notes and SHA-256 checksums](https://github.com/LCYLYM/CatCursor/releases/tag/v2.1.4). If you're unsure which chip you have, choose Universal.

| Your Mac | Package | Minimum Build Target |
| :-- | :-- | :-- |
| Apple Silicon (M-series) | [Apple Silicon DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.4/CatCursor-2.1.4-AppleSilicon.dmg) | macOS 11.0 |
| Intel | [Intel DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.4/CatCursor-2.1.4-Intel.dmg) | macOS 10.15 |
| Both architectures | [Universal DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.4/CatCursor-2.1.4-Universal.dmg) | Per architecture |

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

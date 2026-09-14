<p align="center">
  <img src="Docs/media/cover.png" alt="CatCursor — Your favorite cat cursors, now on Mac." width="100%">
</p>

<p align="center"><b>A little cat for your Mac pointer.</b><br>happycatdogt's animated cursors, adapted for macOS.</p>

<p align="center">
  <a href="https://github.com/LCYLYM/CatCursor/releases/latest"><b>Download</b></a> ·
  <a href="#get-started">Get started</a> ·
  <a href="README.md">简体中文</a> ·
  <a href="https://b23.tv/9GbiRGo">Original artist: happycatdogt</a>
</p>

## Meet your new pointer

<img src="Docs/media/everyday.gif" alt="Original normal, working and busy cursor animations" width="720">

<img src="Docs/media/details.gif" alt="Text, link and move cursors on a dark background" width="720">

<sub>Enlarged previews rendered from the original frames bundled with the app. These are artwork previews, not desktop recordings or pointer-latency demonstrations. GIF timing differs from in-app playback.</sub>

CatCursor brings [happycatdogt](https://b23.tv/9GbiRGo)'s “普通的鼠标指针 V1.5（修复版）” to macOS. The artwork already has Windows and Linux editions; this project adds the Mac application, pointer tracking, restoration and everyday controls.

- **17 cursor roles, 830 original frames.** Keep the full animation, or pin your favorite cursor across the desktop.
- **Try it, then keep it.** Confirm the trial to save your choice. Restore the system pointer whenever you want.
- **Continue after login.** Apply confirmed settings automatically and attempt recovery when an application or worker process exits unexpectedly.
- **Close the panel and carry on.** The menu bar brings it back. Restore or explicitly quit to stop automatic application.
- **A five-step tour.** Follow the real trial and confirmation buttons. The app interface and in-app tour are currently in Chinese.

<img src="Docs/media/gallery.png" alt="All 17 original cursor roles with frame counts" width="100%">

## Download

| Mac | Package | Deployment target |
| :-- | :-- | :-- |
| Apple Silicon, M series | [Apple Silicon DMG](https://github.com/LCYLYM/CatCursor/releases/download/v1.2.0/CatCursor-1.2.0-AppleSilicon.dmg) | macOS 11.0 |
| Intel | [Intel DMG](https://github.com/LCYLYM/CatCursor/releases/download/v1.2.0/CatCursor-1.2.0-Intel.dmg) | macOS 10.15 |
| Both architectures | [Universal DMG](https://github.com/LCYLYM/CatCursor/releases/download/v1.2.0/CatCursor-1.2.0-Universal.dmg) | As above, by architecture |

**Used on physical hardware: Apple Silicon / macOS 26.5.2.** Intel and older macOS releases have not been tested on hardware. Deployment targets are not compatibility guarantees. Full reboot/login, sleep/wake and user switching remain unverified. See [test coverage](Docs/TESTING.md).

## Get started

1. Open the DMG, drag **CatCursor.app** into **Applications**, then open the installed app.
2. Keep the defaults, **原始全帧 / 32 pt** (full original frames), and click the trial button. Move the pointer and try it out.
3. Click **确认保留** (confirm and keep). Enable the login option for ongoing use, then close the panel.

Click **新手引导** for the interactive tour. The DMG also includes the first-launch guide.

### If macOS blocks the first launch

The release is ad-hoc signed and has not been notarized by Apple. After verifying that you downloaded it from this repository's Releases page, try opening it once, then visit **System Settings → Privacy & Security → Open Anyway** and follow the system prompts. Older systems use System Preferences → Security & Privacy. [Apple's instructions](https://support.apple.com/en-au/guide/mac-help/mh40616/mac)

<details>
<summary>Optional: remove the download quarantine attribute from this application</summary>

After checking the source, run this for the copy installed in Applications:

```sh
xattr -d com.apple.quarantine "/Applications/CatCursor.app"
```

If files inside the app still carry the attribute:

```sh
xattr -dr com.apple.quarantine "/Applications/CatCursor.app"
```

Adjust the path if installed elsewhere. A missing-attribute message means there is nothing to remove. This is not notarization and does not repair damaged or malicious files. Disabling System Integrity Protection is unnecessary.

</details>

## Restore whenever you want

| Action | Behavior |
| :-- | :-- |
| Close the settings window | Hide the panel; keep the skin active |
| Click Restore or press **Control–Option–Command–R** | Restore the system pointer and stop automatic application |
| Press **Command–Q** in the app | Restore and quit; keepalive will not reactivate the skin |
| Turn off login startup | Remove this app's user LaunchAgent |
| Try and confirm again | Save the choice and resume using the skin |

To uninstall, turn off login startup, restore and quit, then move the app to the Trash.

## How it works

A transparent, click-through window draws the skin at the pointer position while the system cursor is hidden for the application's connection. Worker and guardian logic handle restoration. Supported system cursor roles are detected automatically; fixed mode uses a chosen artwork. Having 17 artworks does not mean every custom cursor in every application can be recognized.

The app uses private macOS cursor APIs, so OS updates may affect it. Keepalive handles process exits; repeated activation failures stop retries. Automatic startup runs after the user signs in to the desktop, not on the login screen.

## Build

Requires macOS and Apple Command Line Tools. Running and building the app needs no third-party Python packages.

```sh
git clone https://github.com/LCYLYM/CatCursor.git
cd CatCursor
bash Scripts/build.sh
bash Scripts/test.sh
python3 Tools/package_variants.py
```

Artifacts are written to `dist/`. Pillow is needed only to reconvert artwork or regenerate README media with `Tools/render_previews.py`. Live cursor tests temporarily change your pointer; read [the testing guide](Docs/TESTING.md) first.

[Report an issue](https://github.com/LCYLYM/CatCursor/issues) with your chip, macOS version, application version and steps to reproduce. Crop attached images to the relevant area.

## Credits & licensing

**Original cursor artwork: [happycatdogt](https://b23.tv/9GbiRGo)**<br>
**macOS adaptation · 改装by [生鱼安乐](https://github.com/LCYLYM)**

Thank you to the original artist for these cats. This project makes them usable on macOS; the cursor artwork and animation belong to their creator.

New program code is licensed under [MIT](LICENSE-CODE.txt). Artwork, derived images, the app icon and previews follow [the original creator's notice](Originals/公主の话.txt): free learning and sharing, with attribution. **The code license does not cover the artwork or grant rights to sell or relicense it.** See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

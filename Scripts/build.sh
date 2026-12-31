#!/bin/bash
# Offline native build: only Apple's installed command-line tools are needed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${CC_VERSION:-2.1.5}"
if [[ "${1:-}" == "--help" ]]; then
  echo 'Usage: Scripts/build.sh   (macOS with installed Apple Command Line Tools)'
  echo 'Optional ARCHS="arm64 x86_64"; SIGN_IDENTITY="-" (local ad-hoc signing).'
  exit 0
fi
if [[ "$(uname -s)" != Darwin ]]; then
  echo '此构建需要 macOS 与 Apple SDK。当前系统不是 macOS，未生成伪造的 .app。' >&2; exit 2
fi
if ! /usr/bin/xcrun --find clang >/dev/null 2>&1; then
  echo '请先安装 Apple Command Line Tools：在终端执行 xcode-select --install。安装完成后重新运行。' >&2; exit 2
fi
SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
CLANG="$(/usr/bin/xcrun --find clang)"
ARCHS="${ARCHS:-arm64 x86_64}"
mkdir -p "$ROOT/build" "$ROOT/dist"
exec > >(tee "$ROOT/build/build.log") 2>&1
trap 's=$?; if ((s)); then echo "构建失败，退出码 ${s}。完整日志：$ROOT/build/build.log"; fi' EXIT
printf '\nCatCursor %s | %s | SDK %s\n' "$VERSION" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$SDK"
"$CLANG" --version
objects=(); binaries=()
for arch in $ARCHS; do
  case "$arch" in arm64|x86_64) ;; *) echo "拒绝非法架构：$arch"; exit 2;; esac
  MIN_VERSION="${MACOS_MIN:-11.0}"; if [[ "$arch" == x86_64 && -z "${MACOS_MIN:-}" ]]; then MIN_VERSION=10.15; fi
  out="$ROOT/build/$arch"; mkdir -p "$out"; objects=()
  for name in main CCApp CCSession CCStorage CCNativeEngine CCRemoteActivity CCSkinEngine CCTestWindow CCWorker; do
    obj="$out/$name.o"
    "$CLANG" -arch "$arch" -isysroot "$SDK" -mmacosx-version-min="$MIN_VERSION" -fobjc-arc -fblocks -O2 \
      -ffile-prefix-map="$ROOT"=. -fdebug-prefix-map="$ROOT"=. \
      -Wall -Wextra -Werror=return-type -Werror=implicit-function-declaration \
      -I "$ROOT/Sources" -c "$ROOT/Sources/$name.m" -o "$obj"
    objects+=("$obj")
  done
  "$CLANG" -arch "$arch" -isysroot "$SDK" -mmacosx-version-min="$MIN_VERSION" -std=c11 -O2 \
    -ffile-prefix-map="$ROOT"=. -fdebug-prefix-map="$ROOT"=. -Wall -Wextra -Werror \
    -c "$ROOT/Sources/CCSafety.c" -o "$out/CCSafety.o"
  objects+=("$out/CCSafety.o")
  "$CLANG" -arch "$arch" -isysroot "$SDK" -mmacosx-version-min="$MIN_VERSION" "${objects[@]}" \
    -Wl,-dead_strip \
    -framework Cocoa -framework QuartzCore -framework CoreGraphics -framework ApplicationServices -framework ImageIO \
    -framework Security -framework Carbon -framework IOKit -lproc -o "$out/CatCursor"
  binaries+=("$out/CatCursor")
done
# Construct in a new temporary directory. A failed compile never publishes a new partial app.
STAGE="$(mktemp -d "${TMPDIR:-/tmp/}catcursor-build.XXXXXX")"
APP="$STAGE/CatCursor.app"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
/usr/bin/lipo -create "${binaries[@]}" -output "$APP/Contents/MacOS/CatCursor"
# Strip debug/local symbols so no build-machine paths or N_OSO entries ever ship.
/usr/bin/strip -S -x "$APP/Contents/MacOS/CatCursor"
/bin/cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Package exactly the manifest and its sheets, including builds from a source
# archive without Git. Never copy adjacent Finder metadata or local drafts.
/usr/bin/python3 -IB - "$ROOT/Resources/Theme" "$APP/Contents/Resources/Theme" <<'PY'
import json, shutil, sys
from pathlib import Path
source, dest = map(Path, sys.argv[1:])
dest.mkdir()
manifest = source / "manifest.json"
if manifest.is_symlink():
    raise SystemExit("Invalid theme manifest")
shutil.copyfile(manifest, dest / manifest.name)
for role in json.loads(manifest.read_bytes())["roles"]:
    images = [role["originalSheet"]]
    for variant in role["variants"].values():
        images.extend(variant["sheets"].values())
    for image in images:
        path = Path(image["file"])
        if (path.is_absolute() or len(path.parts) != 2 or path.suffix != ".png"
                or any(p.startswith(".") for p in path.parts)
                or (source / path).resolve() != source.resolve() / path):
            raise SystemExit("Invalid theme sheet path")
        (dest / path.parent).mkdir(exist_ok=True)
        shutil.copyfile(source / path, dest / path)
PY
/usr/bin/ditto --norsrc --noextattr "$ROOT/Resources/Tutorial.json" "$APP/Contents/Resources/Tutorial.json"
/usr/bin/ditto --norsrc --noextattr "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
/usr/bin/ditto --norsrc --noextattr "$ROOT/Resources/帮助.html" "$APP/Contents/Resources/帮助.html"
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion 10.15" "$APP/Contents/Info.plist"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
/usr/bin/xattr -cr "$APP"
# Hard privacy gate: refuse to publish if binary leaks local user/workspace paths.
if /usr/bin/strings -a "$APP/Contents/MacOS/CatCursor" | grep -E "/Users/|/Volumes/|/home/" >/dev/null 2>&1; then
  echo '隐私检查失败：二进制字符串包含本机路径，已中止发布。' >&2; exit 4
fi
if [[ -n "${USER:-}" ]] && /usr/bin/strings -a "$APP/Contents/MacOS/CatCursor" | grep -F "/$USER/" >/dev/null 2>&1; then
  echo '隐私检查失败：二进制字符串包含当前用户名路径，已中止发布。' >&2; exit 4
fi
if /usr/bin/nm -ap "$APP/Contents/MacOS/CatCursor" 2>/dev/null | grep -E "OSO|/Users/" >/dev/null 2>&1; then
  echo '隐私检查失败：Mach-O 符号表包含 N_OSO 本机路径，已中止发布。' >&2; exit 4
fi
/usr/bin/codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$APP"
/usr/bin/codesign --verify --strict --verbose=2 "$APP"
/usr/bin/lipo -info "$APP/Contents/MacOS/CatCursor"
# These tests do NOT register or change system cursors.
"$APP/Contents/MacOS/CatCursor" --self-test | tee "$ROOT/build/assets-self-test.json"
"$CLANG" -isysroot "$SDK" -std=c11 -Wall -Wextra -Werror -O1 -g -fsanitize=${SANITIZERS:-undefined} -I "$ROOT/Sources" \
  "$ROOT/Sources/CCSafety.c" "$ROOT/Tests/test_safety.c" -o "$ROOT/build/test_safety"
ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}" "$ROOT/build/test_safety" | tee "$ROOT/build/safety-test.txt"
DEST="$ROOT/dist/CatCursor.app"
if [[ -e "$DEST" || -L "$DEST" ]]; then
  [[ ! -L "$DEST" && -f "$DEST/Contents/Info.plist" ]] || { echo 'dist 目标不是可替换的本程序。'; exit 3; }
  id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist")"
  [[ "$id" == org.local.CatCursorSafe ]] || { echo 'dist 中存在另一个应用，拒绝覆盖。'; exit 3; }
  /bin/mv "$DEST" "$ROOT/build/previous-app-$(date '+%Y%m%d-%H%M%S')-$$.app"
fi
/bin/mv "$APP" "$DEST"; /bin/rmdir "$STAGE"
echo "构建、隐私检查与只读测试成功：$DEST"

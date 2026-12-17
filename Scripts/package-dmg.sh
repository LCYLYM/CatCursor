#!/bin/bash
# Build a distributable disk image and verify its exact mounted contents.
# This does not launch the GUI or modify any system cursor.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${CC_VERSION:-2.1.0}"
APP="${CC_PACKAGE_APP:-$ROOT/dist/CatCursor.app}"
VARIANT="${CC_PACKAGE_VARIANT:-Universal}"
DMG="$ROOT/dist/CatCursor-${VERSION}-${VARIANT}.dmg"
CHECKSUM="$DMG.sha256"

if [[ "$(uname -s)" != Darwin ]]; then
  echo 'DMG 打包需要 macOS 自带的 hdiutil。当前系统不是 macOS，拒绝生成伪 DMG。' >&2
  exit 2
fi
for tool in /usr/bin/hdiutil /usr/bin/codesign /usr/bin/lipo /usr/bin/ditto /usr/bin/shasum /usr/bin/xattr; do
  [[ -x "$tool" ]] || { echo "缺少系统工具：$tool" >&2; exit 2; }
done
[[ -d "$APP" && ! -L "$APP" && -x "$APP/Contents/MacOS/CatCursor" ]] || {
  echo '缺少已构建的 dist/CatCursor.app，请先运行 Scripts/build.sh。' >&2
  exit 2
}

ARCH_INFO="$(/usr/bin/lipo -archs "$APP/Contents/MacOS/CatCursor")"
[[ -n "$ARCH_INFO" ]] || exit 3

STAGE="$(mktemp -d "${TMPDIR:-/tmp/}catcursor-dmg.XXXXXX")"
MOUNT="$(mktemp -d "${TMPDIR:-/tmp/}catcursor-mount.XXXXXX")"
cleanup() {
  /usr/bin/hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
  /bin/rm -rf "$STAGE" "$MOUNT"
}
trap cleanup EXIT

/usr/bin/ditto --norsrc --noextattr "$APP" "$STAGE/CatCursor.app"
/bin/ln -s /Applications "$STAGE/Applications"
/usr/bin/ditto --norsrc --noextattr "$ROOT/Docs/DMG使用说明.txt" "$STAGE/使用说明.txt"
/usr/bin/ditto --norsrc --noextattr "$ROOT/Resources/帮助.html" "$STAGE/新手使用教程.html"
/usr/bin/ditto --norsrc --noextattr "$ROOT/LICENSE-CODE.txt" "$STAGE/LICENSE-CODE.txt"
/usr/bin/ditto --norsrc --noextattr "$ROOT/THIRD_PARTY_NOTICES.md" "$STAGE/THIRD_PARTY_NOTICES.md"
/usr/bin/ditto --norsrc --noextattr "$ROOT/Originals/公主の话.txt" "$STAGE/原作者说明.txt"
/usr/bin/xattr -cr "$STAGE"
/usr/bin/codesign --verify --strict --verbose=2 "$STAGE/CatCursor.app"

TEMP_DMG="$ROOT/build/CatCursor-${VERSION}-macOS.$$.dmg"
/bin/rm -f "$TEMP_DMG"
/usr/bin/hdiutil create -quiet -fs HFS+ -format UDZO -imagekey zlib-level=9 \
  -volname "猫猫指针 ${VERSION}" -srcfolder "$STAGE" "$TEMP_DMG"
/usr/bin/hdiutil imageinfo "$TEMP_DMG" >/dev/null
/usr/bin/hdiutil attach -quiet -readonly -nobrowse -mountpoint "$MOUNT" "$TEMP_DMG"

MOUNTED_APP="$MOUNT/CatCursor.app"
[[ -d "$MOUNTED_APP" && -L "$MOUNT/Applications" && -f "$MOUNT/使用说明.txt" ]] || {
  echo 'DMG 挂载后的内容不完整。' >&2; exit 3;
}
/usr/bin/codesign --verify --strict --verbose=2 "$MOUNTED_APP"
MOUNTED_ARCHS="$(/usr/bin/lipo -archs "$MOUNTED_APP/Contents/MacOS/CatCursor")"
[[ "$MOUNTED_ARCHS" == "$ARCH_INFO" ]] || { echo 'DMG 架构与源应用不同'; exit 3; }
if [[ " $MOUNTED_ARCHS " == *" $(uname -m) "* ]]; then
  "$MOUNTED_APP/Contents/MacOS/CatCursor" --self-test > "$ROOT/build/dmg-${VARIANT}-self-test.json"
else
  echo "异构包完成签名与字节校验；未在本机原生运行。"
fi
/usr/bin/cmp "$APP/Contents/MacOS/CatCursor" "$MOUNTED_APP/Contents/MacOS/CatCursor"
/usr/bin/hdiutil detach "$MOUNT" >/dev/null

/bin/mv -f "$TEMP_DMG" "$DMG"
(cd "$ROOT/dist" && /usr/bin/shasum -a 256 "$(basename "$DMG")" > "$(basename "$CHECKSUM")")
echo "DMG 已创建并完成挂载、签名与架构核对：$DMG"

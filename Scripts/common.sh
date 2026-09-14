#!/bin/bash
# Source this from the .command launchers. macOS built-ins only; never sudo.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
finish(){ local s=$?; if ((s)); then echo; echo "操作未完成（退出码 $s）。请保留原恢复备份，不要关闭系统保护。"; fi; if [[ -t 0 ]]; then read -r -p '按回车关闭此窗口……' _ || true; fi; }
trap finish EXIT
[[ "$(uname -s)" == Darwin ]] || { echo '此操作需要 macOS。'; exit 2; }
valid_app(){
 local a="$1"; [[ -d "$a" && ! -L "$a" && -f "$a/Contents/Info.plist" && -x "$a/Contents/MacOS/CatCursor" ]] || return 1
 [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$a/Contents/Info.plist" 2>/dev/null)" == org.local.CatCursorSafe ]]
}
find_app(){
 for a in "$HOME/Applications/CatCursor.app" "$ROOT/dist/CatCursor.app" /Applications/CatCursor.app; do
   if valid_app "$a"; then printf '%s\n' "$a"; return 0; fi
 done
 echo '未找到已编译的 CatCursor.app。请先运行“一键编译.command”，不要删除恢复备份。' >&2; return 2
}
trash_app(){
 local a="$1"; valid_app "$a" || { echo '目标并非本程序，拒绝移动。'; return 2; }
 mkdir -p "$HOME/.Trash"; /bin/mv "$a" "$HOME/.Trash/CatCursor-$(date '+%Y%m%d-%H%M%S')-$$.app"
}

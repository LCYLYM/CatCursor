#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; mkdir -p "$ROOT/build"
CC="${CC:-clang}"
sdk_flags=()
if [[ "$(uname -s)" == Darwin ]]; then sdk_flags=(-isysroot "$(xcrun --sdk macosx --show-sdk-path)"); fi
"$CC" "${sdk_flags[@]}" -std=c11 -Wall -Wextra -Werror -O1 -g -fsanitize=${SANITIZERS:-undefined} -I "$ROOT/Sources" \
 "$ROOT/Sources/CCSafety.c" "$ROOT/Tests/test_safety.c" -o "$ROOT/build/test_safety"
ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}" "$ROOT/build/test_safety"
if command -v python3 >/dev/null; then python3 "$ROOT/Tools/validate_package.py"; fi
if [[ "$(uname -s)" == Darwin && -x "$ROOT/dist/CatCursor.app/Contents/MacOS/CatCursor" ]]; then
 "$ROOT/dist/CatCursor.app/Contents/MacOS/CatCursor" --self-test
fi

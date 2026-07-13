#!/bin/bash
#
# bundle_tools.sh — make Portal.app self-contained.
#
# Copies adb, scrcpy and scrcpy-server plus every non-system dylib they need
# into Portal.app/Contents/Resources/tools, and rewrites all dylib load paths
# to be app-relative (@loader_path) so the app runs on a clean Mac with no
# Homebrew, no Android SDK and no network.
#
# Usage: bundle_tools.sh /path/to/Portal.app
#
set -euo pipefail

APP="${1:?usage: bundle_tools.sh /path/to/Portal.app}"
RES="$APP/Contents/Resources/tools"
LIB="$RES/lib"

# --- locate the source tools -------------------------------------------------
find_tool() {
  local name="$1"; shift
  for c in "$@"; do [ -x "$c" ] && { echo "$c"; return; }; done
  command -v "$name" 2>/dev/null || true
}
ADB_SRC="$(find_tool adb "$HOME/Library/Android/sdk/platform-tools/adb" /opt/homebrew/bin/adb /usr/local/bin/adb)"
SCRCPY_SRC="$(find_tool scrcpy /opt/homebrew/bin/scrcpy /usr/local/bin/scrcpy)"
[ -n "$ADB_SRC" ]    || { echo "adb not found"; exit 1; }
[ -n "$SCRCPY_SRC" ] || { echo "scrcpy not found"; exit 1; }
# scrcpy-server lives beside scrcpy's Homebrew share dir
SERVER_SRC="$(ls /opt/homebrew/Cellar/scrcpy/*/share/scrcpy/scrcpy-server 2>/dev/null | head -1)"
[ -n "${SERVER_SRC:-}" ] || SERVER_SRC="$(ls /usr/local/Cellar/scrcpy/*/share/scrcpy/scrcpy-server 2>/dev/null | head -1)"
[ -n "${SERVER_SRC:-}" ] || { echo "scrcpy-server not found"; exit 1; }

echo "adb:           $ADB_SRC"
echo "scrcpy:        $SCRCPY_SRC"
echo "scrcpy-server: $SERVER_SRC"

rm -rf "$RES"
mkdir -p "$LIB"
cp "$ADB_SRC"    "$RES/adb"
cp "$SCRCPY_SRC" "$RES/scrcpy"
cp "$SERVER_SRC" "$RES/scrcpy-server"
chmod u+w "$RES/adb" "$RES/scrcpy"

# --- resolve a dependency reference to a real source file --------------------
resolve_src() {
  local ref="$1" base; base="$(basename "$ref")"
  if [[ "$ref" == /* && -f "$ref" ]]; then readlink -f "$ref"; return; fi
  local c
  for c in /opt/homebrew/opt/*/lib/"$base" /opt/homebrew/lib/"$base" \
           /usr/local/opt/*/lib/"$base" /usr/local/lib/"$base"; do
    [ -f "$c" ] && { readlink -f "$c"; return; }
  done
  # last resort: search the Cellar
  c="$(ls /opt/homebrew/Cellar/*/*/lib/"$base" 2>/dev/null | head -1)"
  [ -n "$c" ] && { readlink -f "$c"; return; }
  return 1
}

# list non-system dylib references of a mach-o file
deps_of() { otool -L "$1" 2>/dev/null | awk 'NR>1{print $1}' | grep -E "^/opt/homebrew|^/usr/local|^@rpath" || true; }

# --- recursively bundle a mach-o file's dependencies ------------------------
# $1 = file to fix, $2 = "exe" or "lib" (controls @loader_path prefix)
bundle() {
  local file="$1" kind="$2" ref base src target relpath
  for ref in $(deps_of "$file"); do
    base="$(basename "$ref")"
    if [ "$kind" = exe ]; then relpath="@loader_path/lib/$base"; else relpath="@loader_path/$base"; fi
    target="$LIB/$base"
    if [ ! -f "$target" ]; then
      src="$(resolve_src "$ref")" || { echo "  !! cannot resolve $ref"; continue; }
      cp "$src" "$target"; chmod u+w "$target"
      install_name_tool -id "@loader_path/$base" "$target" 2>/dev/null || true
      echo "  + $base"
      bundle "$target" lib          # recurse before rewriting parents
    fi
    install_name_tool -change "$ref" "$relpath" "$file" 2>/dev/null || true
  done
}

echo "Bundling dylibs…"
bundle "$RES/scrcpy" exe

# install_name_tool invalidates signatures; Apple Silicon kills unsigned code.
# Re-sign every bundled mach-o with ONE identity so library validation passes.
# SIGN_ID defaults to ad-hoc ("-"); pass a Developer ID identity + hardened
# runtime for a distributable (notarizable) build.
SIGN_ID="${SIGN_ID:--}"
if [ "$SIGN_ID" = "-" ]; then
  SIGN_ARGS=(--force --sign -)                      # ad-hoc, no hardened runtime
else
  SIGN_ARGS=(--force --timestamp --options runtime --sign "$SIGN_ID")
fi
echo "Re-signing bundled binaries (identity: $SIGN_ID)…"
for f in "$LIB"/*.dylib "$RES/scrcpy" "$RES/adb"; do
  codesign "${SIGN_ARGS[@]}" "$f" >/dev/null 2>&1 || { echo "sign failed: $f"; exit 1; }
done

echo "Verifying no Homebrew paths remain…"
LEAK=0
for f in "$RES/scrcpy" "$LIB"/*.dylib; do
  if otool -L "$f" 2>/dev/null | awk 'NR>1{print $1}' | grep -qE "/opt/homebrew|/usr/local"; then
    echo "  LEAK in $(basename "$f"):"; otool -L "$f" | grep -E "/opt/homebrew|/usr/local"
    LEAK=1
  fi
done
[ "$LEAK" = 0 ] && echo "OK — fully self-contained ($(ls "$LIB" | wc -l | tr -d ' ') dylibs)" || { echo "FAILED: unresolved paths"; exit 1; }

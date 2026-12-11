#!/usr/bin/env bash
# Local build of the native helper («Домовой», Domovoy.app) for tests and offscreen QA.
# The plugin server compiles the same sources with the same flags at service start (src/helper/build.ts):
#   xcrun swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -whole-module-optimization -num-threads 3 \
#     -module-cache-path <cache>/.mcache -o <App>/Contents/MacOS/Domovoy <every native/Sources/**/*.swift>
# The file list is recursive and sorted by the byte order of the path relative to native/Sources
# (LC_ALL=C sort here, plain code-unit order in src/helper/paths.ts), so both builds compile the same list in the
# same order and the server's source hash covers every subfolder.
#
# Output: <plugin root>/.build/Domovoy.app (LSUIElement, ad-hoc signed, verified). Names come from the compiled
# binary's `--brand` output (native/Sources/App/Brand.swift is the single source).
#
# Usage: native/build.sh [--strict] [--werror]
#   --strict  Swift 6 language mode with warnings as errors (a CI-style probe; the server build does not use it)
#   --werror  fail when the normal build prints any warning (the zero-warnings goal)
#
# After building (offscreen modes only; never needs bb, never shows a window):
#   .build/Domovoy.app/Contents/MacOS/Domovoy --selftest
#   .build/Domovoy.app/Contents/MacOS/Domovoy --render src/contract/fixtures/snapshot-busy.json /tmp/domovoy-render
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$HERE")"
OUT="$ROOT/.build"

SWIFT_FLAGS=(-O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0)
WERROR=0
for arg in "$@"; do
  case "$arg" in
    --strict) SWIFT_FLAGS=(-O -swift-version 6 -warnings-as-errors -parse-as-library -target arm64-apple-macos14.0) ;;
    --werror) WERROR=1 ;;
    *) echo "unknown option $arg" >&2; exit 2 ;;
  esac
done
SWIFT_FLAGS+=(-whole-module-optimization -num-threads 3)

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "error: swiftc not found. Install the Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
fi

SOURCES=()
while IFS= read -r rel; do
  SOURCES+=("$HERE/Sources/$rel")
done < <(cd "$HERE/Sources" && find . -type f -name '*.swift' -not -path '*/.*' | sed 's#^\./##' | LC_ALL=C sort)
if [[ ${#SOURCES[@]} -eq 0 ]]; then
  echo "error: no Swift sources under native/Sources" >&2
  exit 1
fi

mkdir -p "$OUT"
TMP="$(mktemp -d "$OUT/.tmp-build.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
LOG="$OUT/build.log"

start=$(date +%s)
set +e
xcrun swiftc "${SWIFT_FLAGS[@]}" -module-cache-path "$OUT/.mcache" -o "$TMP/helper-bin" "${SOURCES[@]}" >"$LOG" 2>&1
status=$?
set -e
cat "$LOG"
WARNINGS=$(grep -c ' warning: ' "$LOG" || true)
if [[ $status -ne 0 ]]; then
  echo "error: swiftc failed (log: $LOG)" >&2
  exit $status
fi
echo "compiled ${#SOURCES[@]} files in $(( $(date +%s) - start )) s, ${WARNINGS} warning(s)"
if [[ $WERROR -eq 1 && $WARNINGS -gt 0 ]]; then
  echo "error: --werror and ${WARNINGS} warning(s)" >&2
  exit 1
fi

HELPER_NAME=""
BUNDLE_ID=""
PRODUCT_NAME=""
while IFS='=' read -r key value; do
  case "$key" in
    helperName) HELPER_NAME="$value" ;;
    bundleIdentifier) BUNDLE_ID="$value" ;;
    productName) PRODUCT_NAME="$value" ;;
  esac
done < <("$TMP/helper-bin" --brand)
if [[ -z "$HELPER_NAME" || -z "$BUNDLE_ID" ]]; then
  echo "error: could not read names from --brand" >&2
  exit 1
fi

VERSION="$(sed -n 's/^[[:space:]]*"version":[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT/package.json" | head -n 1)"
VERSION="${VERSION:-0.0.0}"

APP="$TMP/$HELPER_NAME.app"
mkdir -p "$APP/Contents/MacOS"
mv "$TMP/helper-bin" "$APP/Contents/MacOS/$HELPER_NAME"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$HELPER_NAME</string>
  <key>CFBundleName</key><string>$HELPER_NAME</string>
  <key>CFBundleDisplayName</key><string>$PRODUCT_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"

rm -rf "$OUT/$HELPER_NAME.app"
mv "$APP" "$OUT/$HELPER_NAME.app"
echo "$OUT/$HELPER_NAME.app"

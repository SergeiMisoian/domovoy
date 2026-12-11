#!/usr/bin/env bash
# Local build of the native helper for testing. The plugin server compiles the same sources with the same
# command at service start; keep the two in sync:
#   xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 -o <App>/Contents/MacOS/<HELPER_NAME> native/Sources/*.swift
#
# Output: <plugin root>/.build/<HELPER_NAME>.app (LSUIElement, ad-hoc signed, verified).
# Names come from native/Sources/Brand.swift via the compiled binary's `--brand` output (single source of truth).
#
# Usage: native/build.sh [--strict]
#   --strict  Swift 6 language mode with warnings as errors (CI-style check; the server build does not use it).
#
# After building (offscreen modes only; never needs bb):
#   .build/<HELPER_NAME>.app/Contents/MacOS/<HELPER_NAME> --selftest
#   .build/<HELPER_NAME>.app/Contents/MacOS/<HELPER_NAME> --render native/Fixtures/busy.json /tmp/notch-render
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$HERE")"
OUT="$ROOT/.build"

SWIFT_FLAGS=(-O -parse-as-library -target arm64-apple-macos14.0)
if [[ "${1:-}" == "--strict" ]]; then
  SWIFT_FLAGS+=(-swift-version 6 -warnings-as-errors)
fi

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "error: swiftc not found. Install the Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
fi

mkdir -p "$OUT"
TMP="$(mktemp -d "$OUT/.tmp-build.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

start=$(date +%s)
xcrun swiftc "${SWIFT_FLAGS[@]}" -o "$TMP/helper-bin" "$HERE"/Sources/*.swift
echo "compiled in $(( $(date +%s) - start )) s"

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
  <key>CFBundleName</key><string>$PRODUCT_NAME</string>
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

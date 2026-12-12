#!/bin/bash
# Builds only the standalone local demo. No plugin process, installation, bridge or global hotkey.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/PixelPreview.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
sources=()
while IFS= read -r file; do
    sources+=("$file")
done < <(find "$PWD/native/Sources" -name '*.swift' ! -path '*/App/main.swift' | LC_ALL=C sort)
xcrun swiftc -Onone -whole-module-optimization -num-threads 3 -warnings-as-errors -swift-version 5 \
    -parse-as-library -target arm64-apple-macos14.0 -module-cache-path "$PWD/.build/.mcache" \
    -o "$app/Contents/MacOS/PixelPreview" "${sources[@]}" scripts/PixelPreview.swift
cp src/contract/fixtures/snapshot-busy.json "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PixelPreview</string>
<key>CFBundleIdentifier</key><string>local.domovoy.pixel.preview</string>
<key>CFBundleName</key><string>Искра</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "$app"

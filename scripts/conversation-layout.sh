#!/usr/bin/env bash
# Run on a logged-in Mac. Hosts the real chat offscreen with local fixture data only.
set -euo pipefail
cd "$(dirname "$0")/.."
work=.build/conversation-layout
mkdir -p "$work"
sources=()
while IFS= read -r file; do
    sources+=("$file")
done < <(find native/Sources -name '*.swift' ! -path '*/App/main.swift' | LC_ALL=C sort)
xcrun swiftc -Onone -whole-module-optimization -swift-version 6 -warnings-as-errors \
    -target arm64-apple-macos14.0 -parse-as-library -module-cache-path .build/.mcache \
    "${sources[@]}" scripts/ConversationLayout.swift -o "$work/test"
exec "$work/test"

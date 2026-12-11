#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DOMOVOY_CHECK_FIXTURES=1
mkdir -p .build/acceptance
export DOMOVOY_SWIFT_EMIT=$(mktemp -d .build/acceptance/emit.XXXXXX)
.build/Domovoy.app/Contents/MacOS/Domovoy --selftest --only fixtures,emit \
  --emit "$DOMOVOY_SWIFT_EMIT" --json .build/acceptance/roundtrip.json
node --experimental-strip-types --no-warnings --test test/contract.test.ts

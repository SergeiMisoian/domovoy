#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/acceptance
npx tsc --noEmit
DOMOVOY_CHECK_FIXTURES=1 npm test
bb plugin build
native/build.sh --werror
.build/Domovoy.app/Contents/MacOS/Domovoy --selftest --json .build/acceptance/swift.json
scripts/contract-roundtrip.sh
scripts/demo-record.sh
node --experimental-strip-types --no-warnings scripts/check-batch.ts

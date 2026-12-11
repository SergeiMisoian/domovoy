#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/acceptance
dir=$(mktemp -d .build/acceptance/demo.XXXXXX)
node --experimental-strip-types --no-warnings test/e2e/record.ts "$dir" "$@"
.build/Domovoy.app/Contents/MacOS/Domovoy --selftest --decode "$dir" --json .build/acceptance/demo.json

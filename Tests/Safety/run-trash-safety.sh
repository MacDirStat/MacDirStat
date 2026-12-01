#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
swift build --disable-sandbox -c release --target DirStatCore
bin="$(swift build --disable-sandbox -c release --show-bin-path)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -module-name DirStatCore \
  -Xcc "-fmodule-map-file=$bin/CMacScan.build/module.modulemap" \
  -Xcc "-I$ROOT/Sources/CMacScan/include" \
  "$ROOT"/Sources/DirStatCore/*.swift \
  "$ROOT/Sources/DirStatMac/TrashAction.swift" \
  "$ROOT/Tests/Safety/TrashSafetyFixtures.swift" \
  "$bin"/CMacScan.build/CMacScan.c.o \
  -o "$tmp/trash-safety"
"$tmp/trash-safety" "$@"

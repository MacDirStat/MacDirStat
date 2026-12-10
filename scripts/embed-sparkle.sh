#!/bin/bash
set -euo pipefail
app="${1:?app bundle required}"
bin_dir="${2:?SwiftPM binary directory required}"
identity="${3:--}"
[[ "$identity" == "-" ]] || { echo "Sparkle Developer ID re-signing must be configured and verified before distribution." >&2; exit 1; }
framework="$bin_dir/Sparkle.framework"
test -d "$framework"
codesign --verify --deep --strict --all-architectures "$framework"
mkdir -p "$app/Contents/Frameworks"
ditto "$framework" "$app/Contents/Frameworks/Sparkle.framework"
codesign --verify --deep --strict --all-architectures "$app/Contents/Frameworks/Sparkle.framework"

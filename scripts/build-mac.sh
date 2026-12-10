#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then echo 'Build requires macOS and Xcode Command Line Tools.' >&2; exit 1; fi
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" && -f .signing-identity ]]; then identity="$(cat .signing-identity)"; fi
if [[ -z "$identity" || "$identity" == "-" ]]; then
  if [[ "${ALLOW_ADHOC:-0}" == 1 && ! -f .signing-requirement ]]; then identity="-"
  else echo 'Stable signing identity is required. Set SIGN_IDENTITY for a stable signature, or explicitly use ALLOW_ADHOC=1 for a local build.' >&2; exit 1
  fi
fi
python3 Resources/Icons/render_icons.py
swift build --disable-sandbox -c release --product MacDirStat
BIN="$(swift build --disable-sandbox -c release --show-bin-path)/MacDirStat"
APP="$PWD/dist/MacDirStat.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacDirStat"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp LICENSE.md NOTICE.md CHANGELOG.md "$APP/Contents/Resources/"
cp Resources/Icons/AppIcon.icns Resources/Icons/Classic.icns Resources/Icons/Midnight.icns Resources/Icons/Retro.icns "$APP/Contents/Resources/"
bash scripts/embed-sparkle.sh "$APP" "$(dirname "$BIN")" "$identity"
codesign --force --sign "$identity" "$APP"
codesign --verify --deep --strict "$APP"
if [[ "$identity" != "-" ]]; then
  actual="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')"
  if [[ -z "$actual" || "$actual" == cdhash* ]]; then echo 'Refusing build: no stable designated requirement.' >&2; exit 1; fi
  if [[ -f .signing-requirement && "$actual" != "$(cat .signing-requirement)" ]]; then
    echo 'Refusing build: designated requirement changed. Existing privacy grants may no longer apply.' >&2; exit 1
  fi
fi
echo "Built $APP"

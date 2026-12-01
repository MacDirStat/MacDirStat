#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "macOS required" >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" && -f .signing-identity ]]; then IDENTITY="$(cat .signing-identity)"; fi
if [[ -z "$IDENTITY" || "$IDENTITY" == "-" ]]; then
    [[ "${ALLOW_ADHOC:-0}" == 1 && ! -f .signing-requirement ]] || { echo "Provide SIGN_IDENTITY or explicitly ALLOW_ADHOC=1" >&2; exit 1; }
    IDENTITY=-
fi
OUT="$PWD/releases/$VERSION"
mkdir -p "$OUT"
STAGE="$(mktemp -d "$PWD/.release-stage.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
python3 Resources/Icons/render_icons.py
swift build --disable-sandbox -c release --product MacDirStat --triple arm64-apple-macosx13.0 --scratch-path .build
swift build --disable-sandbox -c release --product MacDirStat --triple x86_64-apple-macosx13.0 --scratch-path .build-intel
ARM="$(swift build --disable-sandbox -c release --triple arm64-apple-macosx13.0 --scratch-path .build --show-bin-path)/MacDirStat"
INTEL="$(swift build --disable-sandbox -c release --triple x86_64-apple-macosx13.0 --scratch-path .build-intel --show-bin-path)/MacDirStat"
APP="$STAGE/MacDirStat.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$ARM" "$INTEL" -output "$APP/Contents/MacOS/MacDirStat"
chmod 755 "$APP/Contents/MacOS/MacDirStat"
cp Resources/Info.plist "$APP/Contents/"
cp LICENSE.md NOTICE.md CHANGELOG.md "$APP/Contents/Resources/"
cp Resources/Icons/AppIcon.icns Resources/Icons/Classic.icns Resources/Icons/Midnight.icns Resources/Icons/Retro.icns "$APP/Contents/Resources/"
if [[ "$IDENTITY" == "-" ]]; then
    codesign --force --sign - "$APP"
else
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
fi
codesign --verify --strict --all-architectures "$APP"
lipo "$APP/Contents/MacOS/MacDirStat" -verify_arch arm64 x86_64
plutil -lint "$APP/Contents/Info.plist"
if [[ -f .signing-requirement ]]; then
    actual="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')"
    [[ "$actual" == "$(cat .signing-requirement)" ]] || { echo "Signing requirement changed" >&2; exit 1; }
fi
# Only explicitly selected source/build files. Never include scan data, research
# output, local identity files, caches, machine-specific backups or credentials.
SRCNAME="MacDirStat-$VERSION-source"
SRC="$STAGE/$SRCNAME"
mkdir -p "$SRC/Resources/Icons" "$SRC/Resources/Screenshots" "$SRC/.github/workflows" "$SRC/scripts"
cp Package.swift LICENSE.md NOTICE.md README.md CHANGELOG.md .gitignore "$SRC/"
cp Resources/Info.plist "$SRC/Resources/"
cp -R Sources Tests Benchmarks "$SRC/"
cp Resources/Icons/render_icons.py Resources/Icons/Classic.svg Resources/Icons/Midnight.svg Resources/Icons/Retro.svg "$SRC/Resources/Icons/"
cp Resources/Screenshots/MacDirStat.webp "$SRC/Resources/Screenshots/"
cp scripts/build-mac.sh scripts/package-release.sh scripts/test-intel-runtime.sh "$SRC/scripts/"
cp .github/workflows/macos.yml .github/workflows/release.yml .github/workflows/benchmarks.yml "$SRC/.github/workflows/"
chmod +x "$SRC/scripts/build-mac.sh" "$SRC/scripts/package-release.sh" "$SRC/scripts/test-intel-runtime.sh"
ditto -c -k --norsrc --noextattr --keepParent "$SRC" "$STAGE/$SRCNAME.zip"
APPZIP="MacDirStat-$VERSION-universal.zip"
DMG="MacDirStat-$VERSION-universal.dmg"
ditto -c -k --keepParent "$APP" "$STAGE/$APPZIP"
mkdir "$STAGE/image"
ditto "$APP" "$STAGE/image/MacDirStat.app"
ln -s /Applications "$STAGE/image/Applications"
cp "$STAGE/$SRCNAME.zip" "$STAGE/image/"
cp README.md "$STAGE/image/Read Me.md"
cp LICENSE.md NOTICE.md CHANGELOG.md "$STAGE/image/"
hdiutil create -quiet -volname "MacDirStat $VERSION" -srcfolder "$STAGE/image" -format UDZO "$STAGE/$DMG"
hdiutil verify "$STAGE/$DMG"
unzip -tq "$STAGE/$APPZIP"
unzip -tq "$STAGE/$SRCNAME.zip"
cp "$STAGE/$APPZIP" "$STAGE/$SRCNAME.zip" "$STAGE/$DMG" "$OUT/"
cp README.md NOTICE.md LICENSE.md CHANGELOG.md "$OUT/"
(
    cd "$OUT"
    shasum -a 256 "$DMG" "$APPZIP" "$SRCNAME.zip" > SHA256SUMS.txt
    shasum -a 256 -c SHA256SUMS.txt
)
echo "Release files: $OUT"
ls -lh "$OUT"

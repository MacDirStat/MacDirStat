#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

LOG_BASE="${RUNNER_TEMP:-$TMPDIR}"
LOG_DIR="$LOG_BASE/macdirstat-runtime-test"
mkdir -p "$LOG_DIR"
test "$(uname -m)" = x86_64 || { echo "Expected an Intel runner"; exit 1; }
sw_vers | tee "$LOG_DIR/os-version.txt"
uname -a | tee "$LOG_DIR/hardware.txt"

python3 Resources/Icons/render_icons.py
swift test --disable-sandbox 2>&1 | tee "$LOG_DIR/swift-test.log"

TRIPLE=x86_64-apple-macosx13.0
swift build --disable-sandbox -c release --product MacDirStat --triple "$TRIPLE" 2>&1 | tee "$LOG_DIR/swift-build.log"
swift build --disable-sandbox -c release --product RuntimeProbe --triple "$TRIPLE" 2>&1 | tee "$LOG_DIR/runtime-probe-build.log"
BIN_DIR="$(swift build --disable-sandbox -c release --triple "$TRIPLE" --show-bin-path)"

APP="$LOG_DIR/MacDirStat.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MacDirStat" "$APP/Contents/MacOS/MacDirStat"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp LICENSE.md NOTICE.md CHANGELOG.md "$APP/Contents/Resources/"
cp Resources/Icons/AppIcon.icns Resources/Icons/Classic.icns Resources/Icons/Midnight.icns Resources/Icons/Retro.icns "$APP/Contents/Resources/"
bash scripts/embed-sparkle.sh "$APP" "$BIN_DIR" -
codesign --force --sign - "$APP"
codesign --verify --deep --strict --all-architectures "$APP"
plutil -lint "$APP/Contents/Info.plist"
lipo -archs "$APP/Contents/MacOS/MacDirStat" | tee "$LOG_DIR/binary-architectures.txt"
grep -q x86_64 "$LOG_DIR/binary-architectures.txt"

FIXTURE="$LOG_DIR/fixture"
mkdir -p "$FIXTURE/Documents" "$FIXTURE/Archives" "$FIXTURE/Images"
printf 'MacDirStat Intel runtime test\n' > "$FIXTURE/readme.txt"
printf 'Nested document\n' > "$FIXTURE/Documents/nested.md"
printf 'PK\003\004test archive\n' > "$FIXTURE/Archives/sample.zip"
printf '\211PNG\r\n\032\nfixture\n' > "$FIXTURE/Images/sample.png"
printf 'extensionless fixture\n' > "$FIXTURE/Documents/extensionless"

"$BIN_DIR/RuntimeProbe" "$FIXTURE" 2>&1 | tee "$LOG_DIR/scanner-runtime.log"
grep -q 'Intel scanner runtime passed' "$LOG_DIR/scanner-runtime.log"
echo "Intel application bundle and scanner runtime checks passed on $(sw_vers -productVersion)"

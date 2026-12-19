#!/usr/bin/env bash
# Builds Nib.app from the Swift Package: swift build -> Nib.app -> ad-hoc codesign.
#
#   ./build-app.sh                 # build number 0 (local)
#   BUILD_NUMBER=42 ./build-app.sh # CI passes the run number; it becomes CFBundleVersion
#
# Output: dist/Nib.app and dist/Nib-build-<N>.zip
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.1.0"
BUILD_NUMBER="${BUILD_NUMBER:-0}"
APP="dist/Nib.app"
ZIP="dist/Nib-build-${BUILD_NUMBER}.zip"

echo "▸ swift build (release, universal)"
swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

echo "▸ Assembling $APP (version $VERSION, build $BUILD_NUMBER)"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Nib" "$APP/Contents/MacOS/Nib"
sed -e "s/__VERSION__/${VERSION}/" -e "s/__BUILD__/${BUILD_NUMBER}/" Packaging/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ Ad-hoc codesign"
codesign --force --sign - --identifier com.fcascino.nib "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "▸ Zipping $ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "✓ $ZIP"

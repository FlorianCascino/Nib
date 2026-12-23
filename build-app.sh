#!/usr/bin/env bash
# Builds Nib.app from the Swift Package: swift build -> Nib.app -> ad-hoc codesign.
#
#   ./build-app.sh                 # build number 0 (local)
#   BUILD_NUMBER=42 ./build-app.sh # CI passes the run number; it becomes CFBundleVersion
#
# Output: dist/Nib.app, dist/Nib-<version>.zip and dist/Nib-build-<N>.zip
set -euo pipefail
cd "$(dirname "$0")"

# Semantic version (major.minor.patch) lives in VERSION; bump it for every release:
# patch for fixes, minor for new features, major for big changes.
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_NUMBER="${BUILD_NUMBER:-0}"
APP="dist/Nib.app"
ZIP="dist/Nib-${VERSION}.zip"
# Also published under the old name so builds up to 0.2.x can install it.
LEGACY_ZIP="dist/Nib-build-${BUILD_NUMBER}.zip"

echo "▸ swift build (release, universal)"
swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

echo "▸ Assembling $APP (version $VERSION, build $BUILD_NUMBER)"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Nib" "$APP/Contents/MacOS/Nib"
sed -e "s/__VERSION__/${VERSION}/" -e "s/__BUILD__/${BUILD_NUMBER}/" Packaging/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp Packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Sign with the same self-signed certificate every build. macOS ties the Accessibility
# grant to the signing identity, so a stable certificate keeps that permission across
# updates (an ad-hoc signature changes every build and resets it). The certificate is not in
# the repository: CI writes it here from the NIB_SIGNING_P12 secret (see build.yml).
P12="Packaging/signing/nib-signing.p12"
P12_PASSWORD="${NIB_SIGNING_PASSWORD:-nib-local-signing}"
if [ -f "$P12" ] && [ "$(uname)" = "Darwin" ]; then
  echo "▸ Codesign with Nib Local Signing"
  KEYCHAIN="$PWD/dist/nib-signing.keychain-db"
  KEYCHAIN_PASSWORD="nib-build"
  security delete-keychain "$KEYCHAIN" 2>/dev/null || true
  security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
  security set-keychain-settings "$KEYCHAIN"
  security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
  security import "$P12" -k "$KEYCHAIN" -P "$P12_PASSWORD" -T /usr/bin/codesign -f pkcs12
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
  # codesign looks identities up in the search list, so add ours for this build.
  ORIGINAL_KEYCHAINS=$(security list-keychains -d user | tr -d '"')
  security list-keychains -d user -s "$KEYCHAIN" $ORIGINAL_KEYCHAINS
  IDENTITY=$(security find-certificate -c "Nib Local Signing" -Z "$KEYCHAIN" | awk '/SHA-1 hash:/ {print $3; exit}')
  codesign --force --sign "$IDENTITY" --keychain "$KEYCHAIN" --identifier com.fcascino.nib \
    --requirements '=designated => identifier "com.fcascino.nib" and certificate leaf = H"'"$IDENTITY"'"' "$APP"
  security list-keychains -d user -s $ORIGINAL_KEYCHAINS
  security delete-keychain "$KEYCHAIN"
else
  echo "▸ Ad-hoc codesign (no signing certificate found)"
  codesign --force --sign - --identifier com.fcascino.nib "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"
codesign --display --requirements - "$APP" 2>&1 | tail -1

echo "▸ Zipping $ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
cp "$ZIP" "$LEGACY_ZIP"
echo "✓ $ZIP"

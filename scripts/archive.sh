#!/usr/bin/env bash
# Build a signed Release of Nib and zip it into dist/.
#
#   scripts/archive.sh                      # Developer ID signed (needs Config/Local.xcconfig team)
#   NOTARY_PROFILE=nib scripts/archive.sh   # also notarize + staple, using a profile made with
#                                           # `xcrun notarytool store-credentials nib`
#   ADHOC=1 scripts/archive.sh              # ad-hoc signed, for your own Mac only
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "xcodegen missing: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Nib/Info.plist)
BUILD_DIR=build/release
ARCHIVE="$BUILD_DIR/Nib.xcarchive"
EXPORT_DIR="$BUILD_DIR/export"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR" dist

echo "▸ Archiving Nib $VERSION"
xcodebuild -scheme Nib -configuration Release -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE" archive

if [[ "${ADHOC:-0}" == "1" ]]; then
  mkdir -p "$EXPORT_DIR"
  cp -R "$ARCHIVE/Products/Applications/Nib.app" "$EXPORT_DIR/"
  codesign --force --deep --options runtime --sign - "$EXPORT_DIR/Nib.app"
else
  TEAM=$(grep -E '^\s*NIB_DEVELOPMENT_TEAM' Config/Local.xcconfig 2>/dev/null | sed -E 's/.*=\s*//' || true)
  [[ -n "$TEAM" ]] || { echo "Set NIB_DEVELOPMENT_TEAM in Config/Local.xcconfig (or run with ADHOC=1)"; exit 1; }
  cat > "$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
</dict>
</plist>
PLIST
  echo "▸ Exporting with Developer ID"
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist"
fi

ZIP="dist/Nib-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$EXPORT_DIR/Nib.app" "$ZIP"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "▸ Notarizing"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$EXPORT_DIR/Nib.app"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$EXPORT_DIR/Nib.app" "$ZIP"
fi

codesign --verify --deep --strict --verbose=2 "$EXPORT_DIR/Nib.app"
echo "✓ $ZIP"

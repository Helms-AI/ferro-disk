#!/bin/sh
# Package a built macOS app as a versioned disk image with a checksum file.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/FerroDisk.app"
OUT="$ROOT/dist/installer"
SIGNED=1

usage() {
  echo "Usage: scripts/package-dmg.sh [--app PATH] [--out DIR] [--unsigned]"
  echo "Packages an app that is already signed with Developer ID, notarizes it through Xcode and checks the result."
  echo "  --unsigned  Local test image only. Uses no signing key and contacts no service."
}
fail() { echo "ERROR: $*" >&2; exit 1; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --app) [ "$#" -gt 1 ] || fail "--app needs a path"; APP="$2"; shift 2 ;;
    --out) [ "$#" -gt 1 ] || fail "--out needs a folder"; OUT="$2"; shift 2 ;;
    --unsigned) SIGNED=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; fail "unknown option $1" ;;
  esac
done

field() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null; }
[ -f "$APP/Contents/Info.plist" ] || fail "no app at $APP. Build it with ./install.sh --package-only"
NAME="$(basename "$APP" .app)"
VERSION="$(field CFBundleShortVersionString || true)"
IDENTIFIER="$(field CFBundleIdentifier || true)"
printf '%s\n' "$VERSION" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' || fail "the app needs a three-part version"
[ -n "$IDENTIFIER" ] || fail "the app has no bundle identifier"
LEAF="$NAME-$VERSION-macos-arm64.dmg"
DMG="$OUT/$LEAF"
[ ! -e "$DMG" ] || fail "$DMG already exists"
[ ! -e "$OUT/SHA256SUMS.txt" ] || fail "$OUT/SHA256SUMS.txt already exists"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/image"

if [ "$SIGNED" -eq 1 ]; then
  REPORT="$(codesign -dvv "$APP" 2>&1 || true)"
  IDENTITY="$(printf '%s\n' "$REPORT" | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p' | head -n 1)"
  TEAM="$(printf '%s\n' "$REPORT" | sed -n 's/^TeamIdentifier=//p')"
  [ -n "$IDENTITY" ] || fail "sign the app with a Developer ID Application identity first"
  codesign --verify --deep --strict "$APP"

  ARCHIVE="$STAGE/$NAME.xcarchive"
  mkdir -p "$ARCHIVE/Products/Applications"
  ditto "$APP" "$ARCHIVE/Products/Applications/$NAME.app"
  plutil -create xml1 "$ARCHIVE/Info.plist"
  plutil -insert ArchiveVersion -integer 2 "$ARCHIVE/Info.plist"
  plutil -insert Name -string "$NAME" "$ARCHIVE/Info.plist"
  plutil -insert SchemeName -string "$NAME" "$ARCHIVE/Info.plist"
  plutil -insert CreationDate -date "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$ARCHIVE/Info.plist"
  plutil -insert ApplicationProperties -dictionary "$ARCHIVE/Info.plist"
  plutil -insert ApplicationProperties.ApplicationPath -string "Applications/$NAME.app" "$ARCHIVE/Info.plist"
  plutil -insert ApplicationProperties.Architectures -json '["arm64"]' "$ARCHIVE/Info.plist"
  plutil -insert ApplicationProperties.CFBundleIdentifier -string "$IDENTIFIER" "$ARCHIVE/Info.plist"
  plutil -insert ApplicationProperties.CFBundleShortVersionString -string "$VERSION" "$ARCHIVE/Info.plist"
  plutil -insert ApplicationProperties.CFBundleVersion -string "$(field CFBundleVersion || echo 1)" "$ARCHIVE/Info.plist"
  plutil -insert ApplicationProperties.SigningIdentity -string "$IDENTITY" "$ARCHIVE/Info.plist"
  plutil -insert ApplicationProperties.Team -string "$TEAM" "$ARCHIVE/Info.plist"
  OPTIONS="$STAGE/ExportOptions.plist"
  plutil -create xml1 "$OPTIONS"
  plutil -insert destination -string upload "$OPTIONS"
  plutil -insert method -string developer-id "$OPTIONS"
  plutil -insert signingCertificate -string "Developer ID Application" "$OPTIONS"
  plutil -insert signingStyle -string manual "$OPTIONS"
  plutil -insert teamID -string "$TEAM" "$OPTIONS"

  echo "Sending $NAME $VERSION to Apple for notarization..."
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates
  tries=0
  until xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$STAGE/notarized" >/dev/null 2>&1 \
    && [ -d "$STAGE/notarized/$NAME.app" ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 40 ] || fail "Apple did not return a notarized app within 10 minutes"
    rm -rf "$STAGE/notarized"
    sleep 15
  done
  READY="$STAGE/notarized/$NAME.app"
  codesign --verify --deep --strict "$READY"
  xcrun stapler validate "$READY"
  spctl --assess --type execute --verbose=2 "$READY"
else
  echo "Local test image: not signed or notarized. Do not publish it."
  READY="$APP"
fi

ditto "$READY" "$STAGE/image/$NAME.app"
ln -s /Applications "$STAGE/image/Applications"
# hdiutil can fail briefly while the system still holds a volume, so retry and keep its error visible.
tries=1
until hdiutil create -ov -volname "$NAME $VERSION" -srcfolder "$STAGE/image" -format UDZO "$STAGE/$LEAF" >/dev/null; do
  [ "$tries" -lt 3 ] || fail "could not create the disk image"
  tries=$((tries + 1))
  sleep 3
done
if [ "$SIGNED" -eq 1 ]; then
  codesign --force --timestamp --sign "$IDENTITY" "$STAGE/$LEAF"
  codesign --verify --strict "$STAGE/$LEAF"
fi
hdiutil verify "$STAGE/$LEAF" >/dev/null 2>&1 || fail "the disk image is damaged"
mkdir -p "$OUT"
mv -n "$STAGE/$LEAF" "$DMG"
(cd "$OUT" && shasum -a 256 "$LEAF" > SHA256SUMS.txt)
echo "$DMG"

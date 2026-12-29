#!/usr/bin/env bash
set -euo pipefail

# FerroDisk Universal Installer
# Builds/packages FerroDisk.app, optionally installs into /Applications, and ALWAYS installs
# + registers ferrodisk-mcp across every detected AI coding harness by default.

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_DIR="$ROOT_DIR/macos-swiftui"
APP_BUNDLE="$ROOT_DIR/dist/FerroDisk.app"
SKIP_BUILD=0
INSTALL_APPLICATIONS=0
SIGN_IDENTITY="${FERRO_CODESIGN_IDENTITY:--}"

for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    --applications) INSTALL_APPLICATIONS=1 ;;
    --help|-h)
      echo "Usage: ./install.sh [--skip-build] [--applications]"
      echo "Env: FERRO_CODESIGN_IDENTITY (defaults to ad-hoc '-')"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "Building FerroDisk and ferrodisk-mcp (Release)..."
  (cd "$PKG_DIR" && swift build -c release -Xswiftc -warnings-as-errors)
fi

REL_DIR="$PKG_DIR/.build/release"
if [[ ! -x "$REL_DIR/FerroDisk" || ! -x "$REL_DIR/ferrodisk-mcp" ]]; then
  echo "Missing release binaries in $REL_DIR" >&2
  exit 1
fi

echo "Packaging $APP_BUNDLE..."
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$REL_DIR/FerroDisk" "$APP_BUNDLE/Contents/MacOS/FerroDisk"
cp "$REL_DIR/ferrodisk-mcp" "$APP_BUNDLE/Contents/Resources/ferrodisk-mcp"
rm -rf "$APP_BUNDLE/Contents/Resources/FerroDisk_FerroDisk.bundle"
cp -R "$REL_DIR/FerroDisk_FerroDisk.bundle" "$APP_BUNDLE/Contents/Resources/FerroDisk_FerroDisk.bundle"
chmod +x "$APP_BUNDLE/Contents/MacOS/FerroDisk" "$APP_BUNDLE/Contents/Resources/ferrodisk-mcp"

echo "Signing $APP_BUNDLE (identity: $SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ "$INSTALL_APPLICATIONS" -eq 1 ]]; then
  echo "Installing to /Applications/FerroDisk.app..."
  rm -rf "/Applications/FerroDisk.app"
  cp -R "$APP_BUNDLE" "/Applications/FerroDisk.app"
fi

echo "Installing and registering ferrodisk-mcp across all detected harnesses..."
"$APP_BUNDLE/Contents/Resources/ferrodisk-mcp" install
echo "Done."

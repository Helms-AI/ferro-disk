#!/usr/bin/env bash
set -euo pipefail

# FerroDisk Universal Installer
# By default, package and sign FerroDisk.app and register ferrodisk-mcp.
# --package-only stops after assembling the local app bundle.

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_DIR="$ROOT_DIR/macos-swiftui"
APP_BUNDLE="$ROOT_DIR/dist/FerroDisk.app"
SKIP_BUILD=0
INSTALL_APPLICATIONS=0
PACKAGE_ONLY=0

for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    --package-only) PACKAGE_ONLY=1 ;;
    --applications) INSTALL_APPLICATIONS=1 ;;
    --help|-h)
      echo "Usage: ./install.sh [--skip-build] [--package-only | --applications]"
      echo "  --package-only  Assemble the app without signing, installing or registering helpers"
      echo "Env: FERRO_CODESIGN_IDENTITY (auto-detects Developer ID Application, falls back to ad-hoc '-')"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

if [[ "$PACKAGE_ONLY" -eq 1 && "$INSTALL_APPLICATIONS" -eq 1 ]]; then
  echo "Choose either --package-only or --applications." >&2
  exit 2
fi

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "Building FerroDisk, ferrodisk-mcp, ferrodisk-sentinel, and ferrodisk-indexer (Release)..."
  (cd "$PKG_DIR" && swift build -j 2 -c release -Xswiftc -warnings-as-errors)
fi

REL_DIR="$PKG_DIR/.build/release"
if [[ ! -x "$REL_DIR/FerroDisk" || ! -x "$REL_DIR/ferrodisk-mcp" || ! -x "$REL_DIR/ferrodisk-sentinel" || ! -x "$REL_DIR/ferrodisk-indexer" ]]; then
  echo "Missing release binaries in $REL_DIR" >&2
  exit 1
fi

THEME_BUNDLE="ferro-ui_FerroUIThemeKit.bundle"
if [[ ! -s "$REL_DIR/$THEME_BUNDLE/Contents/Resources/theme.wasm" && ! -s "$REL_DIR/$THEME_BUNDLE/theme.wasm" ]]; then
  echo "Missing theme.wasm in $REL_DIR/$THEME_BUNDLE" >&2
  exit 1
fi

echo "Packaging $APP_BUNDLE..."
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Library/LaunchAgents"
if [[ -f "$ROOT_DIR/Info.plist" ]]; then
  cp "$ROOT_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
fi
cp "$REL_DIR/FerroDisk" "$APP_BUNDLE/Contents/MacOS/FerroDisk"
cp "$REL_DIR/ferrodisk-mcp" "$APP_BUNDLE/Contents/Resources/ferrodisk-mcp"
cp "$REL_DIR/ferrodisk-sentinel" "$APP_BUNDLE/Contents/Resources/ferrodisk-sentinel"
cp "$REL_DIR/ferrodisk-indexer" "$APP_BUNDLE/Contents/Resources/ferrodisk-indexer"
cp "$ROOT_DIR"/LaunchAgents/ai.helms.ferrodisk.*.plist "$APP_BUNDLE/Contents/Library/LaunchAgents/"
for bundle in FerroDisk_FerroDisk.bundle "$THEME_BUNDLE"; do
  rm -rf "$APP_BUNDLE/Contents/Resources/$bundle"
  cp -R "$REL_DIR/$bundle" "$APP_BUNDLE/Contents/Resources/$bundle"
done
if [[ -d "$ROOT_DIR/rules/filesystem/macos" ]]; then
  rm -rf "$APP_BUNDLE/Contents/Resources/rules/filesystem/macos"
  mkdir -p "$APP_BUNDLE/Contents/Resources/rules/filesystem"
  cp -R "$ROOT_DIR/rules/filesystem/macos" "$APP_BUNDLE/Contents/Resources/rules/filesystem/macos"
fi
if [[ -d "$ROOT_DIR/sentinel-profiles" ]]; then
  rm -rf "$APP_BUNDLE/Contents/Resources/sentinel-profiles"
  cp -R "$ROOT_DIR/sentinel-profiles" "$APP_BUNDLE/Contents/Resources/sentinel-profiles"
fi
if [[ -d "$ROOT_DIR/sentinel-recipes" ]]; then
  rm -rf "$APP_BUNDLE/Contents/Resources/sentinel-recipes"
  cp -R "$ROOT_DIR/sentinel-recipes" "$APP_BUNDLE/Contents/Resources/sentinel-recipes"
fi
ICON_PNG="$PKG_DIR/Sources/FerroDisk/Resources/ferro-icon-512.png"
if [[ -f "$ICON_PNG" && ! -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]] && command -v sips >/dev/null && command -v iconutil >/dev/null; then
  ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET_DIR"
  for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$ICON_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    if [[ "$sz2" -le 512 ]]; then
      sips -z "$sz2" "$sz2" "$ICON_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
    fi
  done
  iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
  rm -rf "$(dirname "$ICONSET_DIR")"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/FerroDisk" "$APP_BUNDLE/Contents/Resources/ferrodisk-indexer" "$APP_BUNDLE/Contents/Resources/ferrodisk-mcp" "$APP_BUNDLE/Contents/Resources/ferrodisk-sentinel"

if [[ "$PACKAGE_ONLY" -eq 1 ]]; then
  exit 0
fi

if [[ -z "${FERRO_CODESIGN_IDENTITY+x}" ]]; then
  DETECTED_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/ { print $2; exit }' || true)"
  SIGN_IDENTITY="${DETECTED_ID:--}"
else
  SIGN_IDENTITY="$FERRO_CODESIGN_IDENTITY"
fi
echo "Signing $APP_BUNDLE (identity: $SIGN_IDENTITY)..."
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/Resources/ferrodisk-mcp"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/Resources/ferrodisk-sentinel"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/Resources/ferrodisk-indexer"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/MacOS/FerroDisk"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
  codesign --force --deep --sign "-" "$APP_BUNDLE"
fi
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ "$INSTALL_APPLICATIONS" -eq 1 ]]; then
  echo "Installing to /Applications/FerroDisk.app..."
  rm -rf "/Applications/FerroDisk.app"
  cp -R "$APP_BUNDLE" "/Applications/FerroDisk.app"
fi

echo "Installing and registering ferrodisk-mcp across all detected harnesses..."
"$APP_BUNDLE/Contents/Resources/ferrodisk-mcp" install
if [[ "$SIGN_IDENTITY" != "-" && -x "$HOME/.local/bin/ferrodisk-mcp" ]]; then
  codesign --verify --strict "$HOME/.local/bin/ferrodisk-mcp"
fi
echo "Done."

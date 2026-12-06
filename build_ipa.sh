#!/bin/bash
# Builds an unsigned "Amethyst Music.ipa" (no Apple Developer Program needed).
# Sideload it with AltStore, SideStore, Sideloadly or TrollStore, which re-sign it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
OUT="${1:-$SCRIPT_DIR/Amethyst Music.ipa}"

echo "=== Building Amethyst Music (Release, iphoneos, unsigned) ==="
rm -rf "$BUILD_DIR"
xcodebuild \
  -project "$SCRIPT_DIR/AmethystMusic.xcodeproj" \
  -scheme AmethystMusic \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$BUILD_DIR/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build | grep -E "error:|warning: |BUILD" || true

APP="$BUILD_DIR/DerivedData/Build/Products/Release-iphoneos/AmethystMusic.app"
[ -d "$APP" ] || { echo "❌ Build failed: .app not found"; exit 1; }

mkdir -p "$BUILD_DIR/Payload"
cp -R "$APP" "$BUILD_DIR/Payload/Amethyst Music.app"
rm -f "$OUT"
(cd "$BUILD_DIR" && zip -qry "$OUT" Payload)
rm -rf "$BUILD_DIR/Payload"

echo "🎉 IPA created: $OUT"
ls -lh "$OUT"

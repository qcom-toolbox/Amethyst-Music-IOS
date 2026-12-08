#!/bin/bash
# Builds an unsigned "Amethyst Music Legacy.ipa" for iOS 7.0 – 14.x (no Apple Developer Program
# needed; AltStore / Sideloadly / TrollStore / a jailbreak re-sign it).
#
# Current Xcode refuses deployment targets below iOS 15, so this script drives clang, ld and
# ibtool directly. The result is arm64-only: iPhone 5s / iPad Air / iPad mini 2 and newer.
# 32-bit devices (iPhone 4S, 5, 5c, iPad 2–4) need an armv7 slice, which only an old Xcode
# (7.3–10, on an old macOS) can produce: open AmethystMusicLegacy.xcodeproj there and Archive.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC="$ROOT/AmethystMusic/Sources"
RES="$ROOT/AmethystMusic/Resources"
WEBP="$ROOT/AmethystMusic/ThirdParty/libwebp"
BUILD="$ROOT/build/ipa"
OUT="${1:-$ROOT/Amethyst Music Legacy.ipa}"
NAME="AmethystMusicLegacy"
BUNDLE_ID="${BUNDLE_ID:-com.amethyst-music.ios}"
MIN_OS=7.0
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
TARGET="arm64-apple-ios$MIN_OS"

rm -rf "$BUILD"
APP="$BUILD/Payload/Amethyst Music.app"
mkdir -p "$BUILD/obj" "$APP"

echo "=== Compiling (target $TARGET) ==="
find "$SRC" -name '*.m' | while read -r f; do
  xcrun clang -c -O2 -fobjc-arc -x objective-c -target "$TARGET" -isysroot "$SDK" \
    -include "$SRC/AMPrefix.pch" -I"$SRC" -I"$SRC/Core" -I"$SRC/Player" -I"$SRC/UI" -I"$WEBP" \
    -Wno-deprecated-declarations -Wno-unguarded-availability -Wno-unguarded-availability-new \
    "$f" -o "$BUILD/obj/$(basename "${f%.m}").o"
done

# libwebp decoder (scalar C): the server's covers are WebP, which UIImage can't decode before iOS 14.
find "$WEBP/src" -name '*.c' | while read -r f; do
  xcrun clang -c -O2 -x c -target "$TARGET" -isysroot "$SDK" -DHAVE_CONFIG_H -I"$WEBP" \
    "$f" -o "$BUILD/obj/webp_$(basename "${f%.c}").o"
done

echo "=== Linking ==="
# No -fobjc-arc here: it would pull in libarclite, which only pre-iOS 5 targets need.
xcrun clang -target "$TARGET" -isysroot "$SDK" "$BUILD"/obj/*.o -lobjc -Wl,-dead_strip_dylibs -Wl,-dead_strip \
  -framework UIKit -framework Foundation -framework AVFoundation -framework MediaPlayer -framework CoreMedia \
  -framework AudioToolbox -framework Security -framework SystemConfiguration -framework CoreImage \
  -framework CoreGraphics -framework QuartzCore -framework MobileCoreServices -weak_framework MediaToolbox \
  -o "$APP/$NAME"
xcrun strip -x "$APP/$NAME"

# Guard: old iOS must be able to load it.
if ! otool -l "$APP/$NAME" | grep -q LC_VERSION_MIN_IPHONEOS; then echo "❌ binary has no LC_VERSION_MIN_IPHONEOS"; exit 1; fi
if otool -L "$APP/$NAME" | grep -qE '@rpath|libswift'; then
  echo "❌ binary links a Swift/rpath dylib that iOS 7–12 lack:"; otool -L "$APP/$NAME" | grep -E '@rpath|libswift'; exit 1
fi

echo "=== Resources ==="
cp "$RES"/Icons/*.png "$RES"/AppIcon/*.png "$RES"/Default*.png "$APP/"
for l in "$RES"/Localization/*.lproj; do cp -R "$l" "$APP/"; done
xcrun ibtool --errors --warnings --target-device iphone --target-device ipad --minimum-deployment-target 8.0 \
  --compile "$APP/LaunchScreen.storyboardc" "$RES/LaunchScreen.storyboard"

PLIST="$APP/Info.plist"
sed -e "s/\$(EXECUTABLE_NAME)/$NAME/" -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/" "$ROOT/AmethystMusic/Info.plist" > "$PLIST"
/usr/libexec/PlistBuddy -c "Set :MinimumOSVersion $MIN_OS" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :UIRequiredDeviceCapabilities:0 arm64" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleSupportedPlatforms array" -c "Add :CFBundleSupportedPlatforms:0 string iPhoneOS" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :UIDeviceFamily array" -c "Add :UIDeviceFamily:0 integer 1" -c "Add :UIDeviceFamily:1 integer 2" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :DTPlatformName string iphoneos" "$PLIST"
plutil -convert binary1 "$PLIST"
printf 'APPL????' > "$APP/PkgInfo"

rm -f "$OUT"
(cd "$BUILD" && zip -qry "$OUT" Payload)
echo "🎉 IPA created: $OUT"
ls -lh "$OUT"

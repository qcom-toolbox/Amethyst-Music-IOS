#!/bin/bash
# Builds an unsigned "Amethyst Music Native.ipa": a 32-bit (armv7) build for iOS 7.0 – 10.x with a
# stock-UIKit interface, for iPhone 4S / 5 / 5c, iPad 2–4, iPad mini 1 and iPod touch 5.
# (64-bit devices on iOS 7–14 use AmethystMusic-Legacy instead.)
#
# Today's Xcode cannot target armv7, so this script drives clang and ld itself:
#   * code is compiled for armv7 / iOS 7.0 against the current SDK's headers, as ARM (not Thumb)
#     code: the current linker drops the Thumb bit on armv7 entry points and method IMPs, and
#     Thumb code then crashes at launch;
#   * it is linked against an SDK that still carries armv7 .tbd stubs (THEOS_SDK, default
#     ~/theos/sdks/iPhoneOS16.5.sdk — https://github.com/theos/sdks);
#   * ldid gives it an ad-hoc signature that sideloaders / AppSync replace.
#
# AM_SIM=1 builds an arm64 iOS Simulator app instead (build/sim/…app), for trying the UI.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC="$ROOT/AmethystMusic/Sources"
RES="$ROOT/AmethystMusic/Resources"
WEBP="$ROOT/AmethystMusic/ThirdParty/libwebp"
NAME="AmethystMusicNative"
BUNDLE_ID="${BUNDLE_ID:-com.amethyst-music.ios}"
CLANG="$(xcrun --find clang)"
FRAMEWORKS=(-framework UIKit -framework Foundation -framework AVFoundation -framework MediaPlayer
  -framework CoreMedia -framework AudioToolbox -framework Security -framework SystemConfiguration
  -framework CoreImage -framework CoreGraphics -framework QuartzCore -framework MobileCoreServices
  -framework CFNetwork -weak_framework MediaToolbox)

compile_all() {  # <objdir> <clang args…>
  local obj="$1"; shift
  mkdir -p "$obj"
  local pids=() f
  while read -r f; do
    "$CLANG" -c -O2 -fobjc-arc -x objective-c "$@" \
      -include "$SRC/AMPrefix.pch" -I"$SRC" -I"$SRC/Core" -I"$SRC/Player" -I"$SRC/UI" -I"$WEBP" \
      -Wno-deprecated-declarations -Wno-unguarded-availability -Wno-unguarded-availability-new \
      "$f" -o "$obj/$(basename "${f%.m}").o" & pids+=($!)
  done < <(find "$SRC" -name '*.m')
  # libwebp decoder (scalar C): the server's covers are WebP, which UIImage can't decode before iOS 14.
  while read -r f; do
    "$CLANG" -c -O2 -x c "$@" -DHAVE_CONFIG_H -I"$WEBP" "$f" -o "$obj/webp_$(basename "${f%.c}").o" & pids+=($!)
  done < <(find "$WEBP/src" -name '*.c')
  local fail=0 p; for p in "${pids[@]}"; do wait "$p" || fail=1; done
  [[ $fail == 0 ]] || { echo "❌ compile failed"; exit 1; }
}

resources() {  # <app>
  local app="$1"
  cp "$RES"/Icons/*.png "$RES"/AppIcon/*.png "$RES"/Default*.png "$app/"
  for l in "$RES"/Localization/*.lproj; do cp -R "$l" "$app/"; done
  xcrun ibtool --errors --warnings --target-device iphone --target-device ipad --minimum-deployment-target 8.0 \
    --compile "$app/LaunchScreen.storyboardc" "$RES/LaunchScreen.storyboard"
}

plist() {  # <app> <min os> <platform> <arch capability>
  local p="$1/Info.plist" pb=/usr/libexec/PlistBuddy
  sed -e "s/\$(EXECUTABLE_NAME)/$NAME/" -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/" "$ROOT/AmethystMusic/Info.plist" > "$p"
  $pb -c "Set :MinimumOSVersion $2" "$p"
  $pb -c "Set :UIRequiredDeviceCapabilities:0 $4" "$p"
  $pb -c "Add :CFBundleSupportedPlatforms array" -c "Add :CFBundleSupportedPlatforms:0 string $3" "$p"
  $pb -c "Add :UIDeviceFamily array" -c "Add :UIDeviceFamily:0 integer 1" -c "Add :UIDeviceFamily:1 integer 2" "$p"
  $pb -c "Add :DTPlatformName string $(echo "$3" | tr 'A-Z' 'a-z')" "$p"
  # Stock look: dark status bar text on the white navigation bars.
  $pb -c "Set :UIStatusBarStyle UIStatusBarStyleDefault" "$p"
  plutil -convert binary1 "$p"
  printf 'APPL????' > "$1/PkgInfo"
}

# ---------------------------------------------------------------------------------------------
if [[ "${AM_SIM:-0}" == 1 ]]; then
  BUILD="$ROOT/build/sim"
  APP="$BUILD/Amethyst Music Native.app"
  rm -rf "$BUILD"; mkdir -p "$APP"
  SIMSDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  T=arm64-apple-ios13.0-simulator
  echo "=== Simulator build ($T) ==="
  compile_all "$BUILD/obj" -target $T -isysroot "$SIMSDK"
  "$CLANG" -target $T -isysroot "$SIMSDK" "$BUILD"/obj/*.o -lobjc "${FRAMEWORKS[@]}" -o "$APP/$NAME"
  resources "$APP"
  plist "$APP" 13.0 iPhoneSimulator arm64
  codesign -f -s - "$APP" >/dev/null 2>&1
  echo "🎉 $APP"
  exit 0
fi

OUT="${1:-$ROOT/Amethyst Music Native.ipa}"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
THEOS_SDK="${THEOS_SDK:-$HOME/theos/sdks/iPhoneOS16.5.sdk}"
[[ -f "$THEOS_SDK/usr/lib/libobjc.A.tbd" ]] || { echo "❌ no armv7 iPhoneOS SDK at $THEOS_SDK (set THEOS_SDK)"; exit 1; }
command -v ldid >/dev/null || { echo "❌ ldid not found (brew install ldid)"; exit 1; }
MIN_OS=7.0
TARGET="armv7-apple-ios$MIN_OS"
BUILD="$ROOT/build/ipa"
APP="$BUILD/Payload/Amethyst Music.app"
rm -rf "$BUILD"; mkdir -p "$APP"

echo "=== Compiling (target $TARGET, ARM mode) ==="
compile_all "$BUILD/obj" -target "$TARGET" -isysroot "$SDK" -marm

echo "=== Linking ==="
# No -fobjc-arc here: it would pull in libarclite, which only pre-iOS 5 targets need.
"$CLANG" -target "$TARGET" -isysroot "$THEOS_SDK" "$BUILD"/obj/*.o -lobjc \
  -Wl,-no_adhoc_codesign -Wl,-dead_strip -Wl,-dead_strip_dylibs "${FRAMEWORKS[@]}" -o "$APP/$NAME"
xcrun strip -x "$APP/$NAME"

# Guards: old iOS must be able to load it.
lipo -info "$APP/$NAME" | grep -q 'armv7$' || { echo "❌ not an armv7 binary"; lipo -info "$APP/$NAME"; exit 1; }
otool -l "$APP/$NAME" | grep -q LC_VERSION_MIN_IPHONEOS || { echo "❌ no LC_VERSION_MIN_IPHONEOS"; exit 1; }
if otool -l "$APP/$NAME" | grep -q LC_DYLD_CHAINED_FIXUPS; then echo "❌ chained fixups (iOS 13.4+ only)"; exit 1; fi
if otool -L "$APP/$NAME" | grep -qE '@rpath|libswift'; then echo "❌ Swift/rpath dylib linked"; exit 1; fi

echo "=== Resources ==="
resources "$APP"
plist "$APP" $MIN_OS iPhoneOS armv7
ldid -S "$APP/$NAME"

rm -f "$OUT"
(cd "$BUILD" && zip -qry "$OUT" Payload)
echo "🎉 IPA created: $OUT"
ls -lh "$OUT"

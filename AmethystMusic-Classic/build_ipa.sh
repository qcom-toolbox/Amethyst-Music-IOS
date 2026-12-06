#!/bin/bash
# Builds an unsigned "Amethyst Music Classic.ipa" for iPhone OS 2.0 – iOS 6.1 (armv6 + armv7:
# iPhone 2G/3G/3GS/4/4S/5, iPod touch 1–5, iPad 1–4). It installs on a jailbroken device
# (AppSync, or ldid's fake signature which this script adds), or re-signed for iOS 5–6.
#
# Today's Xcode cannot target anything that old, so this script drives clang and ld itself:
#   * code is compiled for iOS 2.0 (so every newer API is weak-imported) against the current SDK's
#     headers, with Sources/Compat providing ARC, blocks, GCD and the APIs iOS 2–6 lack;
#   * ld refuses armv6 and anything below iOS 5.0, so armv6 objects are relabelled armv7, each
#     slice is linked for iOS 5.0 against a stub SDK (the iPhoneOS 16.5 .tbd files, which still
#     list 32-bit ARM, with armv6 added), and tools/machofix.py makes the result loadable by the
#     dyld of iPhone OS 2.x/3.0 and restores the armv6 CPU subtype;
#   * ldid adds the ad-hoc signature that jailbroken iOS 2+ checks.
#
# Needs: Xcode, an iPhoneOS SDK with armv7 .tbd files (THEOS_SDK, default ~/theos/sdks/iPhoneOS16.5.sdk,
# e.g. from github.com/theos/sdks), ldid, python3.
#
# AM_SIM=1 builds an arm64 simulator .app instead (build/sim), for testing the UI on a current
# simulator with AM_CLASSIC_RUNTIME=0.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC="$ROOT/AmethystMusic/Sources"
RES="$ROOT/AmethystMusic/Resources"
NAME="AmethystMusicClassic"
BUNDLE_ID="${BUNDLE_ID:-com.amethyst-music.ios}"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
THEOS_SDK="${THEOS_SDK:-$HOME/theos/sdks/iPhoneOS16.5.sdk}"
CLANG="$(xcrun --find clang)"
INCLUDES=(-I"$SRC" -I"$SRC/Compat" -I"$SRC/Core" -I"$SRC/Player" -I"$SRC/UI")
WARN=(-Wno-deprecated-declarations -Wno-unguarded-availability -Wno-unguarded-availability-new
      -Wno-objc-property-no-attribute -Wno-nullability-completeness)

sources() { find "$SRC" \( -name '*.m' -o -name '*.c' \) | sort; }
objname() { local f="${1#$SRC/}"; echo "${f//\//_}" | sed 's/\.[mc]$/.o/'; }

compile_all() {  # <objdir> <clang args…>
  local dir="$1"; shift
  mkdir -p "$dir"
  local pids=() f
  for f in $(sources); do
    local lang=objective-c arc=-fobjc-arc
    [[ "$f" == *.c ]] && lang=c
    [[ "$(basename "$f")" == AMRuntime.m ]] && arc="-fno-objc-arc -fno-objc-convert-messages-to-runtime-calls"
    "$CLANG" -c -Os -x "$lang" $arc "$@" -include "$SRC/AMPrefix.pch" "${INCLUDES[@]}" "${WARN[@]}" \
      "$f" -o "$dir/$(objname "$f")" &
    pids+=($!)
    if (( ${#pids[@]} >= 8 )); then wait "${pids[0]}"; pids=("${pids[@]:1}"); fi
  done
  local failed=0 p
  for p in "${pids[@]}"; do wait "$p" || failed=1; done
  return $failed
}

resources() {  # <app dir> <classic: 1|0>
  local app="$1" classic="$2" f
  cp "$RES"/Icons/*.png "$RES"/AppIcon/*.png "$RES"/Default*.png "$app/"
  for l in "$RES"/Localization/*.lproj; do cp -R "$l" "$app/"; done
  if [[ "$classic" == 1 ]]; then
    # iPhone OS 2–3 has no @2x lookup: give every image a 1x version.
    for f in "$app"/*@2x.png; do
      local one="${f%@2x.png}.png"
      [[ -e "$one" ]] && continue
      local w h
      w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/{print $2}')
      h=$(sips -g pixelHeight "$f" | awk '/pixelHeight/{print $2}')
      sips -z $((h / 2)) $((w / 2)) "$f" --out "$one" >/dev/null
    done
    rm -f "$app"/*@3x.png
    # Pre-iOS 7 icon names: Icon (57), Icon@2x (114), Icon-72 (iPad), Icon-72@2x, Icon-Small (29).
    local big="$RES/AppIcon/Icon-60@3x.png"
    sips -z 57 57 "$big" --out "$app/Icon.png" >/dev/null
    sips -z 114 114 "$big" --out "$app/Icon@2x.png" >/dev/null
    sips -z 72 72 "$big" --out "$app/Icon-72.png" >/dev/null
    sips -z 144 144 "$big" --out "$app/Icon-72@2x.png" >/dev/null
    sips -z 29 29 "$big" --out "$app/Icon-Small.png" >/dev/null
    sips -z 58 58 "$big" --out "$app/Icon-Small@2x.png" >/dev/null
    sips -z 480 320 "$RES/Default@2x.png" --out "$app/Default.png" >/dev/null
    # Old Foundation reads binary-plist .strings most reliably.
    for f in "$app"/*.lproj/*.strings; do plutil -convert binary1 "$f"; done
  else
    xcrun ibtool --errors --warnings --target-device iphone --target-device ipad --minimum-deployment-target 13.0 \
      --compile "$app/LaunchScreen.storyboardc" "$RES/LaunchScreen.storyboard"
  fi
  printf 'APPL????' > "$app/PkgInfo"
}

plist() {  # <app dir> <min os> <platform>
  local p="$1/Info.plist" pb=/usr/libexec/PlistBuddy
  sed -e "s/\$(EXECUTABLE_NAME)/$NAME/" -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/" "$ROOT/AmethystMusic/Info.plist" > "$p"
  $pb -c "Set :MinimumOSVersion $2" "$p"
  $pb -c "Delete :UIRequiredDeviceCapabilities" "$p"
  $pb -c "Add :CFBundleSupportedPlatforms array" -c "Add :CFBundleSupportedPlatforms:0 string $3" "$p"
  $pb -c "Add :UIDeviceFamily array" -c "Add :UIDeviceFamily:0 integer 1" -c "Add :UIDeviceFamily:1 integer 2" "$p"
  $pb -c "Add :CFBundleIconFile string Icon.png" "$p"
  $pb -c "Add :CFBundleIconFiles array" "$p"
  local i=0 n
  for n in Icon.png Icon@2x.png Icon-72.png Icon-72@2x.png Icon-Small.png Icon-Small@2x.png; do
    $pb -c "Add :CFBundleIconFiles:$i string $n" "$p"; i=$((i + 1))
  done
  # iOS 2–6 bar style; iOS 7+ asks the view controllers.
  $pb -c "Set :UIStatusBarStyle UIStatusBarStyleBlackOpaque" "$p"
  plutil -convert binary1 "$p"
}

# ---------------------------------------------------------------------------------------------
if [[ "${AM_SIM:-0}" == 1 ]]; then
  BUILD="$ROOT/build/sim"
  APP="$BUILD/Amethyst Music Classic.app"
  rm -rf "$BUILD"; mkdir -p "$APP"
  SIMSDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  T=arm64-apple-ios13.0-simulator
  echo "=== Simulator build ($T) ==="
  compile_all "$BUILD/obj" -target $T -isysroot "$SIMSDK" -DAM_CLASSIC_RUNTIME=0 -DOS_OBJECT_USE_OBJC=0
  "$CLANG" -target $T -isysroot "$SIMSDK" "$BUILD"/obj/*.o -lobjc \
    -framework UIKit -framework Foundation -framework AVFoundation -framework MediaPlayer -framework CoreMedia \
    -framework AudioToolbox -framework Security -framework SystemConfiguration -framework CoreImage \
    -framework CoreGraphics -framework QuartzCore -framework MobileCoreServices -framework MediaToolbox \
    -framework CFNetwork -o "$APP/$NAME"
  resources "$APP" 0
  plist "$APP" 13.0 iPhoneSimulator
  codesign -f -s - "$APP" >/dev/null 2>&1
  echo "🎉 $APP"
  exit 0
fi

OUT="${1:-$ROOT/Amethyst Music Classic.ipa}"
BUILD="$ROOT/build/ipa"
APP="$BUILD/Payload/Amethyst Music.app"
STUB="$ROOT/build/stubsdk"
command -v ldid >/dev/null || { echo "❌ ldid not found (brew install ldid)"; exit 1; }
[[ -f "$THEOS_SDK/usr/lib/libobjc.A.tbd" ]] || { echo "❌ no 32-bit iPhoneOS SDK at $THEOS_SDK (set THEOS_SDK)"; exit 1; }

if [[ ! -f "$STUB/.done2" ]]; then
  echo "=== Stub SDK from $(basename "$THEOS_SDK") ==="
  rm -rf "$STUB"; mkdir -p "$STUB"
  (cd "$THEOS_SDK" && find usr/lib System/Library/Frameworks -name '*.tbd' -not -path '*/Versions/*') |
    while read -r f; do
      mkdir -p "$STUB/$(dirname "$f")"
      sed 's/armv7-ios/armv6-ios, armv7-ios/g' "$THEOS_SDK/$f" > "$STUB/$f"
    done
  cp "$THEOS_SDK"/SDKSettings.* "$STUB/"
  python3 "$ROOT/tools/sdkmoves.py" gcc-tbd "$STUB"
  touch "$STUB/.done2"
fi

rm -rf "$BUILD"; mkdir -p "$APP"
STRONG=(Foundation UIKit CoreGraphics QuartzCore AudioToolbox MediaPlayer CFNetwork SystemConfiguration Security)
WEAK=(AVFoundation CoreMedia CoreImage MediaToolbox MobileCoreServices)
LINKFW=(); for f in "${STRONG[@]}"; do LINKFW+=(-framework "$f"); done
for f in "${WEAK[@]}"; do LINKFW+=(-weak_framework "$f"); done
SLICES=()
for ARCH in armv6 armv7; do
  echo "=== Compiling $ARCH ==="
  EXTRA=(); [[ $ARCH == armv6 ]] && EXTRA=(-marm)
  compile_all "$BUILD/obj-$ARCH" -target $ARCH-apple-ios2.0 -isysroot "$SDK" ${EXTRA[@]+"${EXTRA[@]}"} \
    -fobjc-runtime=ios-5.0 -DAM_CLASSIC_RUNTIME=1 -DOS_OBJECT_USE_OBJC=0 -fno-stack-protector -D_FORTIFY_SOURCE=0 \
    
  if [[ $ARCH == armv6 ]]; then  # ld no longer links armv6: label the objects armv7 (CPU_SUBTYPE_ARM_V7 = 9)
    for o in "$BUILD/obj-$ARCH"/*.o; do printf '\x09' | dd of="$o" bs=1 seek=8 count=1 conv=notrunc 2>/dev/null; done
  fi
  echo "=== Linking $ARCH ==="
  BIN="$BUILD/$NAME-$ARCH"
  "$CLANG" -target armv7-apple-ios5.0 -isysroot "$STUB" -nostartfiles -e start \
    -Wl,-no_adhoc_codesign -Wl,-dead_strip \
    -Wl,-alias,'_OBJC_CLASS_$___AMStackBlock',__NSConcreteStackBlock \
    -Wl,-alias,'_OBJC_CLASS_$___AMGlobalBlock',__NSConcreteGlobalBlock \
    -Wl,-alias,'_OBJC_CLASS_$___AMMallocBlock',__NSConcreteMallocBlock \
    "$BUILD/obj-$ARCH"/*.o -lgcc_s.1 -lobjc "${LINKFW[@]}" -o "$BIN"
  xcrun strip -x "$BIN"
  # Symbols that lived elsewhere on iPhone OS 2–4 go back there (libgcc_s, Foundation's NSURL…).
  python3 "$ROOT/tools/machofix.py" "$BIN" --min-os 2.0 $(python3 "$ROOT/tools/sdkmoves.py" rebinds "$STUB" "$BIN") $([[ $ARCH == armv6 ]] && echo --subtype armv6)
  SLICES+=("$BIN")
done
xcrun lipo -create "${SLICES[@]}" -output "$APP/$NAME"

echo "=== Checking imports ==="
# Anything newer than iPhone OS 2.0 must be weak; list strong imports from libraries that
# 2.0 does not have.
if otool -L "$APP/$NAME" | grep -qE '@rpath|libswift'; then echo "❌ Swift/rpath dylib linked"; exit 1; fi
otool -L -arch armv6 "$APP/$NAME" | tail -n +2

echo "=== Resources ==="
resources "$APP" 1
plist "$APP" 2.0 iPhoneOS
ldid -S "$APP/$NAME"

rm -f "$OUT"
(cd "$BUILD" && zip -qry "$OUT" Payload)
echo "🎉 IPA created: $OUT"
ls -lh "$OUT"

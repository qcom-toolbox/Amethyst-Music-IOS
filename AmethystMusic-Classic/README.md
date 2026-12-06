# Amethyst Music — Classic (iPhone OS 2.0 – iOS 6.1)

This is the Objective-C + UIKit port of Amethyst Music for the oldest iPhones, iPods and iPads. It
shares its code with the Legacy app (`../AmethystMusic-Legacy`, iOS 7–14) and runs it on iPhone
OS 2–6 through a compatibility layer in `AmethystMusic/Sources/Compat`. Where the system is too old
for a feature, that feature falls back to something simpler or is hidden.

## Install

`Amethyst Music Classic.ipa` is a universal armv6 + armv7 binary with an ldid ad-hoc signature:
- **Devices:** iPhone 2G/3G/3GS/4/4S/5, iPod touch 1–5, iPad 1–4.
- **Jailbroken devices:** install it with AppSync (or put the `.app` in `/Applications`).
- **iOS 5–6 without a jailbreak:** it can be re-signed with a developer certificate.

The bundle ID is the same as the other apps: `com.amethyst-music.ios`.

**Server:** iPhone OS 2–4 can't connect to modern HTTPS servers (no TLS 1.2, no SNI). Give the
app the server's plain `http://` address. iOS 5–6 support TLS 1.2 but not 1.3.

## Building

```bash
./build_ipa.sh
```

Requirements:
- Xcode.
- `ldid`.
- `python3`.
- An iPhoneOS SDK whose `.tbd` files still list 32-bit ARM. The default is
  `~/theos/sdks/iPhoneOS16.5.sdk` from [theos/sdks](https://github.com/theos/sdks); set
  `THEOS_SDK=` to use another.

Current Xcode can't build for anything this old, so the script does each step itself:

1. **Compiles** every file for `armv6/armv7-apple-ios2.0` against the current SDK's headers. That
   target makes every newer API a weak import. The flags are `-fobjc-runtime=ios-5.0 -fobjc-arc`.
2. **Links each slice as armv7 for iOS 5.0**, the oldest target today's `ld` accepts, against a stub
   SDK. The stub is the 16.5 `.tbd` files with armv6 added, plus a generated `libgcc_s.1.tbd`.
   armv6 objects are relabelled armv7 first, because `ld` refuses armv6. `AMStart.c` is the entry
   point, standing in for `crt1.o`, which current SDKs don't ship for 32-bit ARM.
3. **`tools/machofix.py`** makes each slice loadable by the dyld of iPhone OS 2.x/3.0, which
   predates compressed binding info:
   - it writes external relocations and `N_WEAK_REF` flags from the bind opcodes;
   - it demotes `LC_DYLD_INFO_ONLY`;
   - it lowers the dylib compatibility versions and sets the minimum OS to 2.0;
   - it restores the armv6 CPU subtype.

   `tools/sdkmoves.py` reads the SDK's `$ld$add`/`$ld$hide` markers. It rebinds symbols that lived
   in another library on iPhone OS 2–4: `NSURL` was in Foundation, and the compiler runtime was
   in `libgcc_s`.
4. **`lipo`, then `ldid -S`**, then the resources:
   - 1x copies of every @2x image, since iPhone OS 2–3 has no @2x lookup;
   - pre-iOS 7 icon names (`Icon.png`, `Icon@2x.png`, `Icon-72.png`, …) and `Default.png`;
   - binary-plist `.strings` files.

`AM_SIM=1 ./build_ipa.sh` builds an arm64 simulator app instead (`build/sim`). It has the same
code with `AM_CLASSIC_RUNTIME=0`, for testing the UI on a current simulator.

### Test switches (environment variables)

| Variable | Effect |
|---|---|
| `AM_FORCE_OWN_RUNTIME=1` | ARC, weak references, associated objects and blocks use the built-in implementation instead of the system's |
| `AM_FORCE_NO_GCD=1` | GCD calls take the NSThread / performSelector fallback |
| `AM_FORCE_OWN_JSON=1` | the built-in JSON parser instead of NSJSONSerialization |
| `AM_FORCE_AUDIOQUEUE=1` | the AudioQueue streamer (iPhone OS 2–3 playback) instead of AVPlayer |

## The compatibility layer (`Sources/Compat`)

| File | What it provides |
|---|---|
| `AMRuntime.m` | ARC entry points, zeroing weak references, associated objects, and the blocks runtime with its block classes. Each one forwards to the system where it exists (libobjc on iOS 5+, libSystem blocks on iOS 4+). Built without ARC. |
| `AMClassicSupport.m` | GCD wrappers with NSThread fallbacks, `dispatch_once`, image contexts, template-image tinting, `NSCache` stand-in, tap handling without gesture recognizers |
| `AMNet.m` | JSON parser/writer and an `NSURLConnection`-based HTTP client (server trust, streaming downloads to disk) |
| `AMPolyfill.m` | Methods added at load time, only where the system lacks them: subscripting, block enumeration, UIKit appearance and tint setters, view-controller presentation and containment, iOS 2 table-cell styles, and more |
| `AMStart.c` | The program entry point |

## What changes per iOS version

| Feature | Availability / fallback |
|---|---|
| Playback | AVPlayer on iOS 4+; on 2–3, an AudioQueue + AudioFileStream streamer (no playback speed) |
| Equalizer | iOS 6+ (MTAudioProcessingTap); the setting is hidden before |
| Lock-screen info / remote controls | Now Playing info on 5+; remote-control events on 4+ |
| AirPlay button | 4.2+ |
| Background audio | 4+ (no multitasking before) |
| Pull to refresh | 6+; a refresh button before |
| Blurred backgrounds | 6+ |
| Gradients | 3.0+ |
| Gestures (swipe, long press) | 3.2+; taps work everywhere |
| Styled text (attributed strings) | 6+; plain text before |
| Text prompts | `UIAlertView` text style on 5+; an embedded text field before |
| Flat look | Bars and icons are tinted to the theme; template icons are recoloured in code below iOS 7 |

Everything else works the same on every version:
- offline downloads
- synced lyrics and Wikipedia bios
- themes
- playlists
- queue
- search
- admin edit and upload

## Status

The build is checked statically: every slice is linked and fixed up, and its imports are audited
against iPhone OS 2.0. The runtime layer is unit-tested on macOS in both modes. It has not been run
on a real iOS 2–6 device yet: please report anything that crashes on launch, along with the device
and iOS version.

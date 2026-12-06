# Amethyst Music — Legacy (iOS 7.0 – 14.x)

Objective-C + UIKit port of Amethyst Music for older iPhones and iPads. It has the same features as
the iOS 15+ SwiftUI app (`../AmethystMusic-iOS`) and the Android original. Wherever an older iOS
lacks something, it falls back or turns that feature off.

## Install

`Amethyst Music Legacy.ipa` is unsigned: sideload it with AltStore, Sideloadly, TrollStore or a
jailbreak (AppSync). It uses the same bundle ID as the iOS 15+ app (`com.amethyst-music.ios`).

| Build | Devices |
|---|---|
| `./build_ipa.sh` (any recent Mac) | arm64: iPhone 5s / iPad Air / iPad mini 2 and newer, iOS 7.0 → 14.x |
| Xcode 7.3.1 – 10 on an old macOS: open `AmethystMusicLegacy.xcodeproj` and Archive | also armv7: iPhone 4S, 5, 5c, iPad 2–4 |

Current Xcode refuses deployment targets below iOS 15, so `build_ipa.sh` calls clang, ld and ibtool
itself. It checks that the binary has `LC_VERSION_MIN_IPHONEOS 7.0` and links no Swift or
`@rpath` dylib.

**Server:** iOS 7–8 can't do TLS 1.2/1.3 well with many servers. If HTTPS fails on an old
device, use the server's plain `http://` address. ATS is relaxed, so http works.

## What changes per iOS version

| Feature | Fallback |
|---|---|
| Alerts and menus | UIAlertView / UIActionSheet before iOS 8 |
| Swipe actions on songs (queue / play next) | iOS 8+; the ⋯ menu and long press work everywhere |
| Lock screen controls | MPRemoteCommandCenter on 7.1+, remote-control events on 7.0; lock-screen scrubbing needs 9.1 |
| Upload a song | Files picker on iOS 8+; music library (DRM-free songs, exported to .m4a) on iOS 7 |
| Fonts | System weights on 8.2+, Helvetica Neue before |
| Dark keyboard / window style | iOS 13+ follows the theme's light/dark |
| Scene life cycle | iOS 13+ uses `AMSceneDelegate` (set up at runtime); older iOS uses the app delegate window |

Everything else is the same on all versions: equalizer (MTAudioProcessingTap), offline downloads,
synced lyrics, Wikipedia bios, themes including Dynamic, playlists, admin edit/upload, and AirPlay.

## Layout

- `AmethystMusic/Sources/Core`: models, API client, offline library, theme, app model.
- `AmethystMusic/Sources/Player`: AVPlayer queue and the equalizer.
- `AmethystMusic/Sources/UI`: screens.
- `tools/gen_project.py`: regenerates the Xcode project after adding or removing files.
- `tools/export_icons.swift`: exports the SF Symbols used as PNGs, since SF Symbols need iOS 13.

The code must keep compiling with Xcode 7.3 (iOS 9.3 SDK). That means no `@available` and no class
properties. Newer APIs are reached only through `respondsToSelector:`, `NSClassFromString` or KVC.

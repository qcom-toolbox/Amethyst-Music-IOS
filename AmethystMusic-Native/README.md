# Amethyst Music — Native (32-bit, iOS 7.0 – 10.x)

This is the Amethyst Music port for 32-bit devices that run iOS 7 to 10. Its interface uses only
stock UIKit:
- table views;
- a tab bar;
- navigation bars;
- the system purple tint.

The custom-drawn screens of the Legacy app are too heavy for an A5/A6. The app logic (`Core`,
`Player`) is shared with `../AmethystMusic-Legacy`, so it has the same features. 64-bit devices
on iOS 7–14 should use the Legacy app instead.

## Install

`Amethyst Music Native.ipa` is an armv7 binary with an ldid ad-hoc signature.

**Devices:**
- iPhone 4S, 5, 5c;
- iPod touch 5;
- iPad 2, 3, 4;
- iPad mini 1.

**How to install it:**
- **Jailbroken:** install it with AppSync (`ipainstaller`, Filza…).
- **Not jailbroken:** re-sign it with Sideloadly, AltStore or similar.

The bundle ID is the same as the other apps, `com.amethyst-music.ios`, so installing it replaces any
other Amethyst build on the device.

## What is different from Legacy

- **Interface:** every screen is a grouped or plain `UITableViewController`:
  - tabs: Home, Library, Playlists, Offline, Settings;
  - track rows have a "•••" button for the track menu;
  - while something plays, a waveform button at the top right opens Now Playing.
- **Now Playing on 3.5" screens:** it is laid out from the bottom up by the height available. The
  volume slider is dropped there; use the hardware buttons.
- **Cover thumbnails:** they are scaled to 44 pt once and cached, so scrolling does not decode
  full-size covers.
- **Theme:** there is no album-colour theme, so no colour extraction runs for each track, and
  Settings has no theme options.
- **Reloads:** updates to the lists are batched, and screens that are not visible don't redraw.

## Building

```bash
./build_ipa.sh
```

Requirements:
- Xcode.
- `ldid` (`brew install ldid`).
- An iPhoneOS SDK whose `.tbd` files still list armv7. The default is
  `~/theos/sdks/iPhoneOS16.5.sdk` from [theos/sdks](https://github.com/theos/sdks); set
  `THEOS_SDK=` to use another.

Current Xcode can't target armv7, so the script calls clang and ld directly:

1. **Compile** every `.m` file, plus the libwebp decoder, for `armv7-apple-ios7.0` against the
   current SDK's headers. The flag `-marm` matters here: the current linker drops the Thumb bit
   on armv7 entry points and method implementations, and Thumb code then crashes at launch.
2. **Link** against the theos SDK's armv7 stubs. Then check:
   - the binary is armv7;
   - it has `LC_VERSION_MIN_IPHONEOS`;
   - it has no chained fixups;
   - it links no Swift or `@rpath` dylibs.
3. **Sign** with `ldid -S`, then add the resources and the Info.plist:
   - MinimumOSVersion 7.0;
   - required capability `armv7`;
   - dark status bar text.

`AM_SIM=1 ./build_ipa.sh` builds an arm64 simulator app instead, in `build/sim`, for checking
the UI on a current simulator.

## Source layout

| Folder | Contents |
|---|---|
| `Sources/Core`, `Sources/Player` | Shared with Legacy: model, API client, offline store, player, equalizer. Native-only changes are guarded by `AM_NATIVE_UI`. |
| `Sources/UI/AMNative` | Base table controller, track cell, thumbnails, track menu, headers |
| `Sources/UI/AMList` | Data-driven table sections (tracks, links, switches, checks) and search |
| `Sources/UI/AMBrowse` | Home, Library, Playlists, Offline tabs |
| `Sources/UI/AMDetail` | Artist, album, playlist, history, equalizer, bulk download |
| `Sources/UI/AMSettings` | Settings and its pickers |
| `Sources/UI/AMNowPlaying` | Now Playing and the queue |
| `Sources/UI/AMForms` | Login fields, upload/edit track, add to playlist |

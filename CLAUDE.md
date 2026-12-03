# CLAUDE.md

Guidance for working in this repo. Keep it current when architecture changes.

## What this is

Portal is a native macOS (SwiftUI) app that mirrors an Android or iOS screen in a
window. For Android it is a **front-end that drives `scrcpy` + `adb`** as
subprocesses — it does not decode video itself. For iOS it captures the device
natively through AVFoundation (view-only).

## Architecture

- `Portal/ScreenCaster.swift` — the engine. Locates tools, lists devices
  (`adb devices -l`), and launches/stops `scrcpy` for the selected serial.
  `@MainActor @Observable`.
- `Portal/IOSScreenCaster.swift` — iOS engine. Enables CoreMediaIO screen-capture
  devices, lists USB iPhones/iPads (muxed `AVCaptureDevice`s), and shows an
  `AVCaptureVideoPreviewLayer` in its own `NSWindow`. `@MainActor @Observable`.
- `Portal/ContentView.swift` — UI: one device picker over both engines (owns the
  selection), Cast/Stop, per-platform option toggles.
- `Portal/PortalApp.swift` — app entry; an `AppDelegate` sets a custom Dock tile.
- `scripts/bundle_tools.sh` — embeds `adb`/`scrcpy`/dylibs into the `.app`.
- `scripts/make_dmg.sh` — full build → bundle → sign → DMG (→ notarize) pipeline.

Tool lookup prefers copies bundled in `Portal.app/Contents/Resources/tools`, then
falls back to Homebrew / Android SDK paths (so dev builds use system installs,
packaged builds are self-contained). scrcpy is pointed at the bundled server via
the `SCRCPY_SERVER_PATH` env var and adb via `ADB`.

## Build & run

```bash
xcodebuild -project Portal.xcodeproj -scheme Portal -configuration Debug \
  -destination 'platform=macOS' build
```
Run the built app from DerivedData, or open in Xcode. Testing a cast needs a real
Android device with USB debugging (emulators throw a virtual-encoder error), or a
real iPhone/iPad over USB (unlocked, "Trust This Computer" accepted).

## Non-obvious gotchas

- **Do not reintroduce the ffmpeg pipeline.** An earlier version piped
  `adb screenrecord | ffmpeg` → MJPEG; it hangs on a static screen (ffmpeg buffers
  and emits nothing until input frames arrive). scrcpy is the correct approach.
- **App Sandbox and Hardened Runtime are OFF** (dev builds) so the app can spawn
  `adb`/`scrcpy`. See `ENABLE_APP_SANDBOX` / `ENABLE_HARDENED_RUNTIME` in the
  pbxproj. Distribution signing re-enables hardened runtime via `make_dmg.sh`.
- **Xcode file-system-synchronized groups** (`PBXFileSystemSynchronizedRootGroup`):
  files added under `Portal/` are auto-included in the target — no pbxproj edits.
- **Default actor isolation is `MainActor`** (`SWIFT_DEFAULT_ACTOR_ISOLATION`).
  Anything touched from a background thread (e.g. a `FileHandle` readability
  handler) must be a `nonisolated`/`Sendable` type, not a member of the MainActor
  class.
- **`install_name_tool` invalidates code signatures** — Apple Silicon SIGKILLs
  unsigned binaries (`exit 137`). `bundle_tools.sh` re-signs everything after
  re-pathing; sign all bundled mach-o with **one** identity or library validation
  fails with a Team-ID mismatch.
- **iOS mirroring sits behind the Camera permission.** It needs
  `INFOPLIST_KEY_NSCameraUsageDescription` (pbxproj; without it the app is killed
  on first cast) and, under hardened runtime, the `com.apple.security.device.camera`
  entitlement (`make_dmg.sh`). iOS devices only appear after
  `kCMIOHardwarePropertyAllowScreenCaptureDevices` is set, and asynchronously — the
  list is driven by `AVCaptureDevice` connect/disconnect notifications.
- **macOS 26 (Tahoe) icons:** the system shrinks legacy `.icns` icons into a gray
  box. The app icon PNG is a **full opaque square** (no baked rounding / padding —
  the OS masks it), and `AppDelegate` draws a rounded image into
  `NSApp.dockTile.contentView` so the Dock tile is full-size. A proper fix would be
  an Icon Composer `.icon` file.

## Distribution

Direct-download distribution needs a **Developer ID Application** cert + notarization
(not "Apple Development" / "Apple Distribution"). See `make_dmg.sh` header and README.

## Environment notes

- `adb`: `~/Library/Android/sdk/platform-tools/adb`
- `scrcpy` / `ffmpeg`: `/opt/homebrew/bin`
- The Git remote `dajver/Portal` requires push access as `dajver` (the saved
  credential `glebkravchenko` is denied).

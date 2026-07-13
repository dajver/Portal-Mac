# CLAUDE.md

Guidance for working in this repo. Keep it current when architecture changes.

## What this is

Portal is a native macOS (SwiftUI) app that mirrors an Android screen in a window.
It is a **front-end that drives `scrcpy` + `adb`** as subprocesses — it does not
decode video itself.

## Architecture

- `Portal/ScreenCaster.swift` — the engine. Locates tools, lists devices
  (`adb devices -l`), and launches/stops `scrcpy` for the selected serial.
  `@MainActor @Observable`.
- `Portal/ContentView.swift` — UI: device picker, Cast/Stop, option toggles.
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
Android device with USB debugging (emulators throw a virtual-encoder error).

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

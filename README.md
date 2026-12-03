# Portal

Cast your Android or iOS device's screen to a window on your Mac.

Portal is a small native macOS app that mirrors an Android phone or tablet in a
window — with touch and keyboard control back to the device. It's a friendly
front-end around [`scrcpy`](https://github.com/Genymobile/scrcpy) and `adb`, and
distributable builds bundle those tools inside the app so it runs on a clean Mac
with **no Homebrew, no Android SDK, and no setup**.

<p align="center">
  <img src="preview/app-preview.png" width="440" alt="Portal app window">
</p>

## Features

- **One-click mirroring** — pick a connected device and press **Cast**.
- **Full control** — tap, swipe, type, and use the phone from your Mac (via scrcpy).
- **iPhone & iPad mirroring** — plug in over USB and press **Cast**; no extra
  tools needed (view-only, with device audio played on the Mac).
- **Live device list** — detects everything `adb` sees plus USB-connected iOS
  devices; refreshes on demand.
- **Options** — keep the device awake, turn the device screen off while casting,
  or open the mirror in fullscreen.
- **Self-contained** — release builds embed `adb`, `scrcpy`, `scrcpy-server`, and
  all required dylibs; recipients don't install anything.

## Requirements

**To use a release build**
- A Mac (Apple Silicon).
- An Android device with **USB debugging** enabled (Settings → Developer options),
  connected over USB or `adb` Wi‑Fi. Approve the "Allow USB debugging?" prompt on
  the device the first time.
- Or an iPhone/iPad connected over **USB**, unlocked, with "Trust This Computer"
  accepted. macOS asks for **Camera** access on the first cast — that is the
  permission iOS screen capture sits behind.

**To build from source**
- Xcode 26+ (macOS 26 SDK).
- For running dev builds, `scrcpy` and `adb` on your system:
  ```bash
  brew install scrcpy            # pulls in ffmpeg, SDL3, libusb, etc.
  # adb comes with Android platform-tools (Android Studio or `brew install android-platform-tools`)
  ```
  Dev builds fall back to these system installs; only packaged builds bundle them.

## How it works

```
Portal (SwiftUI)  ──launches──►  scrcpy  ──USB/adb──►  Android device
                                   │
                                   └─ mirror window (video + input)
```

Portal locates the tools (preferring copies bundled inside the app, then system
installs), lists devices with `adb devices`, and launches `scrcpy` for the
selected serial. scrcpy handles screen capture, H.264 decoding, low-latency
rendering, and input forwarding. See `Portal/ScreenCaster.swift`.

iOS devices take a different, fully native path: over USB they expose their
screen as a capture device (the mechanism QuickTime uses), which Portal shows in
its own window via AVFoundation. See `Portal/IOSScreenCaster.swift`.

## Building

Open `Portal.xcodeproj` in Xcode and run, or from the command line:

```bash
xcodebuild -project Portal.xcodeproj -scheme Portal -configuration Debug \
  -destination 'platform=macOS' build
```

## Packaging a distributable DMG

The `scripts/` folder automates producing a self-contained installer.

```bash
# Ad-hoc signed, self-contained DMG (recipient does a one-time Gatekeeper bypass)
./scripts/make_dmg.sh

# Signed + notarized + stapled DMG (opens with a double-click on any Mac)
SIGN_ID="Developer ID Application: YOUR NAME (TEAMID)" \
NOTARY_PROFILE=your-notary-profile \
  ./scripts/make_dmg.sh
```

What the pipeline does:

1. **Build** the Release app.
2. **Bundle** (`scripts/bundle_tools.sh`) — copies `adb`, `scrcpy`,
   `scrcpy-server` and every non-system dylib into `Portal.app/Contents/Resources/tools`,
   rewrites their load paths to `@loader_path`, and re-signs them (required —
   `install_name_tool` invalidates signatures and Apple Silicon kills unsigned code).
3. **Sign** the app (ad-hoc, or Developer ID + hardened runtime for distribution).
4. **DMG** — stages the app with an `/Applications` shortcut and builds a compressed image.
5. **Notarize + staple** — when `SIGN_ID` and `NOTARY_PROFILE` are provided.

Setting up notarization once:

```bash
xcrun notarytool store-credentials your-notary-profile \
  --apple-id YOUR_APPLE_ID --team-id TEAMID --password APP_SPECIFIC_PASSWORD
```

> Note: distributing a Mac app outside the App Store requires a **Developer ID
> Application** certificate (Apple Developer Program). "Apple Development" and
> "Apple Distribution" certs won't produce a cleanly-launchable download.

## Project layout

```
Portal/
  PortalApp.swift      App entry; sets a full-size Dock tile (macOS 26 workaround)
  ContentView.swift    UI: device picker, Cast/Stop, options
  ScreenCaster.swift   Tool discovery, device listing, scrcpy lifecycle
  IOSScreenCaster.swift  iOS device listing + native capture window
  Assets.xcassets/     App icon + Dock tile image
scripts/
  bundle_tools.sh      Embeds adb/scrcpy/dylibs and re-paths + signs them
  make_dmg.sh          Full build → bundle → sign → DMG (→ notarize) pipeline
```

## Notes & limitations

- Mirroring is **display + control**, powered by scrcpy; latency is a few hundred
  ms — great for demos and using the device, not for fast gaming.
- **iOS mirroring is view-only** (iOS has no way to send input back) and
  **USB-only**. DRM-protected video shows as black.
- On **macOS 26 (Tahoe)**, the system shrinks legacy `.icns` app icons into a gray
  box; Portal draws its own Dock tile at launch to compensate. The Finder/Launchpad
  icon still uses the legacy asset until the icon is migrated to Icon Composer's
  `.icon` format.
- Emulators may report a capture/encoding error from their virtual encoder;
  physical devices are recommended.

## Credits

Built on [scrcpy](https://github.com/Genymobile/scrcpy) by Genymobile and the
Android platform tools (`adb`).

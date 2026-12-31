# KipDeck

English | [简体中文](README.zh-CN.md)

A native SwiftUI streaming client for XBOX consoles and PlayStation 5 on macOS (unofficial).

> KipDeck is not affiliated with Microsoft, XBOX, or Sony. It supports XBOX console
> streaming (xHome) under the same Microsoft account and PlayStation 5 Remote Play
> on the local network (pair with the console IP and 8-digit PIN). xCloud, PSN
> remote streaming, and PS4 / PS4 Pro streaming are not supported. Xbox One /
> One S / One X have not been verified on real hardware yet; see Known Limitations.

## Features

- **Sign-in**: Microsoft device-code authorization; credentials are stored in the
  system Keychain and saved accounts can sign in automatically.
- **Consoles**: View XBOX console models and power states, refresh the list, and
  wake consoles remotely.
- **xHome streaming**: Resizable 16:9 stream window with hardware decoding, audio,
  controller input, and rumble feedback.
- **PlayStation 5 Remote Play**: Local-network PS5 pairing (console IP + 8-digit
  PIN) and PSN account sign-in; H.264 / H.265 / H.265 HDR video with optional HDR
  tone mapping for H.264, configurable maximum bitrate, Opus audio with packet-loss
  concealment, audio volume / output device controls, and audio statistics.
  DualSense touchpad, motion input, adaptive trigger effects, and raw haptics PCM
  over the wired controller's USB audio output are supported, with automatic
  reconnect and network recovery.
- **Picture enhancements**:
  - MetalFX super resolution
  - Sharpening (Off / Low / Medium / High)
  - HDR tone mapping (maps SDR content to the HDR display range; unavailable when
    no HDR display is detected, and pauses automatically when the stream window
    moves to a non-HDR display)
  - Frame generation (experimental; 30→60 / 60→120, requires VideoToolbox frame
    interpolation support; 60→120 also requires a display with 119Hz or higher)
- **Streaming settings**:
  - Video codec: H264 / H265 / Automatic
  - Maximum bitrate: Auto (30 Mbps) / 10–80 Mbps
  - Default stream quality: 720p / 1080p / 1440p / Automatic
  - Power on console when streaming (off by default; when off, KipDeck streams
    directly from Connected Standby)
- **In-stream controls**: hover control bar, picture adjustment menu, audio
  settings popover (volume and output device), toggleable statistics overlay
  (top-left, including video and audio metrics), controller status, read-only
  keyboard mapping viewer, and `Esc` to disconnect.
- **Controllers & keyboard**: Supports system GameController-compatible gamepads,
  rumble test, and editable keyboard mappings; connected controllers work
  automatically.
- **Interface**: Native SwiftUI with Liquid Glass, light / dark / system themes,
  and Simplified Chinese localization.

## Requirements

- macOS 26 or later
- Apple Silicon (arm64)

> Building requires Xcode 27 (Swift 6) and
> [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Download

1. Download the latest `KipDeck-<version>.dmg` from
   [Releases](../../releases/latest).
2. Open the disk image and drag `KipDeck.app` to Applications.
3. If macOS blocks the first launch, right-click the app and choose **Open**, or
   allow it in **System Settings → Privacy & Security**.

On first launch, allow the **Local Network** permission; otherwise KipDeck cannot
discover or connect to your console.

Make sure **Remote features** is enabled on your XBOX (Settings → Devices &
connections → Remote features), and that the console and KipDeck are signed in to
the same Microsoft account.

## Build from Source

```bash
git clone <your-repository-url> KipDeck
cd KipDeck
brew install xcodegen
./scripts/build.sh
open dist/KipDeck.app
```

`scripts/build.sh` does the following:

1. Generates the Xcode project with `./scripts/generate.sh` (uses a sibling `../KipControllerTester` checkout when present, otherwise fetches it from GitHub as a Swift package)
2. Builds the Release configuration with `xcodebuild`
3. Copies the app to `dist/KipDeck.app`
4. Signs with a local signing identity when available, otherwise falls back to
   ad-hoc signing

You can also run `./scripts/generate.sh` and open the generated `KipDeck.xcodeproj` in Xcode.

Optional environment variables:

- `KIPDECK_VERSION`: overrides the version embedded in the built app
- `KIPDECK_BUILD_NUMBER`: overrides the build number
- `KIPDECK_SIGN_IDENTITY`: selects a specific code-signing identity

### Development Preview

Debug builds support a mock UI preview that skips sign-in and networking:

```bash
KIPDECK_MOCK_UI=1 ./build/DerivedData/Build/Products/Debug/KipDeck.app/Contents/MacOS/KipDeck
# Optional: KIPDECK_MOCK_PAGE=settings-general|settings-streaming|settings-controller|settings-about
```

## Project Layout

```
KipDeck/
├─ project.yml                      # XcodeGen project definition
├─ Sources/KipDeck/
│  ├─ App/                          # AppModel, settings, account and HDR detection
│  ├─ Stream/                       # StreamSession, video host, keyboard mapping
│  └─ Views/                        # Login, consoles, stream, settings, statistics
├─ Resources/                       # Info.plist, AppIcon
├─ Vendor/StarfoldPackages/         # XboxKit + StreamKit (MIT, local KipDeck changes)
├─ scripts/build.sh                 # Build and sign
├─ scripts/release.sh               # Bump version, update changelog, tag and push
├─ CHANGELOG.md                     # Release notes
├─ .github/workflows/release.yml    # Build and publish a Release on v* tags
└─ docs/                            # Design assets and screenshots
```

## Releasing

Pushing a `v*` tag triggers GitHub Actions to build the app, package a DMG with a
checksum, and create a GitHub Release:

```bash
./scripts/release.sh prepare patch   # or minor / major; updates version + CHANGELOG
# edit CHANGELOG.md
./scripts/release.sh publish         # commit, tag vX.Y.Z, push branch and tag
```

You can also create a Release manually on GitHub and upload a locally built DMG.

## Known Limitations

- XBOX streaming is limited to consoles under the same Microsoft account (xHome);
  PlayStation streaming is limited to PS5 consoles on the local network.
- PS4 / PS4 Pro streaming is not supported. PSN remote streaming, xCloud,
  multi-account switching, recording, and picture-in-picture are not implemented.
- Xbox One / One S / One X have not been verified on real hardware yet. For these
  consoles, KipDeck always requests H.264 and caps the requested quality at 1080p.
- HDR tone mapping maps SDR content to the HDR display brightness range; it is not
  native HDR streaming.
- Frame generation is experimental, adds input latency, and may not work with
  10-bit HDR streams or streams larger than 2560×1440.
- PS5 raw haptics playback requires a wired DualSense whose USB audio device is
  configured as quadraphonic in Audio MIDI Setup; otherwise it falls back to
  controller rumble.

## Contributing

Issues and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md)
and [AGENTS.md](AGENTS.md) before contributing.

## Acknowledgements & License

- Streaming protocol and rendering are based on [Starfold](https://github.com/JarvanSun/Starfold)'s
  `XboxKit` / `StreamKit` (MIT License, Copyright Jiawen Sun). A vendored copy with
  local KipDeck changes lives in `Vendor/StarfoldPackages/`.
- WebRTC is provided by [LiveKit WebRTC](https://github.com/livekit/webrtc-xcframework).
- See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for full third-party notices.

KipDeck is released under the [GNU Affero General Public License v3.0](LICENSE).
Earlier releases were published under the MIT License; versions from this point on
are licensed under AGPL-3.0. If you modify and distribute KipDeck, you must make
the corresponding source code available under the same license.
# Changelog

All notable changes to KipDeck are documented in this file.

This project follows [Semantic Versioning](https://semver.org/) and the format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.1.0] - 2026-12-31

### Added

- Microsoft device-code sign-in with Keychain persistence and saved-account auto sign-in.
- XBOX console list, status refresh, remote wake, and xHome streaming.
- Dedicated resizable 16:9 stream window with hardware decoding, audio, controller input, and rumble.
- Main-window blocking overlay during streaming with a single "Return to Stream Window" action.
- Disconnect confirmation with optional PS5 power-off, plus a 5-second reconnect cooldown.
- Streaming settings for video codec (H264 / H265 / automatic), maximum bitrate, default quality, and powering on the console when streaming.
- Picture adjustments: MetalFX upscaling, sharpening, HDR tone mapping, and experimental frame generation.
- In-stream control bar with picture menu, statistics overlay, controller status, editable keyboard mappings, and disconnect.
- Embedded KipControllerTester window for XBOX / PlayStation / Switch controllers, including XBOX Elite paddles and extended buttons.
- One-click export of redacted diagnostic logs from the About settings page.
- Native SwiftUI Liquid Glass interface with light, dark, and system themes.
- PlayStation 5 Remote Play: local pairing with PSN sign-in, H.264 / H.265 / H.265 HDR video, configurable bitrate, Opus audio with packet-loss concealment, audio controls and statistics, and automatic reconnect / network switching recovery.
- PlayStation 5 wake-up startup retries for early control-channel connection failures.
- DualSense controller support for PS5 streaming: touchpad, motion input, adaptive trigger effects, and raw haptics PCM over USB audio.
- PS5 stream settings for video codec, HDR tone mapping, maximum bitrate, and stream quality.
- Open-source project files and automated GitHub Release workflow with DMG packaging.

### Changed

- Removed the legacy inline controller rumble test in favor of the dedicated KipControllerTester window.
- Explicitly documented PS4 / PS4 Pro as unsupported.
- XBOX One / One S / One X use a conservative H.264 + 1080p compatibility path (not verified on hardware).

### Fixed

- Fixed PS5 black screen after moving video playback into the dedicated stream window.
- Fixed PS5 first connection failures immediately after waking a console from rest mode.

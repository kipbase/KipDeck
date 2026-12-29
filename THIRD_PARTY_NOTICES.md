# Third-Party Notices

KipDeck itself is licensed under the GNU Affero General Public License v3.0
(see `LICENSE`). It builds against the following third-party software; their
licenses continue to apply to the corresponding files and dependencies.

## Starfold (XboxKit / StreamKit)

- Source: https://github.com/JarvanSun/Starfold
- Vendored version: based on commit `6a72044`, with KipDeck-specific modifications
  (codec preference negotiation and input/keyboard-mapping changes)
- Location: `Vendor/StarfoldPackages/`
- License: MIT, Copyright (c) 2026 Jiawen Sun

The full license text is available at `Vendor/StarfoldPackages/LICENSE`. Additional
third-party notices bundled with Starfold are at
`Vendor/StarfoldPackages/THIRD_PARTY_NOTICES.md`.

## LiveKit WebRTC

- Source: https://github.com/livekit/webrtc-xcframework
- Dependency: `StreamKit` pulls this package through Swift Package Manager
- License: MIT (WebRTC itself is BSD 3-Clause with an additional patent grant)

See `Vendor/StarfoldPackages/THIRD_PARTY_NOTICES.md` for the full notices.

## Microsoft / XBOX

KipDeck is an unofficial project and is not affiliated with, endorsed by, or
sponsored by Microsoft or XBOX. Microsoft, XBOX, and related marks are trademarks
of their respective owners.

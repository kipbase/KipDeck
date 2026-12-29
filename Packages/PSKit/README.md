# PSKit

PSKit is KipDeck's independent PlayStation layer. It is intentionally not wired into the app UI yet.

## Current status

Implemented foundations:

- PSN OAuth configuration and authorization URL generation
- PSN redirect URL parsing
- Authorization-code exchange, token refresh and PSN Account ID derivation
- Keychain-backed account and console stores
- Console, registered-host, controller and stream-session value types
- Interfaces for console discovery and local PIN registration

Not implemented yet:

- UDP console discovery
- Local PIN registration protocol (`RP` registration / RPCrypt)
- Remote Play RUDP connection and launch/handshake protocol
- Video/audio packet parsing and decoding
- Controller packet encoding and haptics

## Design boundary

PSKit does not depend on StreamKit or SwiftUI. It will expose decoded `CVPixelBuffer` frames, PCM audio, connection state and statistics. KipDeck will adapt those outputs to `StreamKit.StreamRenderer` and CoreAudio.

## License note

The PlayStation protocol implementation is being written independently in Swift. Chiaki-ng is AGPL-3.0 and is used only as a behavioral/protocol reference, not as copied source.
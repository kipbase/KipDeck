import Foundation

/// Formats the PS5 Remote Play LaunchSpec JSON embedded in the BANG handshake.
enum PSLaunchSpec {
    static func format(
        sessionID: String,
        width: UInt32 = 1920,
        height: UInt32 = 1080,
        maxFPS: UInt32 = 60,
        bandwidthKbps: UInt32 = 15_000,
        mtu: UInt32 = 1_280,
        rttMilliseconds: UInt32 = 25,
        videoCodec: String = "avc",
        dynamicRange: String = "SDR",
        handshakeKey: Data
    ) -> String {
        let key = handshakeKey.base64EncodedString()
        // Chiaki intentionally sends a fixed placeholder here; the console validates
        // the LaunchSpec against the control channel session itself and rejects a
        // mismatched/fallback session id with encrypted_key_accepted = false.
        _ = sessionID
        let escapedSession = "sessionId4321"
        return "{"
            + "\"sessionId\":\"\(escapedSession)\","
            + "\"streamResolutions\":[{\"resolution\":{\"width\":\(width),\"height\":\(height)},\"maxFps\":\(maxFPS),\"score\":10}],"
            + "\"network\":{\"bwKbpsSent\":\(bandwidthKbps),\"bwLoss\":0.001000,\"mtu\":\(mtu),\"rtt\":\(rttMilliseconds),\"ports\":[53,2053]},"
            + "\"slotId\":1,"
            + "\"appSpecification\":{\"minFps\":30,\"minBandwidth\":0,\"extTitleId\":\"ps3\",\"version\":1,\"timeLimit\":1,\"startTimeout\":100,\"afkTimeout\":100,\"afkTimeoutDisconnect\":100},"
            + "\"konan\":{\"ps3AccessToken\":\"accessToken\",\"ps3RefreshToken\":\"refreshToken\"},"
            + "\"requestGameSpecification\":{\"model\":\"bravia_tv\",\"platform\":\"android\",\"audioChannels\":\"5.1\",\"language\":\"sp\",\"acceptButton\":\"X\",\"connectedControllers\":[\"xinput\",\"ds3\",\"ds4\"],\"yuvCoefficient\":\"bt601\",\"videoEncoderProfile\":\"hw4.1\",\"audioEncoderProfile\":\"audio1\",\"adaptiveStreamMode\": \"resize\"},"
            + "\"userProfile\":{\"onlineId\":\"psnId\",\"npId\":\"npId\",\"region\":\"US\",\"languagesUsed\":[\"en\",\"jp\"]},"
            + "\"videoCodec\":\"\(videoCodec)\",\"dynamicRange\":\"\(dynamicRange)\","
            + "\"handshakeKey\":\"\(key)\""
            + "}"
    }

    /// PS5 microphone-enable audio header: 16 channels? (Chiaki passes 16, 1), 48 kHz, 480 frame size.
    static let microphoneAudioHeader: Data = {
        var data = Data([1, 16])
        data.append(UInt32(48_000).bigEndianBytesLocal)
        data.append(UInt32(480).bigEndianBytesLocal)
        data.append(UInt32(1).bigEndianBytesLocal)
        return data
    }()
}

private extension UInt32 {
    var bigEndianBytesLocal: Data {
        var value = self.bigEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }
}

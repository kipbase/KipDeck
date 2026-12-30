import SwiftUI

/// Root content hosted by the dedicated stream window. The main window keeps
/// showing the console list while this view reflects the single active stream.
struct StreamWindowView: View {
    @Environment(AppModel.self) private var model

    private var localization: AppLocalization {
        AppLocalization(language: model.settings.language.resolved)
    }

    var body: some View {
        Group {
            if let session = model.streamSession {
                StreamView(session: session)
            } else if let playback = model.psStreamPlayback {
                PSStreamView(playback: playback)
            } else {
                Color.black
            }
        }
        .environment(\.localization, localization)
        .environment(\.locale, localization.locale)
    }
}
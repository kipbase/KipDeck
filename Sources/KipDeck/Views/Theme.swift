import AppKit
import SwiftUI

extension Color {
    /// Builds a color that resolves differently in light and dark appearances.
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? dark : light
        })
    }

    /// App accent green used for primary actions.
    static let appGreen = Color(red: 0.10, green: 0.78, blue: 0.32)
    static let appGreenDeep = Color(red: 0.06, green: 0.62, blue: 0.25)
    /// Lighter green used for the primary action button when the window is unfocused.
    static let appGreenInactive = Color.adaptive(
        light: NSColor(red: 0.24, green: 0.68, blue: 0.41, alpha: 1),
        dark: NSColor(red: 0.27, green: 0.70, blue: 0.43, alpha: 1)
    )

    /// Startup progress dots shown on the dark in-stream connection overlay.
    static let appProgressDone = Color(red: 0.22, green: 0.90, blue: 0.45)
    static let appProgressActive = Color(red: 1.0, green: 0.78, blue: 0.24)
    static let appProgressPending = Color.white.opacity(0.28)

    /// Streaming platform brand colors used by the settings platform tabs.
    static let appXboxGreen = Color(red: 0.043, green: 0.416, blue: 0.043)
    static let appXboxGreenBright = Color(red: 0.102, green: 0.608, blue: 0.102)
    static let appPlayStationBlue = Color(red: 0.0, green: 0.345, blue: 0.659)
    static let appPlayStationBlueBright = Color(red: 0.047, green: 0.486, blue: 0.859)

    /// Window / content background.
    static let appBackground = Color.adaptive(
        light: NSColor(red: 0.961, green: 0.961, blue: 0.972, alpha: 1),
        dark: NSColor(red: 0.105, green: 0.108, blue: 0.122, alpha: 1)
    )
    /// Soft ambient tints behind glass surfaces.
    static let appAmbientGreen = Color.adaptive(
        light: NSColor(red: 0.10, green: 0.78, blue: 0.32, alpha: 0.11),
        dark: NSColor(red: 0.10, green: 0.78, blue: 0.32, alpha: 0.16)
    )
    /// Small badge dot shown next to settings that differ from their default value.
    static let appModifiedDot = Color.adaptive(
        light: NSColor(srgbRed: 0.18, green: 0.45, blue: 0.96, alpha: 1),
        dark: NSColor(srgbRed: 0.32, green: 0.62, blue: 1.0, alpha: 1)
    )
    /// Cool, platform-neutral highlight for selected navigation rows.
    static let appSelectionGlass = Color.adaptive(
        light: NSColor(red: 0.32, green: 0.43, blue: 0.60, alpha: 0.16),
        dark: NSColor(red: 0.58, green: 0.72, blue: 0.92, alpha: 0.20)
    )
    static let appAmbientBlue = Color.adaptive(
        light: NSColor(red: 0.20, green: 0.50, blue: 0.95, alpha: 0.09),
        dark: NSColor(red: 0.20, green: 0.50, blue: 0.95, alpha: 0.13)
    )
    /// Sidebar background.
    static let appSidebar = Color.adaptive(
        light: NSColor(red: 0.914, green: 0.914, blue: 0.937, alpha: 1),
        dark: NSColor(red: 0.145, green: 0.148, blue: 0.166, alpha: 1)
    )
    /// Card background.
    static let appCard = Color.adaptive(
        light: NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1),
        dark: NSColor(white: 1.0, alpha: 0.055)
    )
    /// Card stroke.
    static let appStroke = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.09),
        dark: NSColor(white: 1.0, alpha: 0.08)
    )
    /// Hairline dividers and separators.
    static let appDivider = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.08),
        dark: NSColor(white: 1.0, alpha: 0.07)
    )
    /// Subtle control fill (buttons, fields).
    static let appFill = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.055),
        dark: NSColor(white: 1.0, alpha: 0.085)
    )
    /// Very faint fill.
    static let appFillSoft = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.035),
        dark: NSColor(white: 1.0, alpha: 0.035)
    )
    /// Stronger fill for icon buttons and pills.
    static let appFillStrong = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.08),
        dark: NSColor(white: 1.0, alpha: 0.13)
    )
    /// Selected sidebar row background.
    static let appSelection = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.085),
        dark: NSColor(white: 1.0, alpha: 0.14)
    )

    static let appTextPrimary = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.88),
        dark: NSColor(white: 1.0, alpha: 0.92)
    )
    static let appTextSecondary = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.56),
        dark: NSColor(white: 1.0, alpha: 0.55)
    )
    static let appTextTertiary = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.46),
        dark: NSColor(white: 1.0, alpha: 0.45)
    )
    static let appTextMuted = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.4),
        dark: NSColor(white: 1.0, alpha: 0.32)
    )
    /// Accent-tinted text links (greens that stay legible on light backgrounds).
    static let appAccentText = Color.adaptive(
        light: NSColor(red: 0.04, green: 0.56, blue: 0.22, alpha: 1),
        dark: NSColor(red: 0.10, green: 0.78, blue: 0.32, alpha: 1)
    )
    static let appErrorText = Color.adaptive(
        light: NSColor(red: 0.78, green: 0.16, blue: 0.10, alpha: 1),
        dark: NSColor(red: 0.95, green: 0.50, blue: 0.42, alpha: 1)
    )

    /// Browser-like tab styling.
    static let appTabActive = Color.adaptive(
        light: NSColor(white: 1.0, alpha: 1.0),
        dark: NSColor(red: 0.154, green: 0.157, blue: 0.170, alpha: 1)
    )
    static let appTabInactive = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.035),
        dark: NSColor(white: 1.0, alpha: 0.03)
    )
    static let appTabStrokeActive = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.09),
        dark: NSColor(white: 1.0, alpha: 0.09)
    )
    static let appTabStrokeInactive = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.05),
        dark: NSColor(white: 1.0, alpha: 0.05)
    )

    /// Login page gradient / logo tile.
    static let appLoginGradientTop = Color.adaptive(
        light: NSColor(white: 1.0, alpha: 1.0),
        dark: NSColor(white: 0.115, alpha: 1.0)
    )
    static let appLoginGradientBottom = Color.adaptive(
        light: NSColor(red: 0.91, green: 0.92, blue: 0.945, alpha: 1.0),
        dark: NSColor(white: 0.072, alpha: 1.0)
    )
    static let appLogoTileTop = Color.adaptive(
        light: NSColor(white: 1.0, alpha: 1.0),
        dark: NSColor(white: 0.19, alpha: 1.0)
    )
    static let appLogoTileBottom = Color.adaptive(
        light: NSColor(red: 0.89, green: 0.90, blue: 0.93, alpha: 1.0),
        dark: NSColor(white: 0.07, alpha: 1.0)
    )
    static let appLogoStroke = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.08),
        dark: NSColor(white: 1.0, alpha: 0.12)
    )
    static let appLogoHighlight = Color.adaptive(
        light: NSColor(red: 0.30, green: 0.80, blue: 0.42, alpha: 1),
        dark: NSColor(red: 0.55, green: 0.95, blue: 0.45, alpha: 1)
    )
    static let appShadow = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.14),
        dark: NSColor(white: 0.0, alpha: 0.5)
    )
    /// Soft radial glow behind console artwork.
    static let appArtGlow = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.055),
        dark: NSColor(white: 1.0, alpha: 0.09)
    )
    /// Placeholder console body gradient.
    static let appArtBodyTop = Color.adaptive(
        light: NSColor(white: 0.72, alpha: 1),
        dark: NSColor(white: 0.17, alpha: 1)
    )
    static let appArtBodyBottom = Color.adaptive(
        light: NSColor(white: 0.52, alpha: 1),
        dark: NSColor(white: 0.055, alpha: 1)
    )

    static let appOrange = Color(red: 0.78, green: 0.45, blue: 0.09)
    /// Gold used for Mythic achievement accents (crown, progress bar, 100%).
    static let appMythicGold = Color.adaptive(
        light: NSColor(red: 0.72, green: 0.50, blue: 0.06, alpha: 1),
        dark: NSColor(red: 0.96, green: 0.76, blue: 0.24, alpha: 1)
    )
    static let appRed = Color(red: 0.76, green: 0.29, blue: 0.23)

    static let appOffTag = Color.adaptive(
        light: NSColor(white: 0.56, alpha: 1),
        dark: NSColor(white: 0.3, alpha: 1)
    )
}

extension StreamingPlatform {
    var gradientColors: [Color] {
        switch self {
        case .xbox: [Color.appXboxGreenBright, Color.appXboxGreen]
        case .playstation: [Color.appPlayStationBlueBright, Color.appPlayStationBlue]
        }
    }

    var accentColor: Color {
        switch self {
        case .xbox: Color.appXboxGreen
        case .playstation: Color.appPlayStationBlue
        }
    }
}

/// App background with faint brand-colored glows so glass surfaces have something to refract.
struct AppAmbientBackground: View {
    var body: some View {
        ZStack {
            Color.appBackground

            GeometryReader { proxy in
                Circle()
                    .fill(Color.appAmbientBlue)
                    .frame(width: 520, height: 520)
                    .blur(radius: 140)
                    .offset(x: -260, y: proxy.size.height - 360)
            }
        }
        .ignoresSafeArea()
    }
}

/// Prominent green capsule button that keeps a lighter green tint instead of
/// turning gray when its window loses focus.
struct ProminentGreenButtonStyle: ButtonStyle {
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isFocused = controlActiveState != .inactive
        let baseColor = isFocused ? Color.appGreenDeep : Color.appGreenInactive
        let isPressed = configuration.isPressed && isEnabled

        configuration.label
            .background {
                Capsule(style: .continuous)
                    .fill(baseColor)
                    .overlay {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        .white.opacity(isFocused ? 0.20 : 0.14),
                                        .white.opacity(0.015)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                .white.opacity(isFocused ? 0.28 : 0.20),
                                lineWidth: 0.8
                            )
                    }
                    .shadow(
                        color: baseColor.opacity(isFocused ? 0.30 : 0.16),
                        radius: isFocused ? 10 : 5,
                        y: 3
                    )
            }
            .scaleEffect(isPressed ? 0.985 : 1)
            .opacity(isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.16), value: isFocused)
            .animation(.easeOut(duration: 0.10), value: isPressed)
    }
}

struct CardBackground: ViewModifier {
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.appCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.appStroke, lineWidth: 1)
            )
    }
}

extension View {
    func cardBackground(cornerRadius: CGFloat = 16) -> some View {
        modifier(CardBackground(cornerRadius: cornerRadius))
    }
}

struct AppGlyph: View {
    var size: CGFloat = 44

    var body: some View {
        Image("AppIconMark")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

/// A view that gives access to the hosting NSWindow and re-runs the closure when `key` changes.
struct WindowAccessor: NSViewRepresentable {
    let key: String
    let configure: @MainActor (NSWindow) -> Void

    final class Coordinator {
        var lastKey: String?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        schedule(view, coordinator: context.coordinator, attempts: 20)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        schedule(nsView, coordinator: context.coordinator, attempts: 20)
    }

    private func schedule(_ view: NSView, coordinator: Coordinator, attempts: Int) {
        DispatchQueue.main.async { [key, configure] in
            if let window = view.window {
                guard coordinator.lastKey != key else { return }
                coordinator.lastKey = key
                configure(window)
            } else if attempts > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    self.schedule(view, coordinator: coordinator, attempts: attempts - 1)
                }
            }
        }
    }
}

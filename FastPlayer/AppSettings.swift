import SwiftUI

/// UserDefaults keys and option types shared by the player, Settings and the cache.
enum SettingsKey {
    static let textSize = "textSize"
    static let subtitleDefault = "subtitleDefault"
    static let waveformCacheLimitMB = "waveformCacheLimitMB"
    static let recentStreamURLs = "recentStreamURLs"
}

/// macOS has no system-wide Dynamic Type for app content, so FastPlayer scales its own
/// text from a single setting. Every font in the player goes through `appFont`.
enum TextSize: String, CaseIterable, Identifiable {
    case small, standard, large, extraLarge

    var id: String { rawValue }

    var scale: CGFloat {
        switch self {
        case .small: 0.9
        case .standard: 1.0
        case .large: 1.15
        case .extraLarge: 1.3
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .small: "Small"
        case .standard: "Default"
        case .large: "Large"
        case .extraLarge: "Extra Large"
        }
    }
}

/// Text styles with the macOS default point sizes. `caption` is 11 pt, the smallest
/// size the player uses, so nothing drops below the macOS minimum at the default scale.
enum AppTextStyle {
    case display, title, headline, body, callout, caption, timeLarge, timeSmall

    var baseSize: CGFloat {
        switch self {
        case .display: 25
        case .title: 15
        case .headline: 13
        case .body: 13
        case .callout: 12
        case .caption: 11
        case .timeLarge: 22
        case .timeSmall: 14
        }
    }
}

private struct TextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

private struct AppFontModifier: ViewModifier {
    @Environment(\.textScale) private var scale
    let style: AppTextStyle
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: (style.baseSize * scale).rounded(), weight: weight, design: design))
    }
}

extension View {
    /// A text style that follows Settings › General › Text Size.
    func appFont(_ style: AppTextStyle, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(AppFontModifier(style: style, weight: weight, design: design))
    }
}

enum SubtitleDefault: String, CaseIterable, Identifiable {
    /// No subtitles, except forced subtitles (signs, foreign dialogue) in the audio's language.
    case off
    /// The first subtitle track in one of the user's preferred languages.
    case preferredLanguage

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .preferredLanguage: "On, in my preferred language"
        }
    }
}

enum WaveformCacheLimit {
    /// Megabytes; 0 means no limit.
    static let options: [Int] = [25, 50, 100, 250, 0]
    static let defaultMB = 50
    /// Each waveform is about 10 KB, so this rarely matters before the size limit does.
    static let maxFiles = 5000

    static var currentBytes: Int64? {
        let stored = UserDefaults.standard.object(forKey: SettingsKey.waveformCacheLimitMB) as? Int ?? defaultMB
        return stored > 0 ? Int64(stored) * 1_000_000 : nil
    }

    static func title(for megabytes: Int) -> String {
        megabytes == 0
            ? String(localized: "No Limit")
            : ByteCountFormatter.string(fromByteCount: Int64(megabytes) * 1_000_000, countStyle: .file)
    }
}

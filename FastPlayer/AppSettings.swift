import SwiftUI

/// UserDefaults keys and option types shared by the player, Settings and the cache.
enum SettingsKey {
    static let textSize = "textSize"
    static let subtitleDefault = "subtitleDefault"
    static let waveformCacheLimitMB = "waveformCacheLimitMB"
    static let recentStreamURLs = "recentStreamURLs"
    static let volume = "volume"
    static let muted = "muted"
    static let defaultSpeed = "defaultSpeed"
    static let preservePitch = "preservePitch"
    static let resumeEnabled = "resumeEnabled"
    static let pauseOtherWindows = "pauseOtherWindows"
    static let skipBackInterval = "skipBackInterval"
    static let skipForwardInterval = "skipForwardInterval"
    static let resumePositions = "resumePositions"
}

/// Playback values stored in UserDefaults: new windows and the menus read the same values.
enum PlaybackDefaults {
    static let skipChoices = [5, 10, 15, 30]
    static let defaultSkipBack = 5
    static let defaultSkipForward = 5
    static let minimumSpeed: Float = 0.5
    static let maximumSpeed: Float = 4
    static let defaultSpeedChoices: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    static var skipBackInterval: Double {
        let stored = UserDefaults.standard.integer(forKey: SettingsKey.skipBackInterval)
        return Double(skipChoices.contains(stored) ? stored : defaultSkipBack)
    }

    static var skipForwardInterval: Double {
        let stored = UserDefaults.standard.integer(forKey: SettingsKey.skipForwardInterval)
        return Double(skipChoices.contains(stored) ? stored : defaultSkipForward)
    }

    static var defaultSpeed: Float {
        let stored = UserDefaults.standard.object(forKey: SettingsKey.defaultSpeed) as? Double ?? 1
        return min(maximumSpeed, max(minimumSpeed, Float(stored)))
    }

    static var preservePitch: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.preservePitch) as? Bool ?? true
    }

    static var resumeEnabled: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.resumeEnabled) as? Bool ?? true
    }

    static var pauseOtherWindows: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.pauseOtherWindows) as? Bool ?? true
    }

    static var storedVolume: Double? {
        UserDefaults.standard.object(forKey: SettingsKey.volume) as? Double
    }

    static var storedMuted: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.muted) as? Bool ?? false
    }
}

/// Remembers a playback position per local file (path + size + modification date).
/// The dictionary is capped so it can never grow without bound.
/// Where to resume long local files, per file. One rule decides every write, including
/// clearing: an entry only changes when the writing window's activity (its last play, or the
/// user's last seek) is at least as new as the activity already stored. A cleared position is
/// kept as a tombstone (time 0) with its activity, so an older window can't bring it back.
enum ResumeStore {
    struct Entry: Codable {
        /// 0 means "cleared": start from the beginning.
        let time: Double
        /// When the entry was written. Used only for the least-recently-saved cap.
        let savedAt: Date
        /// When the writing window last played or the user last seeked.
        let activity: Date?
    }

    static let maxEntries = 200
    static let minimumDuration: Double = 10 * 60
    static let endMargin: Double = 30

    static func identifier(for url: URL) -> String? {
        guard url.isFileURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        else { return nil }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        // Full precision: two versions saved within the same second still differ.
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.standardizedFileURL.path)|\(size)|\(modified)"
    }

    static func position(for url: URL) -> Double? {
        identifier(for: url).flatMap { position(identifier: $0) }
    }

    static func position(identifier: String) -> Double? {
        guard let time = load()[identifier]?.time, time > 0 else { return nil }
        return time
    }

    static func save(_ time: Double, for url: URL, duration: Double, activity: Date = Date()) {
        guard let identifier = identifier(for: url) else { return }
        save(time, identifier: identifier, duration: duration, activity: activity)
    }

    /// Records the playhead of a window. The start (0) and the last `endMargin` seconds clear
    /// the position. Files shorter than `minimumDuration` are never stored. Windows pass the
    /// identifier captured when the file was opened, so a file replaced on disk since then
    /// doesn't inherit the old recording's position.
    static func save(_ time: Double, identifier: String, duration: Double, activity: Date) {
        guard duration >= minimumDuration else { return }
        let resumable = time > 0 && time < duration - endMargin
        save(resumable ? time : 0, identifier: identifier, activity: activity)
    }

    /// Clears the position, unless another window has newer activity.
    static func clear(for url: URL, activity: Date = Date()) {
        guard let identifier = identifier(for: url) else { return }
        save(0, identifier: identifier, activity: activity)
    }

    /// Used by the store itself and by the headless checks.
    static func save(_ time: Double, identifier: String, at date: Date = Date(), activity: Date? = nil) {
        var entries = load()
        let activityDate = activity ?? date
        if let existingActivity = entries[identifier]?.activity, existingActivity > activityDate {
            return
        }
        entries[identifier] = Entry(time: max(0, time), savedAt: date, activity: activityDate)
        if entries.count > maxEntries {
            let oldest = entries.sorted { $0.value.savedAt < $1.value.savedAt }
            for key in oldest.prefix(entries.count - maxEntries).map(\.key) {
                entries.removeValue(forKey: key)
            }
        }
        store(entries)
    }

    static var count: Int { load().count }

    static func removeAll() {
        UserDefaults.standard.removeObject(forKey: SettingsKey.resumePositions)
    }

    private static func load() -> [String: Entry] {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.resumePositions),
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data)
        else { return [:] }
        return entries
    }

    private static func store(_ entries: [String: Entry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: SettingsKey.resumePositions)
        }
    }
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

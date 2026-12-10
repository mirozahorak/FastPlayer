import Foundation
import UniformTypeIdentifiers

enum MediaType {
    case video
    case audio
    case unknown
}

extension Notification.Name {
    static let requestGoToTime = Notification.Name("FastPlayer.requestGoToTime")
    static let requestShortcutGuide = Notification.Name("FastPlayer.requestShortcutGuide")
    static let requestNewPlayerWindow = Notification.Name("FastPlayer.requestNewPlayerWindow")
    static let requestMediaFilePicker = Notification.Name("FastPlayer.requestMediaFilePicker")
    static let requestOpenMediaURLs = Notification.Name("FastPlayer.requestOpenMediaURLs")
    static let requestOpenLocation = Notification.Name("FastPlayer.requestOpenLocation")
    /// Posted by a window that starts playing; other windows pause when the setting is on.
    static let fastPlayerWillTerminate = Notification.Name("FastPlayer.fastPlayerWillTerminate")
}

enum MediaOpenUserInfoKey {
    static let urls = "urls"
    static let targetWindowNumber = "targetWindowNumber"
}

enum MediaFileSupport {
    // Only formats AVFoundation can actually decode. MKV, AVI, WMV, FLV, WebM and WMA were
    // listed before but fail with "Cannot Open" on macOS, so they are no longer claimed.
    // Keep this list in sync with CFBundleDocumentTypes in Info.plist.
    private static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mov"
    ]

    private static let audioExtensions: Set<String> = [
        "mp3", "aac", "wav", "flac", "m4a", "ogg", "aiff", "aif"
    ]

    static let importerContentTypes: [UTType] = (videoExtensions.union(audioExtensions))
        .compactMap { UTType(filenameExtension: $0) }

    /// Shown in Settings and the welcome screen.
    static let videoFormatsDescription = "MP4, M4V, MOV"
    static let audioFormatsDescription = "MP3, AAC, WAV, FLAC, M4A, OGG, AIFF"
    static let streamFormatsDescription = "HLS (.m3u8), HTTP(S) MP4, MP3, AAC"
    
    private static let supportedExtensions: Set<String> = videoExtensions.union(audioExtensions)
    
    static func isSupported(url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return supportedExtensions.contains(url.pathExtension.lowercased())
    }
    
    static func mediaType(for url: URL) -> MediaType {
        let fileExtension = url.pathExtension.lowercased()
        
        if videoExtensions.contains(fileExtension) {
            return .video
        }
        
        if audioExtensions.contains(fileExtension) {
            return .audio
        }
        
        return .unknown
    }
}

/// Addresses for File › Open URL…
enum StreamURL {
    enum ValidationError: Error, Equatable {
        case empty, notAWebAddress, missingHost
    }

    /// Accepts http and https addresses. A bare "example.com/live.m3u8" gets https:// added.
    static func validate(_ text: String) -> Result<URL, ValidationError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return .failure(.notAWebAddress) }
        guard let host = url.host(), !host.isEmpty, !host.contains(" ") else { return .failure(.missingHost) }
        return .success(url)
    }

    static let maxRecent = 8

    static var recent: [URL] {
        (UserDefaults.standard.stringArray(forKey: SettingsKey.recentStreamURLs) ?? []).compactMap(URL.init(string:))
    }

    static func remember(_ url: URL) {
        var list = recent.map(\.absoluteString).filter { $0 != url.absoluteString }
        list.insert(url.absoluteString, at: 0)
        UserDefaults.standard.set(Array(list.prefix(maxRecent)), forKey: SettingsKey.recentStreamURLs)
    }

    static func clearRecent() {
        UserDefaults.standard.removeObject(forKey: SettingsKey.recentStreamURLs)
    }
}

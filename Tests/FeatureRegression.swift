import Foundation
import AppKit
import AVFoundation

/// Checks for Open URL / streaming, the waveform cache limit and subtitle defaults.
/// Run through Tests/run-regressions.sh, which serves FIXTURES over http on 127.0.0.1.
/// Usage: FeatureRegression FIXTURE_DIR BASE_URL
@main
struct FeatureRegression {
    @MainActor static func main() async throws {
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
        let base = URL(string: CommandLine.arguments[2])!
        _ = NSApplication.shared

        // 1. Address validation and display names.
        func valid(_ text: String) -> URL? { if case .success(let url) = StreamURL.validate(text) { url } else { nil } }
        func failure(_ text: String) -> StreamURL.ValidationError? { if case .failure(let error) = StreamURL.validate(text) { error } else { nil } }
        check(valid("https://example.com/live/index.m3u8")?.host() == "example.com", "https URL accepted")
        check(valid("  example.com/a.m3u8 ")?.scheme == "https", "bare host gets https://")
        check(failure("") == .empty, "empty rejected")
        check(failure("ftp://example.com/a.mp3") == .notAWebAddress, "ftp rejected")
        check(failure("file:///tmp/a.mp3") == .notAWebAddress, "file URL rejected")
        check(failure("http://") == .missingHost, "missing host rejected")
        check(AppState.displayName(for: URL(string: "https://cdn.example.com/show/master.m3u8")!) == "cdn.example.com › master.m3u8", "stream display name")
        check(AppState.displayName(for: URL(fileURLWithPath: "/tmp/Song.mp3")) == "Song.mp3", "file display name")
        StreamURL.clearRecent()
        StreamURL.remember(URL(string: "https://a.example/1.m3u8")!)
        StreamURL.remember(URL(string: "https://b.example/2.m3u8")!)
        StreamURL.remember(URL(string: "https://a.example/1.m3u8")!)
        check(StreamURL.recent.map(\.host) == ["a.example", "b.example"], "recent URLs deduplicated, newest first")
        print("PASS URL validation, display names and recent URLs")

        // 2. Waveform cache limit: least recently used files go first.
        let cache = WaveformCacheManager.shared
        let dir = cache.cacheLocation!
        cache.clearAllCache()
        for index in 0..<10 {
            let file = dir.appendingPathComponent("test\(index).waveform")
            try Data(repeating: 1, count: 1000).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(index - 100))], ofItemAtPath: file.path)
        }
        check(cache.prune(maxBytes: 5500, maxFiles: 100) == 5, "size limit removes 5 files")
        var left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        check(left == (5..<10).map { "test\($0).waveform" }, "the 5 most recently used remain")
        check(cache.prune(maxBytes: nil, maxFiles: 3) == 2, "file-count limit")
        left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        check(left == ["test7.waveform", "test8.waveform", "test9.waveform"], "newest 3 remain")
        check(cache.prune(maxBytes: nil, maxFiles: 100) == 0, "no limit removes nothing")
        cache.clearAllCache()
        print("PASS waveform cache limit (LRU)")

        let state = AppState()
        current = state

        // 2b. Clicking the waveform moves the playhead at once, and it never goes back to the
        // old position while the seek finishes (it used to flash the old position).
        state.loadVideo(url: fixtures.appendingPathComponent("tone60s.wav"))
        try await waitUntil("local WAV ready") { state.duration > 50 && state.player?.currentItem?.status == .readyToPlay }
        // Starting playback must not flash "Buffering…": it pushed the waveform and times up.
        var flashedBuffering = false
        for _ in 0..<3 {
            state.playPause()
            let until = Date().addingTimeInterval(0.8)
            while Date() < until { flashedBuffering = flashedBuffering || state.isBuffering; try await Task.sleep(for: .milliseconds(10)) }
            if state.isPlaying { state.playPause(); try await Task.sleep(for: .milliseconds(100)) }
        }
        check(!flashedBuffering, "pressing Play on a local file never shows Buffering…")
        state.playPause()
        try await waitUntil("local WAV playing") { state.isPlaying }
        for (progress, from) in [(0.5, 0.0), (0.1, 30.0), (0.8, 6.0)] {
            let target = progress * state.duration
            state.seekToProgress(progress)
            check(abs(state.currentTime - target) < 0.01, "playhead moves at once to \(target) s")
            let deadline = Date().addingTimeInterval(1)
            while Date() < deadline {
                let shown = state.currentTime
                check(shown >= target - 0.05 && shown < target + 1.5, "playhead stays near \(target) s after a seek from \(from) s (shows \(shown))")
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        print("PASS Play shows no buffering blip; seeking moves the playhead without flashing the old position")

        // 3. Progressive audio over http: no waveform, detected as audio, plays.
        state.loadVideo(url: base.appendingPathComponent("tone.wav"))
        try await waitUntil("remote WAV ready") { state.duration > 2 && state.currentMediaType == .audio && state.isPlaying }
        check(state.isRemote && !state.isLive && state.waveformData.isEmpty && !state.isGeneratingWaveform, "remote WAV: no waveform")
        check(state.playbackError == nil, "remote WAV: no error")
        print("PASS progressive http audio (\(state.duration) s)")

        // 4. A missing stream fails with a retryable error.
        let missing = base.appendingPathComponent("missing.m3u8")
        state.loadVideo(url: missing)
        try await waitUntil("404 reported") { state.playbackError != nil }
        check(state.failedURL == missing, "failed URL kept for Retry")
        print("PASS missing stream reports an error")

        let hasFFmpeg = FileManager.default.fileExists(atPath: fixtures.appendingPathComponent("vod/index.m3u8").path)
        if hasFFmpeg {
            // 5. HLS video on demand.
            state.loadVideo(url: base.appendingPathComponent("vod/index.m3u8"))
            try await waitUntil("HLS VOD playing") { state.duration > 5 && state.isPlaying && state.currentMediaType == .video }
            check(!state.isLive && state.playbackError == nil, "HLS VOD is not live")
            print("PASS HLS VOD (\(state.duration) s, video)")

            // 6. A playlist without EXT-X-ENDLIST is live.
            state.loadVideo(url: base.appendingPathComponent("live/index.m3u8"))
            try await waitUntil("HLS live detected") { state.isLive }
            state.seek(seconds: 3)
            check(state.currentTime < 3 || state.isLive, "live streams ignore seeking")
            print("PASS HLS live detection")

            // 6b. An audio-only live stream switches to the audio layout.
            state.loadVideo(url: base.appendingPathComponent("radio/index.m3u8"))
            try await waitUntil("audio-only HLS detected") { state.isLive && state.currentMediaType == .audio }
            print("PASS audio-only live HLS uses the audio layout")

            // 7. Subtitle defaults: Off hides forced variants and selects none.
            UserDefaults.standard.set(SubtitleDefault.off.rawValue, forKey: SettingsKey.subtitleDefault)
            let subs = fixtures.appendingPathComponent("tracks_subs.mp4")
            state.loadVideo(url: subs)
            try await waitUntil("subtitle group loaded") { state.subtitleGroup != nil && state.audioGroup != nil }
            check(state.selectedSubtitle == nil, "subtitles off by default")
            check(state.visibleSubtitleOptions.count == 2, "forced variants hidden (\(state.visibleSubtitleOptions.map(\.displayName)))")
            check(state.visibleSubtitleOptions.allSatisfy { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }, "no forced option listed")
            let applied = state.player?.currentItem?.currentMediaSelection.selectedMediaOption(in: state.subtitleGroup!)
            check(applied == nil || applied!.hasMediaCharacteristic(.containsOnlyForcedSubtitles), "Off applies at most a forced track")

            // Preferred language picks a matching full track.
            UserDefaults.standard.set(SubtitleDefault.preferredLanguage.rawValue, forKey: SettingsKey.subtitleDefault)
            state.loadVideo(url: subs)
            try await waitUntil("subtitle group reloaded") { state.subtitleGroup != nil }
            let preferred = Locale.preferredLanguages.map { Locale.Language(identifier: $0).languageCode }
            if let chosen = state.selectedSubtitle {
                check(preferred.contains(Locale.Language(identifier: chosen.extendedLanguageTag ?? "").languageCode), "chosen subtitle matches a preferred language")
            } else {
                check(!state.visibleSubtitleOptions.contains { option in preferred.contains(Locale.Language(identifier: option.extendedLanguageTag ?? "").languageCode) },
                      "no subtitle chosen only when none matches")
            }
            UserDefaults.standard.removeObject(forKey: SettingsKey.subtitleDefault)
            print("PASS subtitle defaults")
        } else {
            print("SKIP HLS and subtitle checks: ffmpeg not found, so no HLS fixtures")
        }

        state.cleanup()
        print("PASS all feature checks")
    }

    @MainActor static var current: AppState?

    @MainActor static func waitUntil(_ what: String, timeout: Double = 15, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                let s = current
                fatalError("Timed out waiting for: \(what). duration=\(s?.duration ?? -1) type=\(String(describing: s?.currentMediaType)) playing=\(s?.isPlaying ?? false) live=\(s?.isLive ?? false) error=\(s?.playbackError ?? "-") status=\(s?.player?.currentItem?.status.rawValue ?? -1)")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    static func check(_ condition: Bool, _ what: String) {
        if !condition { fatalError("FAIL \(what)") }
    }
}

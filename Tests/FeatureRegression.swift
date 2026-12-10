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
        func languageTag(_ option: AVMediaSelectionOption?) -> String? {
            guard let option else { return nil }
            return option.extendedLanguageTag ?? option.locale?.identifier
        }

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

            // 6. A playlist without EXT-X-ENDLIST is live. The window comes from a looping
            // file at 0.5×: live plays at 1× and doesn't inherit the loop.
            state.setSpeed(0.5)
            if !state.isLooping { state.toggleLoop() }
            state.loadVideo(url: base.appendingPathComponent("live/index.m3u8"))
            try await waitUntil("HLS live detected") { state.isLive }
            check(state.playbackRate == 1, "live detection resets the rate to 1× (got \(state.playbackRate))")
            check(state.player?.actionAtItemEnd == .pause, "a live stream doesn't loop when the broadcast ends")
            // The Loop command is ignored on live streams; setting the state directly must
            // still leave the broadcast stopping at its end.
            state.isLooping = false
            state.isLooping = true
            check(state.player?.actionAtItemEnd == .pause, "Loop state on a live stream keeps it from looping")
            state.isLooping = false
            state.seek(seconds: 3)
            check(state.currentTime < 3 || state.isLive, "live streams ignore seeking")
            print("PASS HLS live detection and 1× live rate")

            // 6a. A stream still connecting must not start once another window has started
            // playing: that window's play request supersedes the stream's autoplay.
            let local = AppState()
            local.loadVideo(url: fixtures.appendingPathComponent("tracks_subs.mp4"))
            try await waitUntil("local file ready") { local.duration > 0 }
            state.loadVideo(url: base.appendingPathComponent("vod/index.m3u8"))
            local.playPause()
            try await Task.sleep(for: .seconds(3))
            check(local.isPlaying, "the window started last keeps playing")
            check(!state.isPlaying, "the superseded stream doesn't start by itself")
            check(NowPlaying.shared.owner === local, "Now Playing stays with the window started last")
            local.cleanup()
            print("PASS a connecting stream doesn't take over a window started later")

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

            // 8. Audio/subtitle choices must reach the loop replicas queued by AVPlayerLooper.
            state.loadVideo(url: subs)
            try await waitUntil("audio group for loop replicas") { state.audioGroup != nil && state.duration > 0 }
            let audioGroup = state.audioGroup!
            let otherAudio = audioGroup.options.first { $0 != state.selectedAudio }
            if let otherAudio {
                let chosenLanguage = languageTag(otherAudio)
                let chosenCharacteristics = AppState.characteristicSignature(otherAudio)
                state.toggleLoop()
                state.playPause()
                try await waitUntil("looping video playing") { state.isPlaying }
                let beforeReplica = state.player?.currentItem
                state.selectAudio(otherAudio)
                check(state.player?.currentItem?.currentMediaSelection.selectedMediaOption(in: audioGroup) == otherAudio,
                      "audio selection applied to the playing item")
                state.seek(seconds: max(0, state.duration - 0.5))
                try await waitUntil("audio selection on loop replica") {
                    guard let current = state.player?.currentItem, current !== beforeReplica else { return false }
                    return current.currentMediaSelection.selectedMediaOption(in: audioGroup) == otherAudio
                }
                check(state.player?.currentItem !== beforeReplica, "looper advanced to a replica")
                print("PASS audio selection carried into loop replicas")

                // Turning Loop off builds a new item with its own selection groups. The chosen
                // tracks must be mapped by language/characteristics, not reused as objects.
                let subtitleChoice = state.visibleSubtitleOptions.first
                let chosenSubtitleLanguage = languageTag(subtitleChoice)
                if let subtitleChoice { state.selectSubtitle(subtitleChoice) }
                state.toggleLoop()
                try await waitUntil("tracks restored after Loop off") {
                    guard let group = state.audioGroup,
                          let restored = state.selectedAudio,
                          let applied = state.player?.currentItem?.currentMediaSelection.selectedMediaOption(in: group)
                    else { return false }
                    return applied == restored
                        && AppState.sameLanguage(languageTag(restored), chosenLanguage)
                }
                let restoredAudio = state.selectedAudio
                check(restoredAudio != nil, "Loop off restores an audio selection")
                check(AppState.sameLanguage(languageTag(restoredAudio), chosenLanguage),
                      "Loop off keeps the audio language")
                check(AppState.characteristicSignature(restoredAudio!) == chosenCharacteristics,
                      "Loop off keeps the audio characteristics")
                if let restoredAudio, let group = state.audioGroup {
                    check(state.player?.currentItem?.currentMediaSelection.selectedMediaOption(in: group) == restoredAudio,
                          "Loop off applies the restored audio track")
                }
                if let subtitleChoice, let group = state.subtitleGroup {
                    try await waitUntil("subtitle restored after Loop off") { state.selectedSubtitle != nil }
                    let restored = state.selectedSubtitle
                    check(AppState.sameLanguage(languageTag(restored), chosenSubtitleLanguage),
                          "Loop off keeps the subtitle language")
                    check(AppState.characteristicSignature(restored!) == AppState.characteristicSignature(subtitleChoice),
                          "Loop off keeps the subtitle characteristics")
                    check(state.player?.currentItem?.currentMediaSelection.selectedMediaOption(in: group) == restored,
                          "Loop off applies the restored subtitle track")
                    print("PASS audio and subtitle selections restored after Loop off")
                } else {
                    print("PASS audio selection restored after Loop off (no subtitle track available)")
                }
                state.cleanup()
            } else {
                print("SKIP loop-replica audio check: only one audio track")
                state.cleanup()
            }

            // 9. Two audio tracks with the same language and label: Loop off must restore the
            // exact track the user chose, not the first one that matches.
            let sameLanguage = fixtures.appendingPathComponent("tracks_same_language.mp4")
            if FileManager.default.fileExists(atPath: sameLanguage.path) {
                state.loadVideo(url: sameLanguage)
                try await waitUntil("same-language audio group") { state.audioGroup != nil && state.duration > 0 }
                let group = state.audioGroup!
                check(group.options.count == 2, "fixture has two audio tracks (\(group.options.count))")
                let second = group.options.first { $0 != state.selectedAudio } ?? group.options[1]
                state.selectAudio(second)
                state.toggleLoop()
                try await Task.sleep(for: .milliseconds(300))
                state.toggleLoop()
                try await waitUntil("exact track restored after Loop off") {
                    guard let newGroup = state.audioGroup, newGroup !== group, let restored = state.selectedAudio
                    else { return false }
                    return state.player?.currentItem?.currentMediaSelection.selectedMediaOption(in: newGroup) == restored
                }
                let restored = state.selectedAudio!
                check((restored.propertyList() as AnyObject).isEqual(second.propertyList()),
                      "Loop off restores the second of two same-language tracks")
                // Quick toggles build and discard replacement items; a late restoration from a
                // discarded item must not win.
                state.toggleLoop(); state.toggleLoop(); state.toggleLoop(); state.toggleLoop()
                try await Task.sleep(for: .milliseconds(800))
                try await waitUntil("tracks settled after quick Loop toggles") {
                    guard let newGroup = state.audioGroup, let restored = state.selectedAudio,
                          let item = state.player?.currentItem
                    else { return false }
                    return item.currentMediaSelection.selectedMediaOption(in: newGroup) == restored
                }
                let afterToggles = state.selectedAudio!
                check((afterToggles.propertyList() as AnyObject).isEqual(second.propertyList()),
                      "quick Loop toggles keep the chosen track")
                let liveGroup = try await state.player!.currentItem!.asset.loadMediaSelectionGroup(for: .audible)
                check(liveGroup == state.audioGroup, "the published track group belongs to the current item")
                state.cleanup()
                print("PASS Loop off restores the exact track among same-language tracks")
            }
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

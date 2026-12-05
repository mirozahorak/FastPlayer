import SwiftUI
import AVFoundation
import Combine
import AppKit

class AppState: ObservableObject, MenuActions {
    @Published var player: AVPlayer?
    @Published var isPlaying = false
    @Published var playbackRate: Float = 1.0 {
        didSet {
            guard playbackRate != oldValue else { return }
            player?.defaultRate = playbackRate
            if isPlaying { player?.rate = playbackRate }
        }
    }
    @Published var isLooping = false {
        // When looping, keep the player running at the end of the item instead of pausing;
        // the end-of-item handler seeks back to zero. Avoids a paused blip at each loop.
        didSet { player?.actionAtItemEnd = isLooping ? .none : .pause }
    }
    @Published var audioGroup: AVMediaSelectionGroup?
    @Published var subtitleGroup: AVMediaSelectionGroup?
    @Published var selectedAudio: AVMediaSelectionOption?
    @Published var selectedSubtitle: AVMediaSelectionOption?
    /// Subtitle tracks shown in the menu. Forced-only tracks are hidden: they are picked
    /// automatically to match the audio language.
    @Published var visibleSubtitleOptions: [AVMediaSelectionOption] = []
    /// True for http(s) media: no waveform, no security scope, buffering and live states apply.
    @Published var isRemote = false
    /// A live stream has no fixed duration and can't be scrubbed like a file.
    @Published var isLive = false
    /// The player is waiting for network data (`timeControlStatus == .waitingToPlayAtSpecifiedRate`).
    @Published var isBuffering = false
    /// The last URL that failed to load, so the error alert can offer Retry.
    @Published var failedURL: URL?
    weak var hostWindow: NSWindow?
    @Published var waveformData: [Float] = []
    @Published var currentTime: Double = 0.0
    @Published var duration: Double = 0.0
    @Published var isGeneratingWaveform = false
    @Published var currentFileURL: URL?
    @Published var currentMediaType: MediaType = .unknown
    
    @Published var playbackError: String?
    @Published var volume: Double = 1 {
        didSet { if volume != oldValue { player?.volume = Float(volume) } }
    }
    @Published var isMuted = false
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var playbackObserver: NSKeyValueObservation?
    private var volumeObserver: NSKeyValueObservation?
    private var muteObserver: NSKeyValueObservation?
    private var rateObserver: NSKeyValueObservation?
    private var presentationSizeObserver: NSKeyValueObservation?
    private var connectTimeoutTask: Task<Void, Never>?
    /// AVPlayer reports a brief "waiting to play" every time playback starts, even for local
    /// files. Showing "Buffering…" for that blip made the timeline jump, so it shows only
    /// after a wait this long.
    static let bufferingDisplayDelay: Duration = .milliseconds(600)
    private var bufferingTask: Task<Void, Never>?
    /// How long a stream may take to become playable before FastPlayer gives up.
    static let streamConnectTimeout: Duration = .seconds(20)
    private var endObserver: NSObjectProtocol?
    private var waveformTask: Task<Void, Never>?
    private var waveformTimeoutTask: Task<Void, Never>?
    private var waveformWorker: Task<[Float], Error>?
    @Published var waveformProgress = 0.0
    @Published var waveformError: String?
    private var durationTask: Task<Void, Never>?
    private var accessedURL: URL?
    private var generation = UUID()
    private var waveformGeneration = UUID()
    /// While a seek is in flight the time observer can still report the old position, which
    /// made the playhead jump back for a moment after a click. Its ticks are ignored until the
    /// latest seek completes.
    private var pendingSeekID = 0
    private var isSeekPending = false
    
    init() {}
    
    func openFile() {
        NotificationCenter.default.post(name: .requestMediaFilePicker, object: self)
    }

    func openLocation() {
        NotificationCenter.default.post(name: .requestOpenLocation, object: self)
    }
    
    func playPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            if duration > 0 && currentTime >= duration - 0.05 {
                performSeek(to: 0)
            }
            player.playImmediately(atRate: playbackRate)
        }
    }

    func stop() {
        player?.pause()
        isPlaying = false
        performSeek(to: 0)
    }

    func seekToStart() {
        performSeek(to: 0)
    }
    
    func rewind() { seek(seconds: currentTime - 5) }
    func forward() { seek(seconds: currentTime + 5) }
    func seek(seconds: Double) {
        guard seconds.isFinite, duration > 0, !isLive else { return }
        performSeek(to: min(duration, max(0, seconds)))
    }

    /// Moves the playhead to `seconds` at once and keeps it there until the player has caught up.
    /// Local files seek to the exact time, so the playhead lands where it was clicked.
    private func performSeek(to seconds: Double) {
        guard let player else { currentTime = seconds; return }
        pendingSeekID &+= 1
        let id = pendingSeekID
        isSeekPending = true
        currentTime = seconds
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        let tolerance: CMTime = isRemote ? .positiveInfinity : .zero
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.pendingSeekID == id else { return }
                self.isSeekPending = false
            }
        }
    }

    func selectAudio(_ option: AVMediaSelectionOption) {
        guard let audioGroup else { return }
        player?.currentItem?.select(option, in: audioGroup)
        selectedAudio = option
        // With subtitles off, keep forced subtitles in step with the new audio language.
        if selectedSubtitle == nil { selectSubtitle(nil) }
    }
    /// Selecting nil means "Off": only a forced track in the audio's language is shown.
    func selectSubtitle(_ option: AVMediaSelectionOption?) {
        guard let subtitleGroup else { return }
        let applied = option ?? Self.forcedSubtitle(in: subtitleGroup, matching: selectedAudio)
        player?.currentItem?.select(applied, in: subtitleGroup)
        selectedSubtitle = option
    }

    static func forcedSubtitle(in group: AVMediaSelectionGroup, matching audio: AVMediaSelectionOption?) -> AVMediaSelectionOption? {
        guard let language = audio?.extendedLanguageTag ?? audio?.locale?.identifier else { return nil }
        let forced = AVMediaSelectionGroup.mediaSelectionOptions(from: group.options, withMediaCharacteristics: [.containsOnlyForcedSubtitles])
        return forced.first { Self.sameLanguage($0.extendedLanguageTag ?? $0.locale?.identifier, language) }
    }

    static func sameLanguage(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return Locale.Language(identifier: a).languageCode == Locale.Language(identifier: b).languageCode
    }

    /// The default subtitle when a file opens, from Settings › Playback.
    private func applyDefaultSubtitle(in group: AVMediaSelectionGroup) {
        let visible = AVMediaSelectionGroup.mediaSelectionOptions(from: group.options, withoutMediaCharacteristics: [.containsOnlyForcedSubtitles])
        visibleSubtitleOptions = visible
        let mode = SubtitleDefault(rawValue: UserDefaults.standard.string(forKey: SettingsKey.subtitleDefault) ?? "") ?? .off
        var choice: AVMediaSelectionOption?
        if mode == .preferredLanguage {
            choice = AVMediaSelectionGroup.mediaSelectionOptions(from: visible, filteredAndSortedAccordingToPreferredLanguages: Locale.preferredLanguages).first
        }
        selectSubtitle(choice)
    }

    func skip(seconds: Double) { seek(seconds: currentTime + seconds) }
    func adjustVolume(_ delta: Double) { volume = min(1, max(0, volume + delta)) }
    func toggleMute() { isMuted.toggle(); player?.isMuted = isMuted }
    func toggleLoop() { isLooping.toggle() }
    func goToTime() { NotificationCenter.default.post(name: .requestGoToTime, object: self) }
    func toggleFullScreen() { hostWindow?.toggleFullScreen(nil) }
    static func parseTime(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for (index, part) in parts.enumerated() {
            guard let value = Double(part), value.isFinite, value >= 0,
                  index == 0 || value < 60 else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds.isFinite ? seconds : nil
    }

    func increaseSpeed() {
        playbackRate = min(10.0, playbackRate + 0.25)
    }
    
    func decreaseSpeed() {
        playbackRate = max(0.5, playbackRate - 0.25)
    }
    
    func resetSpeed() {
        playbackRate = 1.0
    }
    
    func cleanup() {
        generation = UUID()
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        presentationSizeObserver = nil
        bufferingTask?.cancel()
        bufferingTask = nil
        isBuffering = false
        waveformGeneration = UUID()
        isGeneratingWaveform = false
        waveformTimeoutTask?.cancel()
        waveformTimeoutTask = nil
        waveformTask?.cancel()
        waveformWorker?.cancel()
        durationTask?.cancel()
        waveformTask = nil
        waveformWorker = nil
        durationTask = nil
        if let player, let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObserver = nil
        playbackObserver = nil
        volumeObserver = nil
        muteObserver = nil
        rateObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if let accessedURL { accessedURL.stopAccessingSecurityScopedResource() }
        accessedURL = nil
        isPlaying = false
    }

    /// Opens a local file or an http(s) stream (HLS or a progressive file).
    func loadVideo(url: URL) {
        cleanup()
        let token = generation
        let remote = !url.isFileURL
        if !remote, url.startAccessingSecurityScopedResource() { accessedURL = url }
        isRemote = remote
        isLive = false
        failedURL = nil
        currentFileURL = url
        currentMediaType = MediaFileSupport.mediaType(for: url)
        // A stream's kind is unknown until it plays; start with the video layout
        // (presentationSize below switches it to audio if there is no picture).
        if remote && currentMediaType == .unknown { currentMediaType = .video }
        pendingSeekID &+= 1
        isSeekPending = false
        currentTime = 0
        duration = 0
        waveformData = []
        audioGroup = nil
        subtitleGroup = nil
        selectedAudio = nil
        selectedSubtitle = nil
        visibleSubtitleOptions = []
        playbackError = nil
        isGeneratingWaveform = false
        if remote { StreamURL.remember(url) } else { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        player = newPlayer
        newPlayer.defaultRate = playbackRate
        newPlayer.volume = Float(volume)
        newPlayer.isMuted = isMuted
        // Default is NO on macOS, which let the display dim and sleep in the middle of a video.
        newPlayer.preventsDisplaySleepDuringVideoPlayback = true
        newPlayer.actionAtItemEnd = isLooping ? .none : .pause
        // FastPlayer picks the subtitle itself (Settings › Playback); the automatic choice
        // used to start on "Forced" tracks.
        newPlayer.appliesMediaSelectionCriteriaAutomatically = false
        volumeObserver = newPlayer.observe(\.volume, options: [.new]) { [weak self] player, _ in
            let value = Double(player.volume)
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.volume = value
            }
        }
        muteObserver = newPlayer.observe(\.isMuted, options: [.new]) { [weak self] player, _ in
            let value = player.isMuted
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.isMuted = value
            }
        }
        rateObserver = newPlayer.observe(\.rate, options: [.new]) { [weak self] player, _ in
            let value = player.rate
            guard value > 0 else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.playbackRate = value
            }
        }
        playbackObserver = newPlayer.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                // Waiting still counts as playing for the Play/Pause button; the status line shows buffering.
                self.isPlaying = status != .paused
                self.bufferingTask?.cancel()
                self.bufferingTask = nil
                if status == .waitingToPlayAtSpecifiedRate {
                    self.bufferingTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: Self.bufferingDisplayDelay)
                        guard !Task.isCancelled, let self, self.generation == token else { return }
                        self.isBuffering = true
                    }
                } else {
                    self.isBuffering = false
                }
            }
        }
        let displayName = Self.displayName(for: url)
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            let status = item.status
            let detail = item.error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                switch status {
                case .readyToPlay:
                    self.connectTimeoutTask?.cancel()
                    if remote {
                        self.player?.playImmediately(atRate: self.playbackRate)
                        self.detectAudioOnlyStream(token: token)
                    }
                case .failed:
                    // AVFoundation's own text is often just "Cannot Open", so name the file and the likely cause.
                    self.fail(remote
                        ? String(localized: "FastPlayer couldn’t play the stream at \(displayName). Check the address and your connection.\n\n\(detail ?? "")")
                        : String(localized: "“\(displayName)” can’t be played. The file may be damaged or incomplete, or it uses a codec macOS can’t decode."),
                        url: url)
                default: break
                }
            }
        }
        if remote {
            presentationSizeObserver = item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
                let hasPicture = item.presentationSize.width > 0
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, hasPicture else { return }
                    self.currentMediaType = .video
                }
            }
            connectTimeoutTask = Task { [weak self] in
                do { try await Task.sleep(for: Self.streamConnectTimeout) } catch { return }
                guard let self, self.generation == token, self.player?.currentItem?.status != .readyToPlay else { return }
                self.player?.pause()
                self.fail(String(localized: "The stream at \(displayName) didn’t start within 20 seconds. The server may be slow or unreachable."), url: url)
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                // Looping keeps playing; timeControlStatus reports the real state, so do not
                // force isPlaying to false here (that raced the status observer).
                if self.isLooping {
                    self.performSeek(to: 0)
                    self.player?.playImmediately(atRate: self.playbackRate)
                } else {
                    self.isPlaying = false
                }
            }
        }
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, !self.isSeekPending, time.seconds.isFinite else { return }
                self.currentTime = time.seconds
            }
        }
        durationTask = Task { [weak self] in
            let asset = item.asset
            let loaded = try? await asset.load(.duration)
            if !Task.isCancelled, let loaded, let self, self.generation == token {
                if loaded.isIndefinite {
                    self.isLive = true
                } else if loaded.seconds.isFinite, loaded.seconds >= 0 {
                    self.duration = loaded.seconds
                }
            }
            let audio = try? await asset.loadMediaSelectionGroup(for: .audible)
            let subtitles = try? await asset.loadMediaSelectionGroup(for: .legible)
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.audioGroup = audio
            self.subtitleGroup = subtitles
            if let audio { self.selectedAudio = item.currentMediaSelection.selectedMediaOption(in: audio) }
            if let subtitles { self.applyDefaultSubtitle(in: subtitles) }
        }
        // Waveforms need the whole file, so streams get a plain progress bar instead.
        if remote { waveformError = nil } else { startWaveform(for: url) }
    }

    /// Streams start in the video layout. Once playable, one with no picture (an MP3 URL,
    /// an audio-only HLS radio stream) switches to the audio layout.
    private func detectAudioOnlyStream(token: UUID) {
        Task { [weak self] in
            // HLS reports its variant's tracks a moment after readyToPlay.
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, self.generation == token, let item = self.player?.currentItem,
                  item.presentationSize == .zero else { return }
            let hasVideo = item.tracks.contains { $0.assetTrack?.mediaType == .video }
            let hasAudio = item.tracks.contains { $0.assetTrack?.mediaType == .audio }
            if !hasVideo && hasAudio { self.currentMediaType = .audio }
        }
    }

    private func fail(_ message: String, url: URL) {
        connectTimeoutTask?.cancel()
        bufferingTask?.cancel()
        isBuffering = false
        failedURL = url
        playbackError = message
        // The waveform reader fails on the same file; its "Cannot Open" + Retry line was noise.
        cancelWaveform()
        waveformError = nil
    }

    func retryFailedURL() {
        guard let failedURL else { return }
        loadVideo(url: failedURL)
    }

    /// The file name, or for a stream its host and last path component.
    static func displayName(for url: URL) -> String {
        guard !url.isFileURL else { return url.lastPathComponent }
        let last = url.lastPathComponent
        return [url.host(), last.isEmpty || last == "/" ? nil : last].compactMap { $0 }.joined(separator: " › ")
    }

    func cancelWaveform() {
        waveformTimeoutTask?.cancel()
        waveformTimeoutTask = nil
        waveformTask?.cancel()
        waveformWorker?.cancel()
        waveformTask = nil
        waveformWorker = nil
        isGeneratingWaveform = false
        waveformError = String(localized: "Waveform generation cancelled.")
    }

    func retryWaveform() {
        guard let currentFileURL else { return }
        startWaveform(for: currentFileURL)
    }

    private func startWaveform(for url: URL) {
        cancelWaveform()
        waveformError = nil
        waveformProgress = 0
        let token = UUID()
        waveformGeneration = token
        if let cached = WaveformCacheManager.shared.loadWaveformData(for: url) {
            waveformData = cached
            return
        }
        isGeneratingWaveform = true
        let worker = Task.detached(priority: .utility) { [weak self] in
            try await WaveformGenerator.generate(for: url) { [weak self] peaks, progress in
                await MainActor.run { [weak self] in
                    guard let self, self.waveformGeneration == token, self.isGeneratingWaveform else { return }
                    self.waveformData = peaks
                    self.waveformProgress = progress
                }
            }
        }
        waveformWorker = worker
        waveformTimeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard let self, self.waveformGeneration == token, self.isGeneratingWaveform else { return }
            self.cancelWaveform()
            self.waveformError = String(localized: "Waveform generation timed out. Try reopening the file or retry.")
        }
        waveformTask = Task { [weak self] in
            do {
                let result = try await worker.value
                guard !Task.isCancelled, let self, self.waveformGeneration == token else { return }
                self.waveformData = result
                self.isGeneratingWaveform = false
                self.waveformTimeoutTask?.cancel()
                self.waveformTimeoutTask = nil
                self.waveformProgress = 1
                WaveformCacheManager.shared.saveWaveformData(result, for: url)
            } catch {
                guard !Task.isCancelled, let self, self.waveformGeneration == token else { return }
                self.isGeneratingWaveform = false
                self.waveformTimeoutTask?.cancel()
                self.waveformTimeoutTask = nil
                self.waveformError = error.localizedDescription
            }
        }
    }

    func seekToProgress(_ progress: Double) {
        guard player != nil, duration > 0, progress.isFinite, !isLive else { return }
        performSeek(to: min(1, max(0, progress)) * duration)
    }
    
    func timeString(from time: Double) -> String {
        guard time.isFinite, time >= 0, time < Double(Int.max) else { return "0:00" }
        let hours = Int(time) / 3600
        let minutes = (Int(time) % 3600) / 60
        let seconds = Int(time) % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%d:%02d", minutes, seconds)
        }
    }
    
}

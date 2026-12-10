import SwiftUI
import AVFoundation
import Combine
import AppKit

class AppState: ObservableObject, MenuActions {
    @Published var player: AVPlayer?
    @Published var isPlaying = false
    @Published var playbackRate: Float = 1.0 {
        didSet {
            let clamped = Self.clampSpeed(playbackRate)
            if clamped != playbackRate { playbackRate = clamped; return }
            guard playbackRate != oldValue else { return }
            // A rate reported by the player is not written back: a queued report could
            // otherwise restart a window that another window has just paused.
            if !isSyncingRateFromPlayer {
                player?.defaultRate = playbackRate
                if isPlaying { player?.rate = playbackRate }
            }
            NowPlaying.shared.update(self)
        }
    }
    @Published var isLooping = false {
        didSet {
            guard isLooping != oldValue else { return }
            if isRemote {
                // Streams keep the seek-to-zero loop; the end-of-item handler seeks back.
                player?.actionAtItemEnd = isLooping && !isLive ? .none : .pause
            } else if isLooping {
                installLooper()
            } else if looper != nil {
                exitLoop()
            } else {
                // Loop was switched off before the looper could be installed.
                player?.actionAtItemEnd = actionAtItemEndBeforeLoop ?? .pause
                actionAtItemEndBeforeLoop = nil
                if duration > 0, !isLive {
                    performSeek(to: min(duration, max(0, currentTime)))
                }
            }
            NowPlaying.shared.update(self)
        }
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
    /// True as soon as the player starts waiting, before the delayed "Buffering…" display.
    /// Now Playing uses it to stop its clock while the stream is stalled.
    @Published var isWaitingToPlay = false
    /// The last URL that failed to load, so the error alert can offer Retry.
    @Published var failedURL: URL?
    weak var hostWindow: NSWindow?
    @Published var waveformData: [Float] = []
    @Published var currentTime: Double = 0.0
    @Published var duration: Double = 0.0
    @Published var isGeneratingWaveform = false
    @Published var currentFileURL: URL?
    @Published var currentMediaType: MediaType = .unknown
    /// Embedded metadata for Now Playing / Control Center.
    var trackTitle: String?
    var trackArtist: String?
    var trackAlbum: String?
    var trackArtwork: Data?
    
    @Published var playbackError: String?
    /// Slider position 0…1. The player gets a cubic curve so quiet steps are still audible.
    @Published var volume: Double = 1 {
        didSet {
            let clamped = min(1, max(0, volume))
            if clamped != volume { volume = clamped; return }
            guard volume != oldValue else { return }
            player?.volume = Self.outputVolume(for: volume)
            UserDefaults.standard.set(volume, forKey: SettingsKey.volume)
        }
    }
    @Published var isMuted = false {
        didSet {
            guard isMuted != oldValue else { return }
            // A change that came from the player is not written back: that echo is what
            // made two quick toggles loop.
            if !isSyncingMuteFromPlayer { player?.isMuted = isMuted }
            UserDefaults.standard.set(isMuted, forKey: SettingsKey.muted)
        }
    }
    /// Shown in the status line after opening a long file at a remembered position.
    @Published var resumedFrom: Double?
    /// A short overlay for keyboard and media-key actions, also announced to VoiceOver.
    @Published var hudMessage: String?
    private var hudTask: Task<Void, Never>?
    private var pendingResumeTime: Double?
    /// The resume-store key of the file version that was opened (path, size, date).
    private var resumeIdentifier: String?
    private var resumeTimer: Task<Void, Never>?
    private var resumeBannerTask: Task<Void, Never>?
    private var wasPlaying = false
    private var cancellables = Set<AnyCancellable>()
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var playbackObserver: NSKeyValueObservation?
    private var muteObserver: NSKeyValueObservation?
    private var isSyncingMuteFromPlayer = false
    private var isSyncingRateFromPlayer = false
    /// When another window took over playback; the pause it causes is dated then, not when
    /// the status callback runs, so it can't look newer than that window's saves.
    private var handoffDate: Date?
    private var rateObserver: NSKeyValueObservation?
    private var presentationSizeObserver: NSKeyValueObservation?
    private var currentItemObservation: NSKeyValueObservation?
    private var looper: AVPlayerLooper?
    private var loopTemplateItem: AVPlayerItem?
    /// The queue's end behaviour before Loop took it over, restored when Loop is turned off.
    private var actionAtItemEndBeforeLoop: AVPlayer.ActionAtItemEnd?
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
    /// Loads title, artist and artwork; cancelled with the media it belongs to.
    private var metadataTask: Task<Void, Never>?
    private var accessedURL: URL?
    private var generation = UUID()
    private var waveformGeneration = UUID()
    /// While a seek is in flight the time observer can still report the old position, which
    /// made the playhead jump back for a moment after a click. Its ticks are ignored until the
    /// latest seek completes.
    private var pendingSeekID = 0
    private var isSeekPending = false
    /// Every player window, so a play request can pause the others synchronously. Pausing
    /// at the request (not when AVPlayer later reports it is playing) means the window asked
    /// last always wins, whatever order the asynchronous status callbacks arrive in.
    private static let windows = NSHashTable<AppState>.weakObjects()
    /// The window whose play request came last. It owns Now Playing and the media keys; a
    /// status callback from a window it superseded can't take them back.
    private static weak var latestPlayRequest: AppState?
    /// A stream starts by itself once ready, unless another window claims playback first.
    private var autoplayPending = false
    /// When this window last played or the user last seeked. Saved with resume entries so a
    /// stale window cannot overwrite a newer position.
    private var lastPlaybackActivity: Date?
    
    init() {
        if let stored = PlaybackDefaults.storedVolume {
            volume = min(1, max(0, stored))
        }
        isMuted = PlaybackDefaults.storedMuted
        playbackRate = Self.clampSpeed(PlaybackDefaults.defaultSpeed)

        Self.windows.add(self)

        NotificationCenter.default.publisher(for: .fastPlayerWillTerminate)
            .sink { [weak self] _ in
                // applicationWillTerminate posts this on the main thread. Save synchronously:
                // a Task or RunLoop hop can be lost when AppKit exits right afterwards.
                MainActor.assumeIsolated { self?.saveResumePosition() }
            }
            .store(in: &cancellables)

        // "Preserve pitch" applies to the open file too, not only to the next one.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.applyPitchAlgorithm() }
            }
            .store(in: &cancellables)
    }

    private static var pitchAlgorithm: AVAudioTimePitchAlgorithm {
        PlaybackDefaults.preservePitch ? .spectral : .varispeed
    }

    /// Updates the playing item, queued loop replicas and the loop template.
    private func applyPitchAlgorithm() {
        let algorithm = Self.pitchAlgorithm
        for item in queueItems() where item.audioTimePitchAlgorithm != algorithm {
            item.audioTimePitchAlgorithm = algorithm
        }
    }
    
    // MARK: MenuActions

    var hasMedia: Bool { player != nil }
    var isLiveMedia: Bool { isLive }
    var isVideoMedia: Bool { currentMediaType == .video }
    var isPlayingMedia: Bool { isPlaying }
    var isMutedMedia: Bool { isMuted }
    var isLoopingMedia: Bool { isLooping }

    func perform(_ action: ShortcutAction) {
        switch action {
        case .playPause: playPause()
        case .pause: pause()
        case .skipBackward: skip(seconds: -PlaybackDefaults.skipBackInterval)
        case .skipForward: skip(seconds: PlaybackDefaults.skipForwardInterval)
        case .skipBackwardFine: skip(seconds: -1)
        case .skipForwardFine: skip(seconds: 1)
        case .skipBackward30: skip(seconds: -30)
        case .skipForward30: skip(seconds: 30)
        case .goToStart: seekToStart()
        case .goToEnd: seekToEnd()
        case .goToTime: goToTime()
        case .toggleLoop: toggleLoop()
        case .speedUp: increaseSpeed()
        case .speedDown: decreaseSpeed()
        case .speedUpFine: increaseSpeedFine()
        case .speedDownFine: decreaseSpeedFine()
        case .resetSpeed: resetSpeed()
        case .volumeUp: adjustVolume(0.05)
        case .volumeDown: adjustVolume(-0.05)
        case .volumeMax: setVolume(1)
        case .volumeMin: setVolume(0)
        case .toggleMute: toggleMute()
        case .copyTime: copyCurrentTime()
        case .toggleFullScreen: toggleFullScreen()
        case .openFile: openFile()
        case .openURL: openLocation()
        case .newWindow: NotificationCenter.default.post(name: .requestNewPlayerWindow, object: self)
        case .showShortcuts: NotificationCenter.default.post(name: .requestShortcutGuide, object: self)
        }
    }

    func copyCurrentTime() {
        let text = timeString(from: currentTime)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showHUD(String(localized: "Copied \(text)"))
    }

    func showHUD(_ text: String) {
        hudMessage = text
        AccessibilityNotification.Announcement(text).post()
        hudTask?.cancel()
        hudTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.hudMessage = nil
        }
    }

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
            NowPlaying.shared.update(self)
        } else {
            if duration > 0 && currentTime >= duration - 0.05 {
                performSeek(to: 0)
            }
            autoplayPending = false
            claimPlayback()
            player.playImmediately(atRate: playbackRate)
        }
    }

    /// Called for every user or media-key play request (not for loop restarts): with
    /// "Pause other windows" on, every other window pauses before this one starts.
    func claimPlayback() {
        Self.latestPlayRequest = self
        NowPlaying.shared.begin(self)
        guard PlaybackDefaults.pauseOtherWindows else { return }
        let now = Date()
        for window in Self.windows.allObjects where window !== self {
            window.autoplayPending = false
            if window.isPlaying {
                // Save its position now, while it is still the newest activity for its file.
                window.saveResumePosition()
                window.handoffDate = now
                window.isPlaying = false
            }
            window.player?.pause()
        }
    }

    func play() {
        if !isPlaying { playPause() }
    }

    func pause() {
        guard isPlaying else { return }
        player?.pause()
    }

    func stop() {
        player?.pause()
        isPlaying = false
        performSeek(to: 0)
    }

    func seekToStart() {
        guard !isLive else { return }
        noteUserActivity()
        performSeek(to: 0)
    }

    func seekToEnd() {
        guard duration > 0, !isLive else { return }
        noteUserActivity()
        performSeek(to: duration)
    }

    /// Seeking from Now Playing / media keys.
    func seekTo(seconds: Double) {
        seek(seconds: seconds)
    }

    /// Media keys and the transport buttons share `skip(seconds:)` with the arrow keys, so
    /// they get the same clamp and HUD/VoiceOver feedback.
    func rewind() { skip(seconds: -PlaybackDefaults.skipBackInterval) }
    func forward() { skip(seconds: PlaybackDefaults.skipForwardInterval) }
    func skipBackward() { skip(seconds: -PlaybackDefaults.skipBackInterval) }
    func skipForward() { skip(seconds: PlaybackDefaults.skipForwardInterval) }
    func seek(seconds: Double) {
        guard seconds.isFinite, duration > 0, !isLive else { return }
        noteUserActivity()
        performSeek(to: min(duration, max(0, seconds)))
    }

    /// Zero while paused or stalled so Now Playing/Control Center does not keep advancing its
    /// clock during a buffer, while the Play/Pause button still treats "waiting" as playing.
    static func effectivePlaybackRate(isPlaying: Bool, isWaiting: Bool, rate: Float) -> Double {
        isPlaying && !isWaiting ? Double(rate) : 0
    }

    var effectivePlaybackRate: Double {
        Self.effectivePlaybackRate(isPlaying: isPlaying,
                                   isWaiting: isWaitingToPlay || isBuffering,
                                   rate: playbackRate)
    }

    /// Every explicit seek goes through here. It also cancels a resume that is still waiting
    /// for the duration, so Home/0 pressed while the file loads isn't overridden by it.
    private func noteUserActivity() {
        lastPlaybackActivity = Date()
        pendingResumeTime = nil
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
                // Streams seek with infinite tolerance, so the player can land away from the
                // target. Publish where it actually landed. (Local seeks are exact, and with
                // Loop on the player's clock runs across repeats, so keep the target there.)
                if self.isRemote, let landed = self.player?.currentTime().seconds, landed.isFinite {
                    self.currentTime = landed
                }
                NowPlaying.shared.update(self)
            }
        }
        NowPlaying.shared.update(self)
    }

    func selectAudio(_ option: AVMediaSelectionOption) {
        guard let audioGroup else { return }
        apply(to: queueItems(), selection: option, in: audioGroup)
        selectedAudio = option
        // With subtitles off, keep forced subtitles in step with the new audio language.
        if selectedSubtitle == nil { selectSubtitle(nil) }
    }
    /// Selecting nil means "Off": only a forced track in the audio's language is shown.
    func selectSubtitle(_ option: AVMediaSelectionOption?) {
        guard let subtitleGroup else { return }
        let applied = option ?? Self.forcedSubtitle(in: subtitleGroup, matching: selectedAudio)
        apply(to: queueItems(), selection: applied, in: subtitleGroup)
        selectedSubtitle = option
    }

    /// With AVPlayerLooper the replicas are already queued, so a track change has to reach
    /// every item, not just the one currently playing. The template is included even after
    /// it has left the queue, because future replicas are copied from it.
    private func queueItems() -> [AVPlayerItem] {
        var items: [AVPlayerItem]
        if let queue = player as? AVQueuePlayer {
            items = queue.items()
        } else {
            items = [player?.currentItem].compactMap { $0 }
        }
        if let template = loopTemplateItem, !items.contains(where: { $0 === template }) {
            items.append(template)
        }
        return items
    }

    private func apply(to items: [AVPlayerItem], selection: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        for item in items {
            item.select(selection, in: group)
        }
    }

    /// Re-applies the current audio/subtitle choices to one item (a new loop replica).
    private func applyMediaSelections(to item: AVPlayerItem?) {
        guard let item else { return }
        if let audioGroup, let selectedAudio {
            item.select(selectedAudio, in: audioGroup)
        }
        if let subtitleGroup {
            let applied = selectedSubtitle ?? Self.forcedSubtitle(in: subtitleGroup, matching: selectedAudio)
            item.select(applied, in: subtitleGroup)
        }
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

    private static let matchingCharacteristics: [AVMediaCharacteristic] = [
        .isMainProgramContent, .isAuxiliaryContent, .isOriginalContent,
        .containsOnlyForcedSubtitles, .easyToRead, .languageTranslation,
        .dubbedTranslation, .voiceOverTranslation, .enhancesSpeechIntelligibility,
        .transcribesSpokenDialogForAccessibility, .describesMusicAndSoundForAccessibility,
        .describesVideoForAccessibility
    ]

    /// The characteristics that distinguish otherwise same-language tracks (commentary,
    /// forced subtitles, accessibility variants). Options do not expose the full list, so
    /// compare a fixed set of relevant characteristics.
    static func characteristicSignature(_ option: AVMediaSelectionOption) -> [String] {
        matchingCharacteristics.filter { option.hasMediaCharacteristic($0) }.map(\.rawValue)
    }

    /// Finds the option in a replacement item's own group that corresponds to `option`.
    /// Options belong to their asset, so after Loop off rebuilds the item the old option
    /// object cannot be selected any more; match by language and media characteristics.
    static func matchingOption(for option: AVMediaSelectionOption?,
                               in group: AVMediaSelectionGroup) -> AVMediaSelectionOption? {
        guard let option else { return nil }
        // The property list names the exact track (it carries the persistent track ID), so
        // it tells apart two tracks with the same language and label. Same file, same IDs.
        if let exact = group.mediaSelectionOption(withPropertyList: option.propertyList()) {
            return exact
        }
        let language = option.extendedLanguageTag ?? option.locale?.identifier
        let characteristics = characteristicSignature(option)
        let candidates = group.options.filter { candidate in
            let candidateLanguage = candidate.extendedLanguageTag ?? candidate.locale?.identifier
            guard sameLanguage(candidateLanguage, language) else { return false }
            return characteristicSignature(candidate) == characteristics
        }
        return candidates.first { $0.displayName == option.displayName }
            ?? candidates.first
            ?? group.options.first { $0.displayName == option.displayName }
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

    func skip(seconds: Double) {
        let before = currentTime
        seek(seconds: currentTime + seconds)
        let moved = currentTime - before
        guard abs(moved) > 0.01 else { return }
        let amount = Int(abs(moved).rounded())
        showHUD(moved < 0 ? String(localized: "−\(amount) s") : String(localized: "+\(amount) s"))
    }

    func setVolume(_ position: Double) {
        volume = min(1, max(0, position))
        showHUD(String(localized: "Volume \(Int((volume * 100).rounded())) %"))
    }

    func adjustVolume(_ delta: Double) {
        setVolume(volume + delta)
    }

    func toggleMute() {
        isMuted.toggle()
        showHUD(String(localized: isMuted ? "Muted" : "Unmuted"))
    }

    func toggleLoop() {
        guard !isLive else { return }
        isLooping.toggle()
        showHUD(String(localized: isLooping ? "Loop On" : "Loop Off"))
    }
    func goToTime() { NotificationCenter.default.post(name: .requestGoToTime, object: self) }
    func toggleFullScreen() {
        guard isVideoMedia else { return }
        hostWindow?.toggleFullScreen(nil)
    }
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

    /// 0.5×–4×, rounded to two decimals so repeated steps do not drift.
    static func clampSpeed(_ rate: Float) -> Float {
        guard rate.isFinite else { return 1 }
        let clamped = min(PlaybackDefaults.maximumSpeed, max(PlaybackDefaults.minimumSpeed, rate))
        return (clamped * 100).rounded() / 100
    }

    /// Cubic curve: the bottom of the slider is quiet but still audible.
    static func outputVolume(for position: Double) -> Float {
        let clamped = min(1, max(0, position))
        return Float(clamped * clamped * clamped)
    }

    func setSpeed(_ rate: Float) {
        applySpeed(rate, announce: true)
    }

    /// Dragging the slider should not spam the HUD or VoiceOver.
    func setSpeedSilently(_ rate: Float) {
        applySpeed(rate, announce: false)
    }

    private func applySpeed(_ rate: Float, announce: Bool) {
        playbackRate = Self.clampSpeed(rate)
        if announce { showHUD(String(format: "%g×", playbackRate)) }
    }

    func adjustSpeed(by delta: Float) {
        setSpeed(playbackRate + delta)
    }

    func increaseSpeed() {
        adjustSpeed(by: 0.25)
    }
    
    func decreaseSpeed() {
        adjustSpeed(by: -0.25)
    }

    func increaseSpeedFine() {
        adjustSpeed(by: 0.05)
    }

    func decreaseSpeedFine() {
        adjustSpeed(by: -0.05)
    }
    
    func resetSpeed() {
        setSpeed(PlaybackDefaults.defaultSpeed)
    }
    
    func cleanup(saveResume: Bool = true) {
        if saveResume { saveResumePosition() }
        lastPlaybackActivity = nil
        resumeIdentifier = nil
        autoplayPending = false
        metadataTask?.cancel()
        metadataTask = nil
        NowPlaying.shared.clear(self)
        trackTitle = nil
        trackArtist = nil
        trackAlbum = nil
        trackArtwork = nil
        generation = UUID()
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        presentationSizeObserver = nil
        bufferingTask?.cancel()
        bufferingTask = nil
        isBuffering = false
        isWaitingToPlay = false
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
        muteObserver = nil
        rateObserver = nil
        currentItemObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        looper?.disableLooping()
        looper = nil
        loopTemplateItem = nil
        actionAtItemEndBeforeLoop = nil
        resumeTimer?.cancel()
        resumeTimer = nil
        resumeBannerTask?.cancel()
        resumeBannerTask = nil
        hudTask?.cancel()
        hudTask = nil
        hudMessage = nil
        pendingResumeTime = nil
        resumedFrom = nil
        wasPlaying = false
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if let accessedURL { accessedURL.stopAccessingSecurityScopedResource() }
        accessedURL = nil
        isPlaying = false
    }

    // MARK: Loop

    private func installLooper() {
        guard looper == nil, !isRemote, duration > 0,
              let queue = player as? AVQueuePlayer,
              let template = loopTemplateItem
        else { return }
        // Keep the current item first; the replicas follow it, so turning Loop on mid-play
        // does not move the playhead.
        if actionAtItemEndBeforeLoop == nil { actionAtItemEndBeforeLoop = queue.actionAtItemEnd }
        looper = AVPlayerLooper(player: queue, templateItem: template,
                               timeRange: .invalid,
                               existingItemsOrdering: .loopingItemsFollowExistingItems)
        // AVPlayerLooper advances by queueing replicas. `.none` would freeze the queue on
        // the first item and the "loop" would never actually play another pass.
        queue.actionAtItemEnd = .advance
    }

    /// Turning Loop off restores one normal item at the displayed position. The looper's
    /// queue can be empty after a repeat and its timeline is cumulative, so rebuilding is
    /// the only reliable way to leave the window with something Play can restart.
    private func exitLoop() {
        guard let queue = player as? AVQueuePlayer else {
            player?.actionAtItemEnd = actionAtItemEndBeforeLoop ?? .pause
            actionAtItemEndBeforeLoop = nil
            return
        }
        let position = currentTime
        let wasPlaying = isPlaying
        let previousAudio = selectedAudio
        let previousSubtitle = selectedSubtitle
        let token = generation
        looper?.disableLooping()
        looper = nil
        queue.actionAtItemEnd = actionAtItemEndBeforeLoop ?? .pause
        actionAtItemEndBeforeLoop = nil
        // Reuse the asset that is already open: the file may have been renamed or moved
        // since, and reopening its old path would fail.
        guard let asset = (loopTemplateItem ?? queue.currentItem)?.asset else { return }

        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = Self.pitchAlgorithm
        queue.removeAllItems()
        queue.insert(item, after: nil)
        loopTemplateItem = item
        attachItemObservers(to: item, token: token)

        // Load the selection groups for the rebuilt item and map the old choices onto them
        // (exact track first, then language and characteristics).
        Task { @MainActor [weak self] in
            let audio = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            let subtitles = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            // Loop toggled again while loading: this item was replaced, so its groups and
            // options would be applied to a different asset.
            guard let self, self.generation == token, self.loopTemplateItem === item else { return }
            self.audioGroup = audio
            self.subtitleGroup = subtitles

            let restoredAudio = audio.flatMap { Self.matchingOption(for: previousAudio, in: $0) }
                ?? audio.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }
            self.selectedAudio = restoredAudio
            if let audio, let restoredAudio { item.select(restoredAudio, in: audio) }

            if let subtitles {
                self.visibleSubtitleOptions = AVMediaSelectionGroup.mediaSelectionOptions(
                    from: subtitles.options,
                    withoutMediaCharacteristics: [.containsOnlyForcedSubtitles])
                let restoredSubtitle = Self.matchingOption(for: previousSubtitle, in: subtitles)
                self.selectedSubtitle = restoredSubtitle
                item.select(restoredSubtitle ?? Self.forcedSubtitle(in: subtitles, matching: restoredAudio),
                            in: subtitles)
            } else {
                self.visibleSubtitleOptions = []
                self.selectedSubtitle = nil
            }
            self.applyMediaSelections(to: self.player?.currentItem)
            NowPlaying.shared.update(self)
        }

        let target = duration > 0 ? min(max(0, position), max(0, duration - 0.05)) : max(0, position)
        performSeek(to: target)
        if wasPlaying { queue.playImmediately(atRate: playbackRate) }
        NowPlaying.shared.update(self)
    }

    // MARK: Resume position

    private func applyPendingResumeIfPossible() {
        guard let pending = pendingResumeTime,
              !isRemote, duration >= ResumeStore.minimumDuration,
              pending > 0, pending < duration - ResumeStore.endMargin
        else { return }
        pendingResumeTime = nil
        performSeek(to: pending)
        resumedFrom = pending
        scheduleResumeBannerHide()
    }

    private func scheduleResumeBannerHide() {
        resumeBannerTask?.cancel()
        resumeBannerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.resumedFrom = nil
        }
    }

    /// "Start Over" in the status line after resuming.
    func startOverFromResume() {
        resumeBannerTask?.cancel()
        resumeBannerTask = nil
        resumedFrom = nil
        pendingResumeTime = nil
        noteUserActivity()
        performSeek(to: 0)
        // Respect the choice on reopening: saving the start clears the bookmark now.
        saveResumePosition()
    }

    /// Saves this window's playhead for its file. A window the user never played or seeked
    /// in writes nothing: it only shows a position it loaded, and must not override another
    /// window. Saving at the start (after Home, 0 or Start Over) clears the bookmark.
    func saveResumePosition() {
        guard PlaybackDefaults.resumeEnabled, !isRemote,
              let identifier = resumeIdentifier, duration > 0
        else { return }
        // A playing window's activity is happening now; a paused one keeps the moment it
        // last played or the user last seeked.
        guard let activity = isPlaying ? Date() : lastPlaybackActivity else { return }
        ResumeStore.save(currentTime, identifier: identifier, duration: duration, activity: activity)
    }

    private func startResumeTimer() {
        guard resumeTimer == nil, !isRemote else { return }
        resumeTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self, self.isPlaying else { return }
                self.lastPlaybackActivity = Date()
                self.saveResumePosition()
            }
        }
    }

    /// Opens a local file or an http(s) stream (HLS or a progressive file).
    func loadVideo(url: URL) {
        cleanup()
        let token = generation
        let remote = !url.isFileURL
        if !remote, url.startAccessingSecurityScopedResource() { accessedURL = url }
        isRemote = remote
        autoplayPending = remote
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
        resumedFrom = nil
        resumeBannerTask?.cancel()
        resumeBannerTask = nil
        resumeIdentifier = remote ? nil : ResumeStore.identifier(for: url)
        pendingResumeTime = PlaybackDefaults.resumeEnabled ? resumeIdentifier.flatMap { ResumeStore.position(identifier: $0) } : nil
        if remote { StreamURL.remember(url) } else { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = Self.pitchAlgorithm
        let newPlayer: AVPlayer
        if remote {
            newPlayer = AVPlayer(playerItem: item)
        } else {
            newPlayer = AVQueuePlayer(items: [item])
            loopTemplateItem = item
        }
        player = newPlayer
        newPlayer.defaultRate = playbackRate
        newPlayer.volume = Self.outputVolume(for: volume)
        newPlayer.isMuted = isMuted
        // Default is NO on macOS, which let the display dim and sleep in the middle of a video.
        newPlayer.preventsDisplaySleepDuringVideoPlayback = true
        newPlayer.actionAtItemEnd = (isLooping && remote) ? .none : .pause
        // FastPlayer picks the subtitle itself (Settings › Playback); the automatic choice
        // used to start on "Forced" tracks.
        newPlayer.appliesMediaSelectionCriteriaAutomatically = false
        muteObserver = newPlayer.observe(\.isMuted, options: [.new]) { [weak self] player, _ in
            let value = player.isMuted
            Task { @MainActor [weak self] in
                // Changes arrive in order, so the last one matches the player. Mirror them
                // without writing back to the player.
                guard let self, self.generation == token else { return }
                self.isSyncingMuteFromPlayer = true
                self.isMuted = value
                self.isSyncingMuteFromPlayer = false
            }
        }
        rateObserver = newPlayer.observe(\.rate, options: [.new]) { [weak self] player, _ in
            let value = player.rate
            guard value > 0 else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.isSyncingRateFromPlayer = true
                self.playbackRate = value
                self.isSyncingRateFromPlayer = false
            }
        }
        playbackObserver = newPlayer.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                let waiting = status == .waitingToPlayAtSpecifiedRate
                let wasWaiting = self.isWaitingToPlay
                self.isWaitingToPlay = waiting
                // Waiting still counts as playing for the Play/Pause button; the status line shows buffering.
                let playing = status != .paused
                self.isPlaying = playing
                if playing && !self.wasPlaying {
                    self.wasPlaying = true
                    self.lastPlaybackActivity = Date()
                    self.startResumeTimer()
                    if Self.latestPlayRequest == nil || Self.latestPlayRequest === self {
                        NowPlaying.shared.begin(self)
                    }
                } else if !playing && self.wasPlaying {
                    self.wasPlaying = false
                    self.resumeTimer?.cancel()
                    self.resumeTimer = nil
                    self.lastPlaybackActivity = self.handoffDate ?? Date()
                    self.handoffDate = nil
                    self.saveResumePosition()
                    NowPlaying.shared.update(self)
                } else if playing && wasWaiting && !waiting {
                    // Playback resumed after a buffer: take the player's clock as the truth
                    // so Now Playing restarts from the right elapsed time.
                    if let seconds = self.player?.currentTime().seconds, seconds.isFinite {
                        self.currentTime = seconds
                    }
                }
                self.bufferingTask?.cancel()
                self.bufferingTask = nil
                if waiting {
                    self.bufferingTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: Self.bufferingDisplayDelay)
                        guard !Task.isCancelled, let self, self.generation == token else { return }
                        self.isBuffering = true
                        AccessibilityNotification.Announcement(String(localized: "Buffering")).post()
                    }
                } else {
                    self.isBuffering = false
                }
                if waiting != wasWaiting { NowPlaying.shared.update(self) }
            }
        }
        loadTrackMetadata(asset: item.asset, token: token)
        let displayName = Self.displayName(for: url)
        attachItemObservers(to: item, token: token)
        // With AVPlayerLooper the queue advances to a new replica item at each loop.
        currentItemObservation = newPlayer.observe(\.currentItem, options: [.new]) { [weak self] player, _ in
            let current = player.currentItem
            // The item's own clock is already file-relative; the queue's is cumulative.
            let itemSeconds = current?.currentTime().seconds
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.attachItemObservers(to: current, token: token)
                // Replicas are queued copies: carry the chosen audio/subtitle tracks over.
                self.applyMediaSelections(to: current)
                if self.isLooping, !self.isRemote, self.duration > 0 {
                    // A repeat just started. Publish the new pass's elapsed value so Control
                    // Center does not keep extrapolating from the previous one.
                    if let itemSeconds, itemSeconds.isFinite {
                        self.currentTime = min(self.duration, max(0, itemSeconds))
                    }
                    NowPlaying.shared.update(self)
                }
            }
        }
        if remote {
            connectTimeoutTask = Task { [weak self] in
                do { try await Task.sleep(for: Self.streamConnectTimeout) } catch { return }
                guard let self, self.generation == token, self.player?.currentItem?.status != .readyToPlay else { return }
                self.player?.pause()
                self.fail(String(localized: "The stream at \(displayName) didn’t start within 20 seconds. The server may be slow or unreachable."), url: url)
            }
        }
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, !self.isSeekPending, time.seconds.isFinite else { return }
                var seconds = time.seconds
                // An AVQueuePlayer driven by AVPlayerLooper reports a cumulative queue time;
                // the UI and resume store need the position inside the file.
                if self.isLooping, !self.isRemote, self.duration > 0, seconds > 0 {
                    seconds = seconds.truncatingRemainder(dividingBy: self.duration)
                }
                self.currentTime = seconds
            }
        }
        durationTask = Task { [weak self] in
            let asset = item.asset
            let loaded = try? await asset.load(.duration)
            if !Task.isCancelled, let loaded, let self, self.generation == token {
                if loaded.isIndefinite {
                    self.isLive = true
                    // Speed controls are disabled for live streams, so inherit no slowed
                    // rate from the window; play live at normal speed.
                    self.playbackRate = 1
                    // Loop doesn't apply to a live broadcast, even if this window was looping
                    // a file: when the broadcast ends, playback stops.
                    self.player?.actionAtItemEnd = .pause
                } else if loaded.seconds.isFinite, loaded.seconds >= 0 {
                    self.duration = loaded.seconds
                    if self.isLooping && !self.isRemote && self.looper == nil { self.installLooper() }
                    self.applyPendingResumeIfPossible()
                }
                NowPlaying.shared.update(self)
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

    /// Observers follow the queue's current item, because AVPlayerLooper plays replicas of
    /// the template item rather than the template itself.
    private func attachItemObservers(to item: AVPlayerItem?, token: UUID) {
        statusObserver = nil
        presentationSizeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        guard let item else { return }

        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            let status = item.status
            let detail = item.error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                switch status {
                case .readyToPlay:
                    self.connectTimeoutTask?.cancel()
                    if self.isRemote {
                        if self.autoplayPending {
                            self.autoplayPending = false
                            self.claimPlayback()
                            self.player?.playImmediately(atRate: self.playbackRate)
                        }
                        self.detectAudioOnlyStream(token: token)
                    } else {
                        self.applyPendingResumeIfPossible()
                    }
                case .failed:
                    let url = self.currentFileURL ?? URL(fileURLWithPath: "")
                    let displayName = Self.displayName(for: url)
                    // AVFoundation's own text is often just "Cannot Open", so name the file and the likely cause.
                    self.fail(self.isRemote
                        ? String(localized: "FastPlayer couldn’t play the stream at \(displayName). Check the address and your connection.\n\n\(detail ?? "")")
                        : String(localized: "“\(displayName)” can’t be played. The file may be damaged or incomplete, or it uses a codec macOS can’t decode."),
                        url: url)
                default: break
                }
            }
        }

        if isRemote {
            presentationSizeObserver = item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
                let hasPicture = item.presentationSize.width > 0
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, hasPicture else { return }
                    self.currentMediaType = .video
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.handleItemEnd()
            }
        }
    }

    private func handleItemEnd() {
        if isLooping && isRemote && !isLive {
            // Streams keep the seek-to-zero loop; local files use AVPlayerLooper. A live
            // broadcast that ends just stops: Loop doesn't apply to it.
            performSeek(to: 0)
            player?.playImmediately(atRate: playbackRate)
        } else if isLooping && !isRemote {
            // The looper already queued the next replica; show the new pass at once so
            // Now Playing does not keep extrapolating from the previous one.
            currentTime = 0
            NowPlaying.shared.update(self)
        } else {
            isPlaying = false
            // Finishing the file is activity: clear the bookmark so it starts over next time,
            // and keep an older window from bringing the old position back.
            noteUserActivity()
            if PlaybackDefaults.resumeEnabled, !isRemote, duration >= ResumeStore.minimumDuration,
               let identifier = resumeIdentifier {
                ResumeStore.save(0, identifier: identifier, activity: lastPlaybackActivity ?? Date())
            }
        }
    }

    private func loadTrackMetadata(asset: AVAsset, token: UUID) {
        metadataTask?.cancel()
        metadataTask = Task { [weak self] in
            let common = (try? await asset.load(.commonMetadata)) ?? []
            func value(_ identifier: AVMetadataIdentifier) async -> String? {
                guard let item = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: identifier).first,
                      let text = try? await item.load(.stringValue)
                else { return nil }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            let title = await value(.commonIdentifierTitle)
            let artist = await value(.commonIdentifierArtist)
            let album = await value(.commonIdentifierAlbumName)
            var artwork: Data?
            if let item = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: .commonIdentifierArtwork).first {
                artwork = try? await item.load(.dataValue)
            }
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.trackTitle = title
            self.trackArtist = artist
            self.trackAlbum = album
            self.trackArtwork = artwork
            NowPlaying.shared.update(self)
        }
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
        // Unload the dead player so the window shows its normal empty state behind the alert,
        // instead of a player with disabled controls.
        cleanup(saveResume: false)
        failedURL = url
        playbackError = message
        currentFileURL = nil
        currentMediaType = .unknown
        isRemote = false
        isLive = false
        // The waveform reader fails on the same file; its "Cannot Open" + Retry line was noise.
        waveformError = nil
    }

    /// Dismisses a failure alert. Media is reset only when the failure actually unloaded it
    /// (`fail` tears the player down first): a file-picker or drop error must leave the file
    /// that is still playing untouched.
    func dismissFailure() {
        let mediaWasUnloaded = player == nil
        playbackError = nil
        failedURL = nil
        guard mediaWasUnloaded else { return }
        currentFileURL = nil
        currentMediaType = .unknown
        isRemote = false
        isLive = false
    }

    func retryFailedURL() {
        guard let failedURL else { return }
        playbackError = nil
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
        noteUserActivity()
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

import AppKit
import AVFoundation
import MediaPlayer

/// One place for macOS Now Playing and the media keys (Play/Pause on the keyboard,
/// AirPods, Control Center). The window that most recently started playing owns the
/// info; other windows' updates are ignored until they start playing themselves.
@MainActor
final class NowPlaying: NSObject {
    static let shared = NowPlaying()

    private(set) weak var owner: AppState?
    private var commandsRegistered = false

    private override init() {
        super.init()
    }

    /// Called when a window starts playing. That window becomes the Now Playing owner.
    func begin(_ state: AppState) {
        owner = state
        registerCommandsIfNeeded()
        refreshInfo()
    }

    /// Refreshes the published state without changing ownership.
    func update(_ state: AppState) {
        guard owner === state else { return }
        refreshInfo()
    }

    /// Clears Now Playing when the owning window closes or unloads its media.
    func clear(_ state: AppState) {
        guard owner === state else { return }
        owner = nil
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }

    private func refreshInfo() {
        guard let owner, owner.player != nil else {
            let center = MPNowPlayingInfoCenter.default()
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }

        refreshSkipIntervals()

        // Live streams can't seek or change speed in the player, so don't offer those
        // controls to Control Center, the keyboard or headphones either.
        let commands = MPRemoteCommandCenter.shared()
        let seekable = !owner.isLive
        for command in [commands.changePlaybackRateCommand, commands.changePlaybackPositionCommand,
                        commands.skipBackwardCommand, commands.skipForwardCommand,
                        commands.previousTrackCommand, commands.nextTrackCommand] {
            command.isEnabled = seekable
        }

        var info: [String: Any] = [:]
        let fallbackTitle = owner.currentFileURL.map { AppState.displayName(for: $0) } ?? "FastPlayer"
        info[MPMediaItemPropertyTitle] = owner.trackTitle ?? fallbackTitle
        if let artist = owner.trackArtist, !artist.isEmpty {
            info[MPMediaItemPropertyArtist] = artist
        }
        if let album = owner.trackAlbum, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        info[MPMediaItemPropertyPlaybackDuration] = owner.duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = owner.currentTime
        // Paused or buffering publishes 0, so Control Center's clock stops while stalled.
        info[MPNowPlayingInfoPropertyPlaybackRate] = owner.effectivePlaybackRate
        info[MPNowPlayingInfoPropertyIsLiveStream] = owner.isLive
        if let data = owner.trackArtwork, let image = NSImage(data: data) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }

        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = owner.isPlaying ? .playing : .paused
    }

    /// Keeps the command center's advertised interval in step with Settings; also called
    /// when the preference changes while a track already owns Now Playing.
    func refreshSkipIntervals() {
        let center = MPRemoteCommandCenter.shared()
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: PlaybackDefaults.skipBackInterval)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: PlaybackDefaults.skipForwardInterval)]
    }

    private func registerCommandsIfNeeded() {
        guard !commandsRegistered else { return }
        commandsRegistered = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget(self, action: #selector(handlePlay(_:)))
        center.pauseCommand.addTarget(self, action: #selector(handlePause(_:)))
        center.togglePlayPauseCommand.addTarget(self, action: #selector(handleTogglePlayPause(_:)))
        center.skipBackwardCommand.addTarget(self, action: #selector(handleSkipBackward(_:)))
        center.skipForwardCommand.addTarget(self, action: #selector(handleSkipForward(_:)))
        center.changePlaybackPositionCommand.addTarget(self, action: #selector(handleChangePosition(_:)))
        center.changePlaybackRateCommand.addTarget(self, action: #selector(handleChangeRate(_:)))
        // Some keyboards and headsets only send next/previous, so those skip too.
        center.nextTrackCommand.addTarget(self, action: #selector(handleSkipForward(_:)))
        center.previousTrackCommand.addTarget(self, action: #selector(handleSkipBackward(_:)))

        center.changePlaybackRateCommand.supportedPlaybackRates = [0.5, 0.75, 1, 1.25, 1.5, 2].map { NSNumber(value: $0) }
        refreshSkipIntervals()
    }

    @objc private func handlePlay(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let owner, owner.player != nil else { return .noActionableNowPlayingItem }
        owner.play()
        return .success
    }

    @objc private func handlePause(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let owner, owner.player != nil else { return .noActionableNowPlayingItem }
        owner.pause()
        return .success
    }

    @objc private func handleTogglePlayPause(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let owner, owner.player != nil else { return .noActionableNowPlayingItem }
        owner.playPause()
        return .success
    }

    @objc private func handleSkipBackward(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let owner, owner.player != nil, !owner.isLive else { return .noActionableNowPlayingItem }
        owner.skipBackward()
        return .success
    }

    @objc private func handleSkipForward(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let owner, owner.player != nil, !owner.isLive else { return .noActionableNowPlayingItem }
        owner.skipForward()
        return .success
    }

    @objc private func handleChangePosition(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let owner, owner.player != nil, !owner.isLive,
              let event = event as? MPChangePlaybackPositionCommandEvent else {
            return .noActionableNowPlayingItem
        }
        owner.seekTo(seconds: event.positionTime)
        return .success
    }

    @objc private func handleChangeRate(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let owner, owner.player != nil, !owner.isLive,
              let event = event as? MPChangePlaybackRateCommandEvent else {
            return .noActionableNowPlayingItem
        }
        owner.setSpeed(Float(event.playbackRate))
        return .success
    }
}

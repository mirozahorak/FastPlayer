import Foundation
import AppKit
import Combine

/// Receives menu actions in the shortcut probe.
final class MenuProbe: NSObject {
    var hits: [String] = []
    @objc func hit(_ sender: NSMenuItem) { hits.append(sender.title) }
}

@main
struct PlaybackRegression {
    @MainActor static func main() async throws {
        let long = URL(fileURLWithPath: CommandLine.arguments[1])
        let short = URL(fileURLWithPath: CommandLine.arguments[2])
        // The command-line defaults may outlive a temporary home; start from a clean slate.
        for key in [SettingsKey.volume, SettingsKey.muted, SettingsKey.defaultSpeed,
                    SettingsKey.preservePitch, SettingsKey.resumeEnabled,
                    SettingsKey.pauseOtherWindows, SettingsKey.resumePositions] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        let started = Date()
        let peaks = try await WaveformGenerator.generate(for: long)
        precondition(peaks.count == 1000 && peaks.allSatisfy { $0 > 0 && $0 <= 1 })
        print("PASS long waveform: \(Date().timeIntervalSince(started)) seconds, \(peaks.count) peaks")
        do {
            _ = try await WaveformGenerator.generate(for: URL(fileURLWithPath: "/nonexistent/fastplayer-regression.wav"))
            fatalError("Missing file unexpectedly decoded")
        } catch { print("PASS missing-file failure") }
        let cancelled = Task.detached { try await WaveformGenerator.generate(for: long) }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Cancellation ignored") }
        catch is CancellationError { print("PASS cancellation") }

        // Resume store: only long files, cleared near the end, and capped at 200 entries.
        ResumeStore.removeAll()
        for index in 0..<250 {
            ResumeStore.save(Double(index + 1), identifier: "resume-\(index)",
                             at: Date(timeIntervalSince1970: Double(index)))
        }
        precondition(ResumeStore.count == ResumeStore.maxEntries)
        ResumeStore.removeAll()
        ResumeStore.save(120, for: long, duration: 3600)
        precondition(ResumeStore.position(for: long) == 120)
        ResumeStore.save(3590, for: long, duration: 3600)
        precondition(ResumeStore.position(for: long) == nil)
        ResumeStore.save(120, for: short, duration: 1)
        precondition(ResumeStore.position(for: short) == nil)
        // A window whose activity is older must not replace a newer bookmark. (Start clean:
        // the clear above is remembered with the current time as its activity.)
        ResumeStore.removeAll()
        let activity = Date(timeIntervalSince1970: 1000)
        ResumeStore.save(120, for: long, duration: 3600, activity: activity)
        ResumeStore.save(230, for: long, duration: 3600, activity: activity.addingTimeInterval(-60))
        precondition(ResumeStore.position(for: long) == 120, "older activity does not overwrite")
        ResumeStore.save(230, for: long, duration: 3600, activity: activity.addingTimeInterval(60))
        precondition(ResumeStore.position(for: long) == 230, "newer activity overwrites")
        // Clearing follows the same rule, and a cleared entry remembers its activity.
        ResumeStore.clear(for: long, activity: activity.addingTimeInterval(30))
        precondition(ResumeStore.position(for: long) == 230, "an older clear keeps a newer bookmark")
        ResumeStore.clear(for: long, activity: activity.addingTimeInterval(120))
        precondition(ResumeStore.position(for: long) == nil, "a newer clear removes the bookmark")
        ResumeStore.save(300, for: long, duration: 3600, activity: activity.addingTimeInterval(90))
        precondition(ResumeStore.position(for: long) == nil, "an older window can't bring a cleared bookmark back")
        ResumeStore.save(0, for: long, duration: 3600, activity: activity.addingTimeInterval(200))
        ResumeStore.save(300, for: long, duration: 3600, activity: activity.addingTimeInterval(300))
        precondition(ResumeStore.position(for: long) == 300, "newer activity after a clear saves again")
        ResumeStore.removeAll()
        print("PASS resume store cap, end/short-file clearing and activity recency")

        // Now Playing must publish a zero rate while playback is stalled.
        precondition(AppState.effectivePlaybackRate(isPlaying: true, isWaiting: false, rate: 1.5) == 1.5)
        precondition(AppState.effectivePlaybackRate(isPlaying: true, isWaiting: true, rate: 1.5) == 0)
        precondition(AppState.effectivePlaybackRate(isPlaying: false, isWaiting: false, rate: 1.5) == 0)
        print("PASS effective playback rate stops while waiting")

        // The shortcut table is the single source of truth for menus and the guide.
        precondition(Set(Shortcut.all.map(\.action)).count == Shortcut.all.count, "unique shortcut actions")
        precondition(Shortcut.item(.playPause).display == "Space")
        precondition(Shortcut.aliasAction(for: "k", modifiers: []) == .pause)
        precondition(Shortcut.aliasAction(for: "j", modifiers: []) == .skipBackward)
        precondition(Shortcut.aliasAction(for: "l", modifiers: [.option, .command]) == .toggleLoop)
        precondition(Shortcut.aliasAction(for: .home, modifiers: []) == .goToStart)
        precondition(Shortcut.aliasAction(for: .end, modifiers: []) == .goToEnd)
        precondition(Shortcut.aliasAction(for: "0", modifiers: []) == .goToStart)
        precondition(Shortcut.guideRows.count == Shortcut.all.filter(\.showInGuide).count)
        // Aliases follow the same availability as their menu items: ⌥⌘L does nothing in an
        // empty window, just like R.
        let emptyWindow = AppState()
        precondition(!MenuState(emptyWindow).allows(Shortcut.item(.toggleLoop)), "Loop needs media")
        precondition(!MenuState(emptyWindow).allows(Shortcut.item(.goToStart)), "Go to Start needs media")
        precondition(MenuState(emptyWindow).allows(Shortcut.item(.showShortcuts)), "the guide is always available")
        // AppKit sends Home and End with the Function flag; the aliases must still match.
        precondition(Shortcut.aliasAction(for: .home, modifiers: [.function]) == .goToStart, "Home with Fn")
        precondition(Shortcut.aliasAction(for: .end, modifiers: [.function, .numericPad]) == .goToEnd, "End with Fn")
        precondition(Shortcut.aliasAction(for: .home, modifiers: [.command]) == nil, "⌘Home is not Home")
        // AppKit matches menu shortcuts by the typed character: Shift-] types "}", so the
        // fine-speed items must fire for it, and plain ] must still be the coarse step.
        _ = NSApplication.shared
        let probe = MenuProbe()
        let speedMenu = NSMenu()
        speedMenu.autoenablesItems = false
        for action in [ShortcutAction.speedUp, .speedDown, .speedUpFine, .speedDownFine] {
            let item = Shortcut.item(action)
            let menuItem = NSMenuItem(title: "\(action)", action: #selector(MenuProbe.hit(_:)),
                                      keyEquivalent: String(item.key!.character))
            var mask: NSEvent.ModifierFlags = []
            if item.modifiers.contains(.shift) { mask.insert(.shift) }
            if item.modifiers.contains(.option) { mask.insert(.option) }
            if item.modifiers.contains(.command) { mask.insert(.command) }
            menuItem.keyEquivalentModifierMask = mask
            menuItem.target = probe
            speedMenu.addItem(menuItem)
        }
        func press(_ typed: String, shift: Bool, keyCode: UInt16) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                         modifierFlags: shift ? [.shift] : [], timestamp: 0,
                                         windowNumber: 0, context: nil, characters: typed,
                                         charactersIgnoringModifiers: typed, isARepeat: false,
                                         keyCode: keyCode)!
            _ = speedMenu.performKeyEquivalent(with: event)
        }
        press("}", shift: true, keyCode: 30)
        press("{", shift: true, keyCode: 33)
        press("]", shift: false, keyCode: 30)
        precondition(probe.hits == ["speedUpFine", "speedDownFine", "speedUp"], "speed keys hit \(probe.hits)")
        print("PASS shortcut table aliases and guide rows")

        _ = NSApplication.shared
        var state: AppState? = AppState()
        weak let weakState = state
        for _ in 0..<20 {
            state!.loadVideo(url: long)
            state!.loadVideo(url: short)
        }
        for _ in 0..<200 {
            if !state!.isGeneratingWaveform && state!.duration > 0 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(state!.currentFileURL == short)
        precondition(state!.duration > 0 && state!.duration < 2)
        precondition(!state!.isGeneratingWaveform)
        precondition(state!.waveformData.allSatisfy { $0 == 0 })
        precondition(state!.timeString(from: .nan) == "0:00")
        precondition(AppState.parseTime("12:34") == 754)
        precondition(AppState.parseTime("1:02:03") == 3723)
        precondition(AppState.parseTime("90") == 90)
        precondition(AppState.parseTime("2:99") == nil)
        precondition(AppState.parseTime("nan") == nil)
        precondition(AppState.outputVolume(for: 0) == 0)
        precondition(abs(AppState.outputVolume(for: 0.5) - 0.125) < 0.0001)
        precondition(AppState.outputVolume(for: 1) == 1)
        precondition(AppState.clampSpeed(10) == 4)
        precondition(AppState.clampSpeed(0.1) == 0.5)
        precondition(AppState.clampSpeed(1.234) == 1.23)
        state!.adjustVolume(-0.05)
        precondition(abs(state!.volume - 0.95) < 0.001, "volume=\(state!.volume) player=\(state!.player?.volume ?? -1)")
        precondition(abs(state!.player!.volume - AppState.outputVolume(for: 0.95)) < 0.001)
        state!.increaseSpeed()
        precondition(state!.playbackRate == 1.25 && state!.player!.defaultRate == 1.25)
        // The pitch setting reaches the open file, not only the next one.
        UserDefaults.standard.set(false, forKey: SettingsKey.preservePitch)
        try await Task.sleep(for: .milliseconds(100))
        precondition(state!.player?.currentItem?.audioTimePitchAlgorithm == .varispeed, "pitch off applies now")
        UserDefaults.standard.removeObject(forKey: SettingsKey.preservePitch)
        try await Task.sleep(for: .milliseconds(100))
        precondition(state!.player?.currentItem?.audioTimePitchAlgorithm == .spectral, "pitch on applies now")
        state!.toggleMute()
        // Two quick toggles: queued player callbacks must not fight the setter.
        var mutePublications = 0
        let muteWatch = state!.$isMuted.dropFirst().sink { _ in mutePublications += 1 }
        let muteBefore = state!.isMuted
        state!.toggleMute(); state!.toggleMute(); state!.toggleMute()
        try await Task.sleep(for: .milliseconds(300))
        let settledPublications = mutePublications
        try await Task.sleep(for: .milliseconds(300))
        muteWatch.cancel()
        precondition(state!.isMuted == !muteBefore && state!.player?.isMuted == !muteBefore,
                     "mute settles on the last toggle: before=\(muteBefore) state=\(state!.isMuted) player=\(String(describing: state!.player?.isMuted)) pubs=\(mutePublications)")
        precondition(mutePublications == settledPublications && mutePublications < 50,
                     "mute keeps publishing: \(settledPublications) then \(mutePublications)")
        state!.toggleMute()
        let loopTemplate = state!.player?.currentItem
        precondition(loopTemplate != nil)
        state!.toggleLoop()
        precondition(state!.isLooping)
        state!.playPause()
        try await Task.sleep(for: .milliseconds(1800))
        if !(state!.isPlaying && state!.currentTime <= state!.duration + 0.05) {
            print("DEBUG playing=\(state!.isPlaying) time=\(state!.currentTime) dur=\(state!.duration) rate=\(state!.player?.rate ?? -1) status=\(String(describing: state!.player?.timeControlStatus)) loop=\(state!.isLooping)")
        }
        precondition(state!.isPlaying && state!.currentTime <= state!.duration + 0.05,
                     "playing=\(state!.isPlaying) time=\(state!.currentTime) dur=\(state!.duration) rate=\(state!.player?.rate ?? -1) status=\(String(describing: state!.player?.timeControlStatus)) loop=\(state!.isLooping)") // time can sit a hair past the end at the loop boundary
        // The looper must actually advance the queue to a replica; actionAtItemEnd = .none
        // used to freeze playback on the first item past its duration.
        let loopedItem = state!.player?.currentItem
        precondition(loopedItem != nil, "looper left a current item")
        precondition(loopedItem !== loopTemplate, "looper advanced to the next replica")
        // Seeking must still work while the looper owns the queue.
        // Paused, so the clock can't drift, and measured on the player item itself: the
        // published currentTime is set to the target before the player gets there.
        state!.pause()
        state!.seekToProgress(0.5)
        let seekTarget = state!.duration * 0.5
        func landed() -> Double { state!.player?.currentItem?.currentTime().seconds ?? -1 }
        let seekDeadline = Date().addingTimeInterval(3)
        while abs(landed() - seekTarget) > 0.05, Date() < seekDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(abs(landed() - seekTarget) <= 0.05,
                     "loop seek landed=\(landed()) target=\(seekTarget)")
        state!.playPause()
        let resumeDeadline2 = Date().addingTimeInterval(2)
        while !state!.isPlaying, Date() < resumeDeadline2 { try await Task.sleep(for: .milliseconds(20)) }
        precondition(state!.isPlaying, "looping playback continues after the seek")

        // Turning Loop off must leave one normal, playable item at the displayed position.
        state!.seekToProgress(0.1)
        try await Task.sleep(for: .milliseconds(200))
        state!.toggleLoop()
        precondition(!state!.isLooping)
        // The rebuilt item has to load and seek before it starts moving.
        try await Task.sleep(for: .milliseconds(300))
        precondition(state!.player?.currentItem != nil, "Loop off keeps a playable item")
        let offDeadline = Date().addingTimeInterval(3)
        while !state!.isPlaying && Date() < offDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(state!.isPlaying, "playback continues after Loop off")
        let positionAfterLoopOff = state!.currentTime
        let advanceDeadline = Date().addingTimeInterval(2)
        while state!.currentTime <= positionAfterLoopOff + 0.03, Date() < advanceDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(state!.currentTime > positionAfterLoopOff + 0.03,
                     "playback advances after Loop off (was \(positionAfterLoopOff), now \(state!.currentTime))")

        // Home / 0 share the menu's live guard: no seek-to-start on a live stream.
        state!.isLive = true
        let livePosition = state!.currentTime
        state!.perform(.goToStart)
        precondition(state!.currentTime == livePosition, "Go to Start is ignored on a live stream")
        state!.isLive = false

        // A failed file picker must not unload media that is still playing.
        let keptURL = state!.currentFileURL
        state!.playbackError = "Simulated picker failure"
        state!.dismissFailure()
        precondition(state!.currentFileURL == keptURL && state!.player != nil,
                     "dismissing a picker failure keeps the current media")

        state!.stop()
        print("PASS time parsing, volume, speed, loop advance/off, live guard and picker failure")
        state!.cleanup()
        precondition(!state!.isGeneratingWaveform && state!.player == nil)

        // Start Over clears the saved bookmark so reopening respects the choice.
        ResumeStore.removeAll()
        let resumeState = AppState()
        resumeState.loadVideo(url: long)
        let resumeDeadline = Date().addingTimeInterval(20)
        while resumeState.duration < ResumeStore.minimumDuration + ResumeStore.endMargin, Date() < resumeDeadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        if resumeState.duration >= ResumeStore.minimumDuration + ResumeStore.endMargin {
            resumeState.seek(seconds: 120)
            try await Task.sleep(for: .milliseconds(100))
            // applicationWillTerminate posts this on the main thread; the save must happen
            // before the notification returns, with no Task/RunLoop hop in between.
            NotificationCenter.default.post(name: .fastPlayerWillTerminate, object: nil)
            precondition(ResumeStore.position(for: long) == 120, "termination saves the resume position synchronously")
            // Media-key skips use the same action as ←/→, so they produce the HUD feedback.
            resumeState.hudMessage = nil
            resumeState.skipBackward()
            precondition(resumeState.currentTime == 115, "media-key skip moves by the configured interval")
            precondition(resumeState.hudMessage != nil, "media-key skip shows the skip HUD")
            resumeState.startOverFromResume()
            precondition(resumeState.currentTime == 0, "Start Over seeks to zero")
            precondition(ResumeStore.position(for: long) == nil, "Start Over clears the saved resume entry")
            // An explicit Go to Start (Home, 0) clears it too, when the window is closed.
            resumeState.seek(seconds: 200)
            resumeState.saveResumePosition()
            precondition(ResumeStore.position(for: long) == 200)
            resumeState.seekToStart()
            resumeState.saveResumePosition()
            precondition(ResumeStore.position(for: long) == nil, "Go to Start clears the saved resume entry")
            // The file is replaced on disk while open: the old recording's position must not
            // be saved under the new file's identity. Uses a copy, so a fixture passed in by
            // the caller is never modified.
            let copyFolder = FileManager.default.temporaryDirectory
                .appendingPathComponent("fastplayer-identity-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: copyFolder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: copyFolder) }
            let copy = copyFolder.appendingPathComponent(long.lastPathComponent)
            try FileManager.default.copyItem(at: long, to: copy)
            let copyState = AppState()
            copyState.loadVideo(url: copy)
            let copyDeadline = Date().addingTimeInterval(20)
            while copyState.duration < ResumeStore.minimumDuration, Date() < copyDeadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            copyState.seek(seconds: 300)
            // Replaced within the same second: only the fraction of the timestamp differs.
            let openedDate = (try FileManager.default.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date) ?? Date()
            let sameSecond = Date(timeIntervalSince1970: floor(openedDate.timeIntervalSince1970)
                                  + (openedDate.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) < 0.5 ? 0.75 : 0.25))
            try FileManager.default.setAttributes([.modificationDate: sameSecond], ofItemAtPath: copy.path)
            copyState.saveResumePosition()
            precondition(ResumeStore.position(for: copy) == nil,
                         "a replaced file doesn't inherit the open recording's position")
            copyState.cleanup()

            // Home pressed while a bookmarked file is still loading wins over the bookmark.
            ResumeStore.save(140, for: long, duration: 3600)
            let homeState = AppState()
            homeState.loadVideo(url: long)
            homeState.seekToStart()
            let homeDeadline = Date().addingTimeInterval(20)
            while homeState.duration <= 0, Date() < homeDeadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            try await Task.sleep(for: .milliseconds(300))
            precondition(homeState.currentTime < 1, "Go to Start during loading isn't overridden by resume (\(homeState.currentTime))")
            homeState.cleanup()
            print("PASS Start Over and Go to Start clear the saved resume position")
        } else {
            print("SKIP Start Over resume check: the long fixture is shorter than 10 minutes")
        }
        resumeState.cleanup()

        // Two windows starting close together: each must not pause in response to the
        // other's superseded start; only the newest window keeps playing.
        let firstWindow = AppState()
        let secondWindow = AppState()
        firstWindow.loadVideo(url: short)
        secondWindow.loadVideo(url: short)
        let playersDeadline = Date().addingTimeInterval(5)
        while (firstWindow.duration <= 0 || secondWindow.duration <= 0), Date() < playersDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        if firstWindow.duration > 0 && secondWindow.duration > 0 {
            firstWindow.toggleLoop()
            secondWindow.toggleLoop()
            // Back-to-back requests, before either player reports it is playing, many times:
            // the window asked last must always be the one left playing.
            for round in 0..<10 {
                let (older, newer) = round.isMultiple(of: 2) ? (firstWindow, secondWindow) : (secondWindow, firstWindow)
                older.pause(); newer.pause()
                try await Task.sleep(for: .milliseconds(50))
                older.playPause()
                newer.playPause()
                let deadline = Date().addingTimeInterval(2)
                while !(newer.isPlaying && !older.isPlaying), Date() < deadline {
                    try await Task.sleep(for: .milliseconds(20))
                }
                try await Task.sleep(for: .milliseconds(300))
                precondition(newer.isPlaying && (newer.player?.rate ?? 0) > 0, "round \(round): the newest window keeps playing")
                precondition(!older.isPlaying, "round \(round): the older window pauses")
                precondition(NowPlaying.shared.owner === newer, "round \(round): Now Playing follows the newest window")
            }
            print("PASS two windows: the newest playback start keeps playing (10 rounds)")

            // Speed changes still being reported must not restart the window just paused.
            firstWindow.pause(); secondWindow.pause()
            try await Task.sleep(for: .milliseconds(100))
            firstWindow.playPause()
            var rateDeadline = Date().addingTimeInterval(2)
            while !firstWindow.isPlaying, Date() < rateDeadline { try await Task.sleep(for: .milliseconds(20)) }
            firstWindow.increaseSpeed(); firstWindow.increaseSpeed()
            secondWindow.playPause()
            rateDeadline = Date().addingTimeInterval(2)
            while !secondWindow.isPlaying, Date() < rateDeadline { try await Task.sleep(for: .milliseconds(20)) }
            try await Task.sleep(for: .milliseconds(500))
            precondition(secondWindow.isPlaying && !firstWindow.isPlaying && (firstWindow.player?.rate ?? 0) == 0,
                         "queued rate reports don't restart the paused window (rate \(firstWindow.player?.rate ?? -1))")
            firstWindow.resetSpeed()
            print("PASS queued speed changes don't restart a window paused by another")
        } else {
            print("SKIP two-window playback check: the short fixture did not become ready")
        }
        firstWindow.cleanup()
        secondWindow.cleanup()

        // Loop off after the looping file was renamed keeps playing the open file.
        let renameFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("fastplayer-rename-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: renameFolder, withIntermediateDirectories: true)
        let original = renameFolder.appendingPathComponent("loop.\(short.pathExtension)")
        try FileManager.default.copyItem(at: short, to: original)
        let renameWindow = AppState()
        renameWindow.loadVideo(url: original)
        let renameDeadline = Date().addingTimeInterval(5)
        while renameWindow.duration <= 0, Date() < renameDeadline { try await Task.sleep(for: .milliseconds(25)) }
        renameWindow.toggleLoop()
        renameWindow.playPause()
        try await Task.sleep(for: .milliseconds(400))
        try FileManager.default.moveItem(at: original, to: renameFolder.appendingPathComponent("renamed.\(short.pathExtension)"))
        renameWindow.toggleLoop()
        try await Task.sleep(for: .milliseconds(800))
        precondition(renameWindow.playbackError == nil && renameWindow.player?.currentItem?.status != .failed,
                     "Loop off after a rename keeps the open file (\(renameWindow.playbackError ?? "-"))")
        renameWindow.cleanup()
        try? FileManager.default.removeItem(at: renameFolder)
        print("PASS Loop off after renaming the file keeps playing it")

        // Finishing a short file must not take a slot in the resume store.
        ResumeStore.removeAll()
        let shortWindow = AppState()
        shortWindow.loadVideo(url: short)
        let shortDeadline = Date().addingTimeInterval(5)
        while shortWindow.duration <= 0, Date() < shortDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        shortWindow.playPause()
        let endDeadline = Date().addingTimeInterval(5)
        while !shortWindow.isPlaying, Date() < endDeadline { try await Task.sleep(for: .milliseconds(20)) }
        while shortWindow.isPlaying, Date() < endDeadline { try await Task.sleep(for: .milliseconds(20)) }
        shortWindow.cleanup()
        precondition(ResumeStore.count == 0, "finishing a short file stores no resume entry")
        print("PASS finishing a short file leaves the resume store empty")

        // Closing a stale window must not replace a newer bookmark.
        ResumeStore.removeAll()
        let olderWindow = AppState()
        olderWindow.loadVideo(url: long)
        let olderDeadline = Date().addingTimeInterval(20)
        while olderWindow.duration < ResumeStore.minimumDuration + ResumeStore.endMargin,
              Date() < olderDeadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        if olderWindow.duration >= ResumeStore.minimumDuration + ResumeStore.endMargin {
            olderWindow.seek(seconds: 100)
            try await Task.sleep(for: .milliseconds(100))
            let newerWindow = AppState()
            newerWindow.loadVideo(url: long)
            let newerDeadline = Date().addingTimeInterval(20)
            while newerWindow.duration < ResumeStore.minimumDuration + ResumeStore.endMargin,
                  Date() < newerDeadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            newerWindow.seek(seconds: 230)
            try await Task.sleep(for: .milliseconds(100))
            newerWindow.saveResumePosition()
            olderWindow.cleanup()
            precondition(ResumeStore.position(for: long) == 230,
                         "closing an older window keeps the newer resume position")
            // Handoff: the newer window saves right after taking over; the older window's
            // pause callback, which runs later, must not look newer than that save.
            let handedOff = AppState()
            handedOff.loadVideo(url: long)
            let handoffLoad = Date().addingTimeInterval(20)
            while handedOff.duration < ResumeStore.minimumDuration, Date() < handoffLoad {
                try await Task.sleep(for: .milliseconds(50))
            }
            handedOff.seek(seconds: 123)
            handedOff.playPause()
            let handoffDeadline = Date().addingTimeInterval(3)
            while !handedOff.isPlaying, Date() < handoffDeadline { try await Task.sleep(for: .milliseconds(20)) }
            precondition(handedOff.isPlaying, "the older window plays before the handoff")
            newerWindow.playPause()
            newerWindow.seek(seconds: 234)
            newerWindow.saveResumePosition()
            try await Task.sleep(for: .milliseconds(500))
            precondition(ResumeStore.position(for: long) == 234,
                         "the handed-off window doesn't overwrite the newer save (\(ResumeStore.position(for: long) ?? -1))")
            handedOff.cleanup()
            newerWindow.pause()
            try await Task.sleep(for: .milliseconds(200))
            // A window that only showed the loaded bookmark (no play, no seek) saves nothing.
            let untouched = AppState()
            untouched.loadVideo(url: long)
            let untouchedDeadline = Date().addingTimeInterval(20)
            while untouched.duration < ResumeStore.minimumDuration, Date() < untouchedDeadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            newerWindow.seek(seconds: 400)
            newerWindow.saveResumePosition()
            untouched.cleanup()
            precondition(ResumeStore.position(for: long) == 400,
                         "closing an untouched window keeps the newer resume position")
            newerWindow.cleanup()
            print("PASS two windows: older or untouched windows don't overwrite the newer bookmark")
        } else {
            olderWindow.cleanup()
            print("SKIP two-window resume check: the long fixture is shorter than 10 minutes")
        }
        ResumeStore.removeAll()

        state = nil
        try await Task.sleep(for: .milliseconds(200))
        precondition(weakState == nil)
        print("PASS 40 rapid file loads, final waveform/duration, cleanup and release")
    }
}

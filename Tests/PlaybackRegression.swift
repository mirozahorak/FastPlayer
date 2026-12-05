import Foundation
import AppKit

@main
struct PlaybackRegression {
    @MainActor static func main() async throws {
        let long = URL(fileURLWithPath: CommandLine.arguments[1])
        let short = URL(fileURLWithPath: CommandLine.arguments[2])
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
        state!.adjustVolume(-0.05)
        precondition(abs(state!.player!.volume - 0.95) < 0.001)
        state!.increaseSpeed()
        precondition(state!.playbackRate == 1.25 && state!.player!.defaultRate == 1.25)
        state!.toggleMute()
        state!.toggleLoop()
        state!.playPause()
        try await Task.sleep(for: .milliseconds(1800))
        precondition(state!.isPlaying && state!.currentTime <= state!.duration + 0.05) // time can sit a hair past the end at the loop boundary
        state!.stop()
        print("PASS time parsing, volume, speed, muted loop playback and stop")
        state!.cleanup()
        precondition(!state!.isGeneratingWaveform && state!.player == nil)
        state = nil
        try await Task.sleep(for: .milliseconds(200))
        precondition(weakState == nil)
        print("PASS 40 rapid file loads, final waveform/duration, cleanup and release")
    }
}

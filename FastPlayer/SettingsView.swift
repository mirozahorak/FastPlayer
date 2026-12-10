import SwiftUI

/// FastPlayer › Settings… (⌘,). A standard SwiftUI `Settings` scene: the window sizes
/// itself to each tab and is not listed in the Window menu. About lives in the app menu.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("Playback", systemImage: "play.rectangle") {
                PlaybackSettings()
            }
        }
        .scenePadding()
        .tint(PlayerStyle.accent)
    }
}

private struct GeneralSettings: View {
    @AppStorage(SettingsKey.textSize) private var textSize = TextSize.standard
    @AppStorage(SettingsKey.waveformCacheLimitMB) private var cacheLimitMB = WaveformCacheLimit.defaultMB
    @State private var cacheSize = ""
    @State private var showDeleteConfirmation = false

    var body: some View {
        Form {
            Section {
                Picker("Text size", selection: $textSize) {
                    ForEach(TextSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                Text("Scales the text in player windows and popovers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Appearance")
            }

            Section("Waveform Cache") {
                LabeledContent("Waveform cache") {
                    HStack(spacing: 10) {
                        Text(cacheSize)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Button("Clear…", role: .destructive) {
                            showDeleteConfirmation = true
                        }
                    }
                }
                Picker("Keep up to", selection: $cacheLimitMB) {
                    ForEach(WaveformCacheLimit.options, id: \.self) { megabytes in
                        Text(WaveformCacheLimit.title(for: megabytes)).tag(megabytes)
                    }
                }
                .onChange(of: cacheLimitMB) {
                    WaveformCacheManager.shared.prune()
                    updateCacheSize()
                }
                Text("Waveforms are saved so files you reopen show theirs at once. When the cache is full, the least recently used ones are removed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Default Player") {
                Text("To make FastPlayer the default player, use Finder › Get Info › Open with › Change All…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 500)
        .onAppear(perform: updateCacheSize)
        .alert("Clear the waveform cache?", isPresented: $showDeleteConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Clear", role: .destructive) {
                WaveformCacheManager.shared.clearAllCache()
                updateCacheSize()
            }
        } message: {
            Text("Waveforms are rebuilt the next time you open each file.")
        }
    }

    private func updateCacheSize() {
        cacheSize = WaveformCacheManager.shared.cacheSize()
    }
}

private struct PlaybackSettings: View {
    @AppStorage(SettingsKey.subtitleDefault) private var subtitleDefault = SubtitleDefault.off
    @AppStorage(SettingsKey.defaultSpeed) private var defaultSpeed = 1.0
    @AppStorage(SettingsKey.preservePitch) private var preservePitch = true
    @AppStorage(SettingsKey.resumeEnabled) private var resumeEnabled = true
    @AppStorage(SettingsKey.pauseOtherWindows) private var pauseOtherWindows = true
    @AppStorage(SettingsKey.skipBackInterval) private var skipBack = 5
    @AppStorage(SettingsKey.skipForwardInterval) private var skipForward = 5

    var body: some View {
        Form {
            Section("Skip") {
                Picker("Back", selection: $skipBack) {
                    ForEach(PlaybackDefaults.skipChoices, id: \.self) { seconds in
                        Text("\(seconds) s").tag(seconds)
                    }
                }
                .onChange(of: skipBack) { NowPlaying.shared.refreshSkipIntervals() }
                Picker("Forward", selection: $skipForward) {
                    ForEach(PlaybackDefaults.skipChoices, id: \.self) { seconds in
                        Text("\(seconds) s").tag(seconds)
                    }
                }
                .onChange(of: skipForward) { NowPlaying.shared.refreshSkipIntervals() }
            }

            Section("Speed") {
                Picker("Default speed", selection: $defaultSpeed) {
                    ForEach(PlaybackDefaults.defaultSpeedChoices, id: \.self) { rate in
                        Text(String(format: "%g×", rate)).tag(rate)
                    }
                }
                Toggle("Preserve pitch when changing speed", isOn: $preservePitch)
                Text("Spectral time stretching keeps voices natural at other speeds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Playback") {
                Toggle("Resume where I left off", isOn: $resumeEnabled)
                Toggle("Pause other windows when one plays", isOn: $pauseOtherWindows)
            }

            Section("Video") {
                Picker("When a video opens", selection: $subtitleDefault) {
                    ForEach(SubtitleDefault.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.radioGroup)
                Text("Forced subtitles, which translate signs or foreign dialogue, still appear when they match the audio language.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Streams") {
                Text("Plays HLS streams (.m3u8) and media files over http or https. Streams have no waveform, and live streams can’t be scrubbed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Clear Recent URLs") {
                    StreamURL.clearRecent()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 560)
    }
}

#Preview {
    SettingsView()
}

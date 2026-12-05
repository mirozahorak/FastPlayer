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
            Tab("Shortcuts", systemImage: "keyboard") {
                ShortcutGuide()
                    .padding(24)
                    .frame(width: 480)
            }
            Tab("File Types", systemImage: "doc") {
                FileTypeSettings()
            }
        }
        .scenePadding()
    }
}

private struct GeneralSettings: View {
    @Environment(\.openWindow) private var openWindow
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
                Text("Scales the text in player windows, popovers and the welcome screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Appearance")
            }

            Section("Waveform Cache") {
                LabeledContent("Size") {
                    Text(cacheSize)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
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
                HStack {
                    if let location = WaveformCacheManager.shared.cacheLocation {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([location])
                        }
                    }
                    Spacer()
                    Button("Clear Cache…", role: .destructive) {
                        showDeleteConfirmation = true
                    }
                }
            }

            Section("Getting Started") {
                LabeledContent("Welcome screen") {
                    Button("Show Welcome Screen") {
                        AppDelegate.requestWelcome { openWindow(id: "mainWindow") }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 500)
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

    var body: some View {
        Form {
            Section("Subtitles") {
                Picker("When a video opens", selection: $subtitleDefault) {
                    ForEach(SubtitleDefault.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.radioGroup)
                Text("Forced subtitles, which translate signs or foreign dialogue, still appear when they match the audio language. Change the subtitles for one video with the captions button in the player.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Streams") {
                LabeledContent("Open URL…") {
                    Text("⌘L").font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                }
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
        .frame(width: 480, height: 330)
    }
}

private struct FileTypeSettings: View {
    var body: some View {
        Form {
            Section("Supported Formats") {
                LabeledContent("Video", value: MediaFileSupport.videoFormatsDescription)
                LabeledContent("Audio", value: MediaFileSupport.audioFormatsDescription)
                LabeledContent("Streams", value: MediaFileSupport.streamFormatsDescription)
            }

            // The earlier "System Settings → Default Apps" steps and button pointed at a pane
            // that does not handle media files (the button opened Full Disk Access).
            Section("Make FastPlayer the Default Player") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Select a media file in Finder and choose File › Get Info.")
                    Text("2. Under “Open with”, choose FastPlayer.")
                    Text("3. Click “Change All…” to use FastPlayer for every file of that type.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 320)
    }
}

#Preview {
    SettingsView()
}

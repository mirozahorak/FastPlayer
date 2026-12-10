import SwiftUI
import AVFoundation
import AVKit
import AppKit
import UniformTypeIdentifiers

enum PlayerStyle {
    static let background = Color(red: 0.065, green: 0.075, blue: 0.085)
    static let accent = Color(red: 0.42, green: 0.88, blue: 0.73)
}

struct ContentView: View {
    @StateObject private var appState = AppState()
    @State private var showFilePicker = false
    @State private var isDragTargeted = false
    @State private var hostWindow: NSWindow?
    @State private var seekPreview: Double?
    @State private var showSpeed = false
    @State private var showShortcuts = false
    @State private var showGoTo = false
    @State private var showVideoOptions = false
    @State private var goToText = ""
    @State private var invalidTime = false
    @State private var showOpenURL = false
    @AppStorage(SettingsKey.textSize) private var textSize = TextSize.standard
    @AppStorage(SettingsKey.skipBackInterval) private var skipBackInterval = PlaybackDefaults.defaultSkipBack
    @AppStorage(SettingsKey.skipForwardInterval) private var skipForwardInterval = PlaybackDefaults.defaultSkipForward
    @FocusState private var timeFocused: Bool
    @FocusState private var playerFocused: Bool

    private var isVideo: Bool { appState.currentMediaType == .video }
    private var displayedTime: Double { seekPreview.map { $0 * appState.duration } ?? appState.currentTime }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.04))
            if appState.player == nil { emptyState } else { mediaLayout }
        }
        .background(PlayerStyle.background)
        .overlay {
            if isDragTargeted {
                Rectangle().strokeBorder(PlayerStyle.accent, lineWidth: 2)
                    .background(PlayerStyle.accent.opacity(0.06)).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let hud = appState.hudMessage {
                Text(hud)
                    .appFont(.headline, weight: .semibold)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.black.opacity(0.72), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                    .padding(.bottom, 92)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: appState.hudMessage)
        .frame(minWidth: 560, minHeight: isVideo ? 400 : 300)
        .windowFullScreenBehavior(isVideo ? .enabled : .disabled)
        .background(
            WindowReader { window in
                if hostWindow?.windowNumber != window?.windowNumber {
                    hostWindow = window
                    appState.hostWindow = window
                    if let window { AppDelegate.playerWindowNumbers.insert(window.windowNumber) }
                    updateWindowTitle(for: appState.currentFileURL)
                }
            }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDragTargeted) { providers in
            handleDrop(providers: providers)
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: MediaFileSupport.importerContentTypes) { result in
            switch result {
            case .success(let url):
                appState.loadVideo(url: url)
            case .failure(let error):
                // A cancelled/failed picker must not unload media that is already playing.
                appState.failedURL = nil
                appState.playbackError = error.localizedDescription
            }
        }
        .sheet(isPresented: $showOpenURL) {
            OpenURLView(onOpen: { url in showOpenURL = false; appState.loadVideo(url: url) },
                        onCancel: { showOpenURL = false })
                .environment(\.textScale, textSize.scale)
        }
        .onChange(of: appState.currentFileURL) {
            seekPreview = nil
            updateWindowTitle(for: appState.currentFileURL)
        }
        .onReceive(NotificationCenter.default.publisher(for: .requestMediaFilePicker)) { notification in
            guard let target = notification.object as? AppState, target === appState else { return }
            showFilePicker = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .requestOpenLocation)) { notification in
            guard let target = notification.object as? AppState, target === appState else { return }
            showOpenURL = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .requestGoToTime)) { notification in
            guard let target = notification.object as? AppState, target === appState else { return }
            showGoTo = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .requestShortcutGuide)) { notification in
            guard let target = notification.object as? AppState, target === appState else { return }
            showShortcuts = true
        }
        .focusable()
        .focused($playerFocused)
        .onKeyPress(phases: .down) { press in
            // In-window aliases (J/L/K/Home/End/0) must not fire while typing in a field.
            guard !isEditingText,
                  let action = Shortcut.aliasAction(for: press.key, modifiers: press.modifiers),
                  MenuState(appState).allows(Shortcut.item(action))
            else { return .ignored }
            appState.perform(action)
            return .handled
        }
        .onChange(of: showGoTo) { if !showGoTo { playerFocused = true } }
        .onChange(of: showShortcuts) { if !showShortcuts { playerFocused = true } }
        .onReceive(NotificationCenter.default.publisher(for: .requestOpenMediaURLs)) { notification in
            handleExternalOpenRequest(notification)
        }
        .onAppear {
            DispatchQueue.main.async {
                playerFocused = true
                consumePendingURLIfAvailable()
                updateWindowTitle(for: appState.currentFileURL)
                if AppDelegate.pendingOpenLocation {
                    AppDelegate.pendingOpenLocation = false
                    showOpenURL = true
                }
                if AppDelegate.pendingShortcutGuide {
                    AppDelegate.pendingShortcutGuide = false
                    showShortcuts = true
                }
            }
        }
        .onDisappear {
            if let hostWindow { AppDelegate.playerWindowNumbers.remove(hostWindow.windowNumber) }
            appState.cleanup()
        }
        .alert("Unable to Play Media", isPresented: Binding(
            get: { appState.playbackError != nil },
            set: { if !$0 { appState.playbackError = nil } }
        )) {
            if appState.failedURL?.isFileURL == false {
                Button("Retry") { appState.retryFailedURL() }
                Button("Cancel", role: .cancel) { appState.dismissFailure() }
            } else {
                Button("OK") { appState.dismissFailure() }
            }
        } message: {
            Text(appState.playbackError ?? "")
        }
        .environment(\.textScale, textSize.scale)
        .preferredColorScheme(.dark)
        .tint(PlayerStyle.accent)
        .focusedSceneValue(\.menuActions, appState)
        .focusedSceneValue(\.menuState, MenuState(appState))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: appState.isRemote ? "dot.radiowaves.left.and.right" : isVideo ? "film" : "waveform")
                .appFont(.display, weight: .light).foregroundStyle(PlayerStyle.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(headerTitle)
                    .appFont(.title, weight: .semibold).lineLimit(1).truncationMode(.middle)
                Text(headerSubtitle)
                    .appFont(.caption, weight: .medium, design: .monospaced).tracking(1.2)
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            Button { showFilePicker = true } label: { Image(systemName: "folder") }
                .help("Open media · ⌘O").accessibilityLabel("Open Media File")
            Button { showOpenURL = true } label: { Image(systemName: "link") }
                .help("Open URL · ⌘L").accessibilityLabel("Open URL")
            Button { showShortcuts.toggle() } label: { Image(systemName: "keyboard") }
                .help("Keyboard shortcuts · ⌘/").accessibilityLabel("Keyboard Shortcuts")
                .popover(isPresented: $showShortcuts) { ShortcutGuide().padding(20) }
            if isVideo {
                Button { showVideoOptions.toggle() } label: { Image(systemName: "captions.bubble") }
                    .accessibilityLabel("Audio and Subtitles").help("Audio tracks and subtitles")
                    .popover(isPresented: $showVideoOptions) { videoOptions }
                Button { appState.toggleFullScreen() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .help("Full screen · ⌃⌘F").accessibilityLabel("Toggle Full Screen")
            }
        }
        .buttonStyle(.borderless)
        .appFont(.title)
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    private var headerTitle: String {
        guard let url = appState.currentFileURL else { return "FastPlayer" }
        return url.isFileURL ? url.deletingPathExtension().lastPathComponent : AppState.displayName(for: url)
    }

    private var headerSubtitle: String {
        guard let url = appState.currentFileURL else { return String(localized: "Open. Play. Find your moment.") }
        if appState.isRemote {
            let kind = url.pathExtension.lowercased() == "m3u8" ? "HLS" : (url.scheme ?? "").uppercased()
            return appState.isLive ? String(localized: "\(kind)  /  LIVE") : String(localized: "\(kind)  /  STREAM")
        }
        return "\(url.pathExtension.uppercased())  /  " + (isVideo ? String(localized: "VIDEO") : String(localized: "AUDIO"))
    }

    private var mediaLayout: some View {
        VStack(spacing: 0) {
            if let player = appState.player, isVideo {
                PlayerView(player: player, onFileDrop: { appState.loadVideo(url: $0) },
                           onDropTargetedChanged: { isDragTargeted = $0 })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
            }
            timeline
                .frame(height: isVideo ? 106 : nil)
                .frame(maxHeight: isVideo ? nil : .infinity)
            statusLine
            Divider()
            controls
        }
    }

    private var timeline: some View {
        VStack(spacing: 10) {
            if appState.isLive {
                liveIndicator
            } else {
            WaveformView(data: appState.waveformData, currentTime: displayedTime, duration: appState.duration,
                         onPreview: { seekPreview = $0 },
                         onSeek: { appState.seekToProgress($0); seekPreview = nil })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(appState.timeString(from: displayedTime)) of \(appState.timeString(from: appState.duration))")
                .accessibilityAdjustableAction {
                    appState.skip(seconds: $0 == .increment
                                  ? PlaybackDefaults.skipForwardInterval
                                  : -PlaybackDefaults.skipBackInterval)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Button { showGoTo = true } label: {
                    Text(appState.timeString(from: displayedTime))
                        .appFont(isVideo ? .timeSmall : .timeLarge, weight: .medium, design: .monospaced)
                        .foregroundStyle(seekPreview == nil ? .white : PlayerStyle.accent)
                }
                .buttonStyle(.plain).help("Go to time · ⌘G")
                .disabled(appState.isLive)
                .accessibilityLabel("Go to Time")
                .accessibilityValue(appState.timeString(from: displayedTime))
                .accessibilityAddTraits(.updatesFrequently)
                .popover(isPresented: $showGoTo) { goToTime }
                Spacer()
                if !appState.isLive {
                    let remaining = appState.timeString(from: max(0, appState.duration - displayedTime))
                    let total = appState.timeString(from: appState.duration)
                    HStack(spacing: 4) {
                        Text("−" + remaining)
                        Text("/ " + total)
                    }
                    .appFont(.callout, design: .monospaced).foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(remaining) remaining of \(total)"))
                }
            }
        }
        .padding(.horizontal, 24).padding(.top, isVideo ? 12 : 30).padding(.bottom, 16)
    }

    private var liveIndicator: some View {
        HStack(spacing: 8) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Text("LIVE").appFont(.callout, weight: .semibold, design: .monospaced).tracking(1.2)
            Rectangle().fill(PlayerStyle.accent.opacity(0.35)).frame(height: 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Live stream")
    }

    @ViewBuilder private var statusLine: some View {
        if appState.isBuffering {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Buffering…")
                Spacer()
            }.appFont(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 12)
        } else if let resumed = appState.resumedFrom {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath").accessibilityHidden(true)
                Text("Resumed at \(appState.timeString(from: resumed))")
                Text("·").accessibilityHidden(true)
                Button("Start Over") { appState.startOverFromResume() }
                    .buttonStyle(.link)
                Spacer()
            }.appFont(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 12)
        } else if appState.isGeneratingWaveform {
            HStack(spacing: 10) {
                ProgressView(value: appState.waveformProgress).frame(width: 70)
                Text("Building waveform · \(Int(appState.waveformProgress * 100))%")
                Spacer()
                Button("Cancel") { appState.cancelWaveform() }.buttonStyle(.plain)
            }.appFont(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 12)
        } else if let error = appState.waveformError {
            HStack {
                Text(error).lineLimit(2)
                Spacer()
                Button("Retry") { appState.retryWaveform() }
            }.appFont(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 12)
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                iconButton(appState.isMuted ? "speaker.slash" : "speaker.wave.2", label: appState.isMuted ? "Unmute" : "Mute", help: "Mute · M") { appState.toggleMute() }
                Slider(value: $appState.volume, in: 0...1) { Text("Volume") }
                    .labelsHidden().frame(width: 110)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 20) {
                iconButton("gobackward.\(skipBackInterval)",
                           label: "Back \(skipBackInterval) Seconds",
                           help: "Back \(skipBackInterval) s · ← / J") {
                    appState.skipBackward()
                }
                .disabled(appState.isLive)
                Button { appState.playPause() } label: {
                    Image(systemName: appState.isPlaying ? "pause.fill" : "play.fill")
                        .appFont(.display, weight: .semibold)
                        .offset(x: appState.isPlaying ? 0 : 1)
                        .frame(width: 54, height: 54)
                        .foregroundStyle(PlayerStyle.background)
                        .background(PlayerStyle.accent, in: Circle())
                }
                .buttonStyle(.plain).help("Play / pause · Space")
                .accessibilityLabel(appState.isPlaying ? "Pause" : "Play")
                iconButton("goforward.\(skipForwardInterval)",
                           label: "Forward \(skipForwardInterval) Seconds",
                           help: "Forward \(skipForwardInterval) s · → / L") {
                    appState.skipForward()
                }
                .disabled(appState.isLive)
            }
            HStack(spacing: 12) {
                iconButton("repeat", label: "Loop", help: "Loop file · R", active: appState.isLooping) { appState.toggleLoop() }
                    .accessibilityValue(appState.isLooping ? "On" : "Off")
                    .disabled(appState.isLive)
                Button { showSpeed.toggle() } label: {
                    Text(String(format: "%g×", appState.playbackRate))
                        .appFont(.callout, weight: .semibold, design: .monospaced)
                        .frame(minWidth: 38).padding(.vertical, 7).padding(.horizontal, 6)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain).help("Playback speed · [ / ] · Backslash to reset")
                .accessibilityLabel("Playback Speed")
                .accessibilityValue(String(format: "%g times", appState.playbackRate))
                .disabled(appState.isLive)
                .popover(isPresented: $showSpeed) { speedControls }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
        .background(Color.white.opacity(0.025))
    }

    private func iconButton(_ symbol: String, label: LocalizedStringKey, help: LocalizedStringKey, active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).appFont(.display)
                .frame(width: 28, height: 32)
                .foregroundStyle(active ? PlayerStyle.accent : Color.white.opacity(0.72))
        }.buttonStyle(.plain).accessibilityLabel(label).help(help)
    }

    private var speedControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Playback speed").appFont(.headline, weight: .bold)
                Spacer()
                Button("Reset") { appState.resetSpeed() }
            }
            HStack {
                ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                    Button(String(format: "%g×", rate)) { appState.setSpeed(rate) }
                        .tint(appState.playbackRate == rate ? PlayerStyle.accent : nil)
                }
            }
            HStack(spacing: 10) {
                Stepper(value: speedBinding, in: Double(PlaybackDefaults.minimumSpeed)...Double(PlaybackDefaults.maximumSpeed), step: 0.05) {
                    Text("Speed")
                }
                Spacer()
                Text(String(format: "%.2f×", appState.playbackRate))
                    .appFont(.callout, weight: .semibold, design: .monospaced)
                    .foregroundStyle(PlayerStyle.accent)
            }
            Slider(value: speedBinding, in: Double(PlaybackDefaults.minimumSpeed)...Double(PlaybackDefaults.maximumSpeed)) {
                Text("Speed")
            }.labelsHidden()
            Text("0.5×–4× · [ ] ±0.25× · ⇧[ ⇧] ±0.05× · \\ reset")
                .appFont(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(width: 340)
    }

    private var speedBinding: Binding<Double> {
        Binding(get: { Double(appState.playbackRate) },
                set: { appState.setSpeedSilently(Float($0)) })
    }

    private var videoOptions: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Audio & subtitles").appFont(.headline, weight: .bold)
            if let group = appState.audioGroup {
                Text("AUDIO TRACK").appFont(.caption).foregroundStyle(.secondary)
                ForEach(group.options, id: \.self) { option in
                    trackRow(option.displayName, selected: appState.selectedAudio == option) { appState.selectAudio(option) }
                }
            }
            if appState.subtitleGroup != nil {
                Divider()
                Text("SUBTITLES").appFont(.caption).foregroundStyle(.secondary)
                trackRow(String(localized: "Off"), selected: appState.selectedSubtitle == nil) { appState.selectSubtitle(nil) }
                ForEach(appState.visibleSubtitleOptions, id: \.self) { option in
                    trackRow(option.displayName, selected: appState.selectedSubtitle == option) { appState.selectSubtitle(option) }
                }
                Text("Forced subtitles in the audio’s language show even when subtitles are off.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if appState.audioGroup == nil && appState.subtitleGroup == nil {
                Text("No alternate tracks or subtitles.").foregroundStyle(.secondary)
            }
        }.appFont(.body).padding(20).frame(width: 280)
    }

    private func trackRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var goToTime: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Go to time").appFont(.headline, weight: .bold)
            HStack {
                TextField("12:34 or 90 seconds", text: $goToText)
                    .textFieldStyle(.roundedBorder).focused($timeFocused)
                    .onSubmit { jumpToTime() }
                Button("Go") { jumpToTime() }.keyboardShortcut(.defaultAction)
            }
            if invalidTime { Text("Enter seconds, m:ss, or h:mm:ss.").appFont(.caption).foregroundStyle(.orange) }
        }.padding(20).frame(width: 300).onAppear { timeFocused = true }
    }

    private func jumpToTime() {
        guard let seconds = AppState.parseTime(goToText) else { invalidTime = true; return }
        appState.seek(seconds: seconds)
        invalidTime = false
        showGoTo = false
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform.path").font(.system(size: 46, weight: .ultraLight)).foregroundStyle(PlayerStyle.accent)
                .accessibilityHidden(true)
            Text("Ready when you are.").appFont(.display, weight: .light)
            Text("Drop an audio file here, or open one.").appFont(.callout).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 7) {
                emptyTip("waveform", "Click the waveform to jump to any moment.")
                emptyTip("arrow.left.arrow.right", "← → skip · [ ] speed · R loops.")
                emptyTip("link", "Open a stream with ⌘L.")
            }
            .padding(.top, 4)
            HStack(spacing: 12) {
                Button("Open a File…") { showFilePicker = true }.buttonStyle(.borderedProminent)
                Button("Open URL…") { showOpenURL = true }
            }.controlSize(.large)
            Text("⌘O open file · ⌘L open URL · ⌘/ shortcuts")
                .appFont(.caption, design: .monospaced).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyTip(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol)
                .appFont(.callout)
                .foregroundStyle(PlayerStyle.accent)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(text).appFont(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var isEditingText: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        return responder is NSTextView || responder is NSTextField
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }

        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let url = extractFileURL(from: item) else { return }
            guard MediaFileSupport.isSupported(url: url) else {
                DispatchQueue.main.async {
                    appState.failedURL = nil
                    appState.playbackError = String(localized: "FastPlayer can’t open “\(url.lastPathComponent)”. Supported formats: \(MediaFileSupport.videoFormatsDescription), \(MediaFileSupport.audioFormatsDescription).")
                }
                return
            }

            DispatchQueue.main.async {
                appState.loadVideo(url: url)
            }
        }

        return true
    }

    private func handleExternalOpenRequest(_ notification: Notification) {
        guard
            let urls = notification.userInfo?[MediaOpenUserInfoKey.urls] as? [URL],
            let firstURL = urls.first
        else {
            return
        }

        if let targetWindowNumber = notification.userInfo?[MediaOpenUserInfoKey.targetWindowNumber] as? Int {
            guard hostWindow?.windowNumber == targetWindowNumber else { return }
        }

        appState.loadVideo(url: firstURL)
    }

    private func consumePendingURLIfAvailable() {
        guard let pendingURL = AppDelegate.popPendingURL() else { return }
        appState.loadVideo(url: pendingURL)
    }

    private func extractFileURL(from item: NSSecureCoding?) -> URL? {
        if let data = item as? Data {
            return URL(dataRepresentation: data, relativeTo: nil)
        }

        if let url = item as? URL {
            return url
        }

        if let url = item as? NSURL {
            return url as URL
        }

        return nil
    }

    private func updateWindowTitle(for url: URL?) {
        guard let hostWindow else { return }

        if let url {
            hostWindow.title = AppState.displayName(for: url)
            hostWindow.representedURL = url.isFileURL ? url : nil
        } else {
            hostWindow.title = "FastPlayer"
            hostWindow.representedURL = nil
        }
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    let onFileDrop: (URL) -> Void
    let onDropTargetedChanged: (Bool) -> Void

    func makeNSView(context: Context) -> DroppablePlayerView {
        let view = DroppablePlayerView()
        view.player = player
        view.controlsStyle = .none
        view.onFileDrop = onFileDrop
        view.onDropTargetChange = onDropTargetedChanged
        return view
    }

    func updateNSView(_ nsView: DroppablePlayerView, context: Context) {
        nsView.player = player
        nsView.onFileDrop = onFileDrop
        nsView.onDropTargetChange = onDropTargetedChanged
    }
}

final class DroppablePlayerView: AVPlayerView {
    var onFileDrop: ((URL) -> Void)?
    var onDropTargetChange: ((Bool) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard firstSupportedURL(from: sender) != nil else {
            onDropTargetChange?(false)
            return []
        }

        onDropTargetChange?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargetChange?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        firstSupportedURL(from: sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTargetChange?(false)

        guard let url = firstSupportedURL(from: sender) else { return false }
        onFileDrop?(url)
        return true
    }

    private func firstSupportedURL(from draggingInfo: NSDraggingInfo) -> URL? {
        let fileURLs = draggingInfo.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        return fileURLs?.first(where: { MediaFileSupport.isSupported(url: $0) })
    }
}

struct WindowReader: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            onResolve(view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            onResolve(nsView.window)
        }
    }
}

import SwiftUI
import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    static var playerWindowNumbers = Set<Int>()
    static var pendingWelcome = false
    static var pendingOpenLocation = false
    static var welcomeShownThisLaunch = false

    /// Shows the welcome sheet in the frontmost player window, opening one if none exists.
    static func requestWelcome(openWindow: () -> Void) {
        if let window = NSApp.orderedWindows.first(where: { playerWindowNumbers.contains($0.windowNumber) }) {
            window.makeKeyAndOrderFront(nil)
            NotificationCenter.default.post(name: .requestWelcome, object: nil,
                                            userInfo: [MediaOpenUserInfoKey.targetWindowNumber: window.windowNumber])
        } else {
            pendingWelcome = true
            openWindow()
        }
    }
    private static let lock = NSLock()
    private static var _pendingURLs: [URL] = []
    private var openWindowAction: (() -> Void)?
    
    static func pushURLs(_ urls: [URL]) {
        lock.lock()
        _pendingURLs.append(contentsOf: urls)
        lock.unlock()
    }
    
    static func popPendingURL() -> URL? {
        lock.lock()
        defer { lock.unlock() }
        guard !_pendingURLs.isEmpty else { return nil }
        return _pendingURLs.removeFirst()
    }
    
    func setOpenWindowAction(_ action: @escaping () -> Void) {
        self.openWindowAction = action
    }
    
    func application(_ application: NSApplication, open urls: [URL]) {
        openMediaURLs(urls, in: application)
    }
    
    func openMediaURLsFromMenu(_ urls: [URL]) {
        openMediaURLs(urls, in: NSApp)
    }
    
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        openMediaURLs([URL(fileURLWithPath: filename)], in: sender)
        return true
    }
    
    func application(_ application: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        openMediaURLs(urls, in: application)
        application.reply(toOpenOrPrint: .success)
    }
    
    private func openPendingURLsInNewWindows(count: Int) {
        guard count > 0 else { return }
        
        for i in 0..<count {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.2) {
                self.openWindowAction?()
            }
        }
    }
    
    private func openMediaURLs(_ urls: [URL], in application: NSApplication) {
        let supportedURLs = urls.filter { MediaFileSupport.isSupported(url: $0) }
        guard !supportedURLs.isEmpty else { return }
        
        if let targetWindow = ([application.keyWindow, application.mainWindow].compactMap { $0 } + application.orderedWindows).first(where: { Self.playerWindowNumbers.contains($0.windowNumber) }) {
            NotificationCenter.default.post(
                name: .requestOpenMediaURLs,
                object: nil,
                userInfo: [
                    MediaOpenUserInfoKey.urls: [supportedURLs[0]],
                    MediaOpenUserInfoKey.targetWindowNumber: targetWindow.windowNumber
                ]
            )
            
            let remainingURLs = Array(supportedURLs.dropFirst())
            if !remainingURLs.isEmpty {
                AppDelegate.pushURLs(remainingURLs)
                openPendingURLsInNewWindows(count: remainingURLs.count)
            }
        } else {
            AppDelegate.pushURLs(supportedURLs)
            openPendingURLsInNewWindows(count: max(1, supportedURLs.count))
        }
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleURL = CFBundleCopyBundleURL(CFBundleGetMainBundle()) {
            LSRegisterURL(bundleURL, true)
        }
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openWindowAction?()
        }
        return true
    }
}

@main
struct FastPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.menuActions) private var menuActions
    @AppStorage(SettingsKey.textSize) private var textSize = TextSize.standard
    
    var body: some Scene {
        WindowGroup(id: "mainWindow") {
            ContentView()
                .handlesExternalEvents(preferring: [], allowing: ["*"])
                .task {
                    appDelegate.setOpenWindowAction { [openWindow] in
                        openWindow(id: "mainWindow")
                    }
                }
        }
        .handlesExternalEvents(matching: ["mainWindow"])
        .restorationBehavior(.disabled)
        .defaultSize(width: 800, height: 420)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Media File…") {
                    if let menuActions = menuActions {
                        menuActions.openFile()
                    } else {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = MediaFileSupport.importerContentTypes
                        panel.begin { response in
                            if response == .OK, let url = panel.url { appDelegate.openMediaURLsFromMenu([url]) }
                        }
                    }
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Open URL…") {
                    if let menuActions {
                        menuActions.openLocation()
                    } else {
                        AppDelegate.pendingOpenLocation = true
                        openWindow(id: "mainWindow")
                    }
                }
                .keyboardShortcut("l", modifiers: .command)
                
                let recentMediaURLs = NSDocumentController.shared.recentDocumentURLs.filter { MediaFileSupport.isSupported(url: $0) }
                
                Menu("Open Recent") {
                    if recentMediaURLs.isEmpty {
                        Text("No Recent Documents")
                    } else {
                        ForEach(recentMediaURLs, id: \.self) { url in
                            Button(url.lastPathComponent) {
                                appDelegate.openMediaURLsFromMenu([url])
                            }
                        }
                        
                        Divider()
                        
                        Button("Clear Menu") {
                            NSDocumentController.shared.clearRecentDocuments(nil)
                        }
                    }
                }
                .disabled(recentMediaURLs.isEmpty)
                
                Divider()
                
                Button("New Window") {
                    openWindow(id: "mainWindow")
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            
            CommandMenu("Playback") {
                Button("Play/Pause") {
                    menuActions?.playPause()
                }
                .keyboardShortcut(.space, modifiers: [])
                
                Button("Stop") {
                    menuActions?.stop()
                }
                .keyboardShortcut("k", modifiers: [])
                
                Divider()
                
                Button("Back to Start") {
                    menuActions?.seekToStart()
                }
                .keyboardShortcut("0", modifiers: [])
                
                Button("Rewind 5s") {
                    menuActions?.rewind()
                }
                .keyboardShortcut("j", modifiers: [])
                
                Button("Forward 5s") {
                    menuActions?.forward()
                }
                .keyboardShortcut("l", modifiers: [])
                
                Button("Seek Back 5 Seconds") { menuActions?.skip(seconds: -5) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("Seek Forward 5 Seconds") { menuActions?.skip(seconds: 5) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                Button("Seek Back 1 Second") { menuActions?.skip(seconds: -1) }
                    .keyboardShortcut(.leftArrow, modifiers: .shift)
                Button("Seek Forward 1 Second") { menuActions?.skip(seconds: 1) }
                    .keyboardShortcut(.rightArrow, modifiers: .shift)
                Button("Seek Back 30 Seconds") { menuActions?.skip(seconds: -30) }
                    .keyboardShortcut(.leftArrow, modifiers: .option)
                Button("Seek Forward 30 Seconds") { menuActions?.skip(seconds: 30) }
                    .keyboardShortcut(.rightArrow, modifiers: .option)
                Button("Go to Time…") { menuActions?.goToTime() }
                    .keyboardShortcut("g", modifiers: .command)
                Divider()
                Button("Volume Up") { menuActions?.adjustVolume(0.05) }
                    .keyboardShortcut(.upArrow, modifiers: [])
                Button("Volume Down") { menuActions?.adjustVolume(-0.05) }
                    .keyboardShortcut(.downArrow, modifiers: [])
                Button("Mute / Unmute") { menuActions?.toggleMute() }
                    .keyboardShortcut("m", modifiers: [])
                Button("Loop File") { menuActions?.toggleLoop() }
                    .keyboardShortcut("r", modifiers: [])
                Button("Toggle Full Screen") { menuActions?.toggleFullScreen() }
                    .keyboardShortcut("f", modifiers: [.command, .control])
                Divider()
                
                Button("Increase Speed") {
                    menuActions?.increaseSpeed()
                }
                .keyboardShortcut("]", modifiers: [])
                
                Button("Decrease Speed") {
                    menuActions?.decreaseSpeed()
                }
                .keyboardShortcut("[", modifiers: [])
                
                Button("Reset Speed") {
                    menuActions?.resetSpeed()
                }
                .keyboardShortcut("\\", modifiers: [])
            }
            
            // Replaces the default "FastPlayer Help" item, which only said help isn't available.
            CommandGroup(replacing: .help) {
                Button("Welcome to FastPlayer") {
                    AppDelegate.requestWelcome { openWindow(id: "mainWindow") }
                }
                Divider()
                Link("FastPlayer on GitHub", destination: ProjectLinks.repository)
                Link("Report an Issue…", destination: ProjectLinks.issues)
                Divider()
                Link("More Apps by This Developer…", destination: ProjectLinks.moreApps)
            }

            // Our About window adds project links and a link to the developer's other apps.
            CommandGroup(replacing: .appInfo) {
                Button("About FastPlayer") {
                    openWindow(id: "about")
                }
            }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)

        Window("About FastPlayer", id: "about") {
            AboutView()
                .environment(\.textScale, textSize.scale)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        // The standard Settings scene: FastPlayer › Settings… (⌘,), not listed in the Window menu.
        Settings {
            SettingsView()
                .environment(\.textScale, textSize.scale)
        }
    }
}

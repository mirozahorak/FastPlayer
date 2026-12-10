import SwiftUI
import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    static var playerWindowNumbers = Set<Int>()
    static var pendingOpenLocation = false
    /// Help › Keyboard Shortcuts with no window open: the new window shows the guide.
    static var pendingShortcutGuide = false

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

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.post(name: .fastPlayerWillTerminate, object: nil)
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
    @FocusedValue(\.menuState) private var menuState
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
                .keyboardShortcut(Shortcut.item(.openFile).key ?? "o",
                                  modifiers: Shortcut.item(.openFile).modifiers)

                Button("Open URL…") {
                    if let menuActions {
                        menuActions.openLocation()
                    } else {
                        AppDelegate.pendingOpenLocation = true
                        openWindow(id: "mainWindow")
                    }
                }
                .keyboardShortcut(Shortcut.item(.openURL).key ?? "l",
                                  modifiers: Shortcut.item(.openURL).modifiers)
                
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
                .keyboardShortcut(Shortcut.item(.newWindow).key ?? "n",
                                  modifiers: Shortcut.item(.newWindow).modifiers)
            }
            
            CommandMenu("Playback") {
                ForEach(Shortcut.menuItems(.playback, group: .transport)) { item in
                    shortcutButton(item)
                }
                Divider()
                ForEach(Shortcut.menuItems(.playback, group: .skip)) { item in
                    shortcutButton(item)
                }
                Divider()
                Menu("Speed") {
                    ForEach(Shortcut.menuItems(.playback, group: .speed)) { item in
                        shortcutButton(item)
                    }
                }
                Menu("Volume") {
                    ForEach(Shortcut.menuItems(.playback, group: .volume)) { item in
                        shortcutButton(item)
                    }
                }
            }

            CommandGroup(after: .pasteboard) {
                Divider()
                shortcutButton(Shortcut.item(.copyTime))
            }
            
            // Replaces the default "FastPlayer Help" item, which only said help isn't available.
            CommandGroup(replacing: .help) {
                shortcutButton(Shortcut.item(.showShortcuts))
                Divider()
                Link("FastPlayer on GitHub", destination: ProjectLinks.repository)
                Link("Report an Issue…", destination: ProjectLinks.issues)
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

    @ViewBuilder
    private func shortcutButton(_ item: ShortcutItem) -> some View {
        Button {
            if let menuActions {
                menuActions.perform(item.action)
            } else if item.action == .showShortcuts {
                AppDelegate.pendingShortcutGuide = true
                openWindow(id: "mainWindow")
            }
        } label: {
            if let title = item.menuTitle {
                Text(title)
            } else {
                Text(item.display)
            }
        }
        .keyboardShortcut(item.key ?? .space, modifiers: item.modifiers)
        .disabled(isShortcutDisabled(item))
    }

    private func isShortcutDisabled(_ item: ShortcutItem) -> Bool {
        // The guide opens a window to host it when none is open.
        if item.action == .showShortcuts { return false }
        guard menuActions != nil, let state = menuState else { return true }
        return !state.allows(item)
    }
}

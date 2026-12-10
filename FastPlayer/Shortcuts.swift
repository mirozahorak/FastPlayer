import SwiftUI

/// Every keyboard action FastPlayer understands. This table is the single source of truth:
/// the menu bar, Help › Keyboard Shortcuts and the in-window aliases all read it.
enum ShortcutAction: String, CaseIterable {
    case playPause
    case pause
    case skipBackward
    case skipForward
    case skipBackwardFine
    case skipForwardFine
    case skipBackward30
    case skipForward30
    case goToStart
    case goToEnd
    case goToTime
    case toggleLoop
    case speedUp
    case speedDown
    case speedUpFine
    case speedDownFine
    case resetSpeed
    case volumeUp
    case volumeDown
    case volumeMax
    case volumeMin
    case toggleMute
    case copyTime
    case toggleFullScreen
    case openFile
    case openURL
    case newWindow
    case showShortcuts
}

enum ShortcutMenu {
    case file, playback, edit, view, help
}

enum ShortcutGroup {
    case none, transport, skip, speed, volume
}

struct ShortcutAlias {
    let key: KeyEquivalent
    let modifiers: EventModifiers

    init(_ key: KeyEquivalent, modifiers: EventModifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }

    init(_ character: Character) {
        self.key = KeyEquivalent(character)
        self.modifiers = []
    }
}

struct ShortcutItem: Identifiable {
    let action: ShortcutAction
    let menu: ShortcutMenu
    let group: ShortcutGroup
    let menuTitle: LocalizedStringKey?
    let display: String
    let help: LocalizedStringKey
    let key: KeyEquivalent?
    let modifiers: EventModifiers
    let aliases: [ShortcutAlias]
    let videoOnly: Bool
    let showInGuide: Bool

    var id: ShortcutAction { action }
}

enum Shortcut {
    static let all: [ShortcutItem] = [
        ShortcutItem(action: .playPause, menu: .playback, group: .transport,
                     menuTitle: "Play / Pause", display: "Space", help: "Play / pause",
                     key: .space, modifiers: [], aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .toggleLoop, menu: .playback, group: .transport,
                     menuTitle: "Loop", display: "R / ⌥⌘L", help: "Loop the file",
                     key: "r", modifiers: [],
                     aliases: [ShortcutAlias("l", modifiers: [.option, .command])],
                     videoOnly: false, showInGuide: true),
        ShortcutItem(action: .pause, menu: .playback, group: .none,
                     menuTitle: nil, display: "K", help: "Pause",
                     key: nil, modifiers: [], aliases: [ShortcutAlias("k")], videoOnly: false, showInGuide: true),

        ShortcutItem(action: .skipBackward, menu: .playback, group: .skip,
                     menuTitle: "Back", display: "← / J", help: "Back by the skip interval",
                     key: .leftArrow, modifiers: [], aliases: [ShortcutAlias("j")], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .skipForward, menu: .playback, group: .skip,
                     menuTitle: "Forward", display: "→ / L", help: "Forward by the skip interval",
                     key: .rightArrow, modifiers: [], aliases: [ShortcutAlias("l")], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .skipBackwardFine, menu: .playback, group: .skip,
                     menuTitle: "Back 1 Second", display: "⇧←", help: "Back 1 second",
                     key: .leftArrow, modifiers: .shift, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .skipForwardFine, menu: .playback, group: .skip,
                     menuTitle: "Forward 1 Second", display: "⇧→", help: "Forward 1 second",
                     key: .rightArrow, modifiers: .shift, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .skipBackward30, menu: .playback, group: .skip,
                     menuTitle: "Back 30 Seconds", display: "⌘←", help: "Back 30 seconds",
                     key: .leftArrow, modifiers: .command, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .skipForward30, menu: .playback, group: .skip,
                     menuTitle: "Forward 30 Seconds", display: "⌘→", help: "Forward 30 seconds",
                     key: .rightArrow, modifiers: .command, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .goToStart, menu: .playback, group: .skip,
                     menuTitle: "Go to Start", display: "⌥← / Home / 0", help: "Go to the start",
                     key: .leftArrow, modifiers: .option, aliases: [ShortcutAlias(.home), ShortcutAlias("0")],
                     videoOnly: false, showInGuide: true),
        ShortcutItem(action: .goToEnd, menu: .playback, group: .skip,
                     menuTitle: "Go to End", display: "⌥→ / End", help: "Go to the end",
                     key: .rightArrow, modifiers: .option, aliases: [ShortcutAlias(.end)],
                     videoOnly: false, showInGuide: true),
        ShortcutItem(action: .goToTime, menu: .playback, group: .skip,
                     menuTitle: "Go to Time…", display: "⌘G", help: "Go to an exact time",
                     key: "g", modifiers: .command, aliases: [], videoOnly: false, showInGuide: true),

        ShortcutItem(action: .speedUp, menu: .playback, group: .speed,
                     menuTitle: "Increase Speed", display: "]", help: "Speed +0.25×",
                     key: "]", modifiers: [], aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .speedDown, menu: .playback, group: .speed,
                     menuTitle: "Decrease Speed", display: "[", help: "Speed −0.25×",
                     key: "[", modifiers: [], aliases: [], videoOnly: false, showInGuide: true),
        // Shift-] types "}", and AppKit matches menu shortcuts by the typed character, so
        // the fine steps are bound to { and } (shown as ⇧[ / ⇧], the keys pressed).
        ShortcutItem(action: .speedUpFine, menu: .playback, group: .speed,
                     menuTitle: "Increase Speed Fine", display: "⇧]", help: "Speed +0.05×",
                     key: "}", modifiers: [], aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .speedDownFine, menu: .playback, group: .speed,
                     menuTitle: "Decrease Speed Fine", display: "⇧[", help: "Speed −0.05×",
                     key: "{", modifiers: [], aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .resetSpeed, menu: .playback, group: .speed,
                     menuTitle: "Reset Speed", display: "\\", help: "Reset to the default speed",
                     key: "\\", modifiers: [], aliases: [], videoOnly: false, showInGuide: true),

        ShortcutItem(action: .volumeUp, menu: .playback, group: .volume,
                     menuTitle: "Volume Up", display: "↑", help: "Volume up 5%",
                     key: .upArrow, modifiers: [], aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .volumeDown, menu: .playback, group: .volume,
                     menuTitle: "Volume Down", display: "↓", help: "Volume down 5%",
                     key: .downArrow, modifiers: [], aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .volumeMax, menu: .playback, group: .volume,
                     menuTitle: "Volume Max", display: "⌥↑", help: "Volume max",
                     key: .upArrow, modifiers: .option, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .volumeMin, menu: .playback, group: .volume,
                     menuTitle: "Volume Min", display: "⌥↓", help: "Volume min",
                     key: .downArrow, modifiers: .option, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .toggleMute, menu: .playback, group: .volume,
                     menuTitle: "Mute / Unmute", display: "M", help: "Mute / unmute",
                     key: "m", modifiers: [], aliases: [], videoOnly: false, showInGuide: true),

        ShortcutItem(action: .copyTime, menu: .edit, group: .none,
                     menuTitle: "Copy Current Time", display: "⌘C", help: "Copy the current time",
                     key: "c", modifiers: .command, aliases: [], videoOnly: false, showInGuide: true),

        ShortcutItem(action: .toggleFullScreen, menu: .view, group: .none,
                     menuTitle: nil, display: "⌃⌘F", help: "Full screen (video windows)",
                     key: "f", modifiers: [.command, .control], aliases: [], videoOnly: true, showInGuide: true),

        ShortcutItem(action: .openFile, menu: .file, group: .none,
                     menuTitle: "Open Media File…", display: "⌘O", help: "Open a file",
                     key: "o", modifiers: .command, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .openURL, menu: .file, group: .none,
                     menuTitle: "Open URL…", display: "⌘L", help: "Open a stream URL",
                     key: "l", modifiers: .command, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .newWindow, menu: .file, group: .none,
                     menuTitle: "New Window", display: "⌘N", help: "Open a new window",
                     key: "n", modifiers: .command, aliases: [], videoOnly: false, showInGuide: true),
        ShortcutItem(action: .showShortcuts, menu: .help, group: .none,
                     menuTitle: "Keyboard Shortcuts", display: "⌘/", help: "Show every shortcut",
                     key: "/", modifiers: .command, aliases: [], videoOnly: false, showInGuide: true)
    ]

    static func item(_ action: ShortcutAction) -> ShortcutItem {
        all.first { $0.action == action } ?? all[0]
    }

    static func menuItems(_ menu: ShortcutMenu, group: ShortcutGroup? = nil) -> [ShortcutItem] {
        all.filter { item in
            item.menu == menu && item.menuTitle != nil && (group == nil || item.group == group)
        }
    }

    /// The modifiers that tell shortcuts apart. AppKit adds Function to Home, End and the
    /// arrow keys, and Caps Lock or the numeric pad can be set too; those don't count.
    static let significantModifiers: EventModifiers = [.shift, .control, .option, .command]

    static func aliasAction(for key: KeyEquivalent, modifiers: EventModifiers) -> ShortcutAction? {
        let pressed = modifiers.intersection(significantModifiers)
        for item in all {
            for alias in item.aliases where alias.key.character == key.character
                && alias.modifiers.intersection(significantModifiers) == pressed {
                return item.action
            }
        }
        return nil
    }

    static var guideRows: [(String, LocalizedStringKey)] {
        all.filter(\.showInGuide).map { ($0.display, $0.help) }
    }
}

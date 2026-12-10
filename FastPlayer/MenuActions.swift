import SwiftUI

/// What the menu bar can ask of the focused player window.
protocol MenuActions: AnyObject {
    var hasMedia: Bool { get }
    var isLiveMedia: Bool { get }
    var isVideoMedia: Bool { get }
    var isPlayingMedia: Bool { get }
    var isMutedMedia: Bool { get }
    var isLoopingMedia: Bool { get }

    func openFile()
    func openLocation()
    func perform(_ action: ShortcutAction)
}

/// A value snapshot of what the focused window can do, for enabling menu items. The window
/// publishes a new value whenever its state changes, so the menu bar re-evaluates; the
/// `MenuActions` object reference alone never changes and left items stuck disabled.
struct MenuState: Equatable {
    var hasMedia = false
    var isLive = false
    var isVideo = false

    @MainActor init(_ actions: MenuActions) {
        hasMedia = actions.hasMedia
        isLive = actions.isLiveMedia
        isVideo = actions.isVideoMedia
    }
}

extension MenuState {
    /// One availability rule for a shortcut's menu item and its in-window aliases.
    func allows(_ item: ShortcutItem) -> Bool {
        if item.videoOnly && !isVideo { return false }
        switch item.action {
        case .playPause, .pause, .copyTime:
            return hasMedia
        case .skipBackward, .skipForward, .skipBackwardFine, .skipForwardFine,
             .skipBackward30, .skipForward30, .goToStart, .goToEnd, .goToTime,
             .toggleLoop, .speedUp, .speedDown, .speedUpFine, .speedDownFine, .resetSpeed:
            return hasMedia && !isLive
        case .volumeUp, .volumeDown, .volumeMax, .volumeMin, .toggleMute:
            return hasMedia
        case .toggleFullScreen:
            return isVideo
        default:
            return true
        }
    }
}

struct MenuStateKey: FocusedValueKey {
    typealias Value = MenuState
}

struct MenuActionsKey: FocusedValueKey {
    typealias Value = MenuActions
}

extension FocusedValues {
    var menuActions: MenuActionsKey.Value? {
        get { self[MenuActionsKey.self] }
        set { self[MenuActionsKey.self] = newValue }
    }
    var menuState: MenuStateKey.Value? {
        get { self[MenuStateKey.self] }
        set { self[MenuStateKey.self] = newValue }
    }
}

import SwiftUI

protocol MenuActions {
    func openFile()
    func openLocation()
    func playPause()
    func stop()
    func seekToStart()
    func rewind()
    func forward()
    func increaseSpeed()
    func decreaseSpeed()
    func skip(seconds: Double)
    func adjustVolume(_ delta: Double)
    func toggleMute()
    func toggleLoop()
    func goToTime()
    func toggleFullScreen()
    func resetSpeed()
}

struct MenuActionsKey: FocusedValueKey {
    typealias Value = MenuActions
}

extension FocusedValues {
    var menuActions: MenuActionsKey.Value? {
        get { self[MenuActionsKey.self] }
        set { self[MenuActionsKey.self] = newValue }
    }
}

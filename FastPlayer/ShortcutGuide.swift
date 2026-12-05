import SwiftUI

struct ShortcutGuide: View {
    static let rows: [(String, LocalizedStringKey)] = [
        ("Space", "Play / pause"), ("← / → or J / L", "Back / forward 5 seconds"),
        ("⇧← / ⇧→", "Fine seek · 1 second"), ("⌥← / ⌥→", "Jump · 30 seconds"),
        ("↑ / ↓", "Volume ±5%"), ("M", "Mute / unmute"),
        ("[ / ]", "Speed ±0.25×"), ("\\", "Reset speed"),
        ("R", "Loop file"), ("0", "Back to start"), ("K", "Stop and rewind"),
        ("⌘G", "Go to time"), ("⌘O", "Open media"), ("⌘L", "Open URL"), ("⌃⌘F", "Full screen")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Keyboard Shortcuts").appFont(.headline, weight: .bold)
            ForEach(Self.rows, id: \.0) { key, action in
                // People scan for the action, so it gets the primary color; the keys are secondary.
                HStack(spacing: 24) {
                    Text(action).appFont(.body)
                    Spacer()
                    Text(key).appFont(.callout, weight: .medium, design: .monospaced).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }.frame(minWidth: 340)
    }
}

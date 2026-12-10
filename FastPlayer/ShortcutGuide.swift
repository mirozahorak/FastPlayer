import SwiftUI

/// Help › Keyboard Shortcuts (⌘/). Generated from `Shortcut.all`, so it cannot drift from
/// the menu bar or the in-window key handling.
struct ShortcutGuide: View {
    private var rows: [(String, LocalizedStringKey)] { Shortcut.guideRows }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard Shortcuts").appFont(.headline, weight: .bold)
            // The full table is taller than short displays (and grows with the text size),
            // so the popover keeps a bounded, scrollable content area.
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(rows, id: \.0) { key, action in
                        // People scan for the action, so it gets the primary color; the keys are secondary.
                        HStack(spacing: 24) {
                            Text(action).appFont(.body)
                            Spacer()
                            Text(key).appFont(.callout, weight: .medium, design: .monospaced).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.trailing, 6)
            }
            .frame(height: 520)
        }
        .frame(width: 380)
    }
}

import SwiftUI

/// One-screen first-run guide. Shown once on the first empty player window; it can be
/// reopened from Help › Welcome to FastPlayer or Settings › General.
struct WelcomeView: View {
    let onOpenFile: () -> Void
    let onSkip: () -> Void

    private struct Tip: Identifiable {
        let id: String
        let symbol: String
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
    }

    private let tips = [
        Tip(id: "open", symbol: "tray.and.arrow.down", title: "Open or drop a file",
            detail: "Press ⌘O, or drop audio or video on the window. ⌘L opens a stream URL."),
        Tip(id: "seek", symbol: "waveform", title: "Click the waveform to jump",
            detail: "Drag along it to preview a spot. ← and → skip 5 seconds, with ⇧ for 1 second and ⌥ for 30."),
        Tip(id: "speed", symbol: "gauge.with.dots.needle.67percent", title: "Change speed and loop",
            detail: "[ and ] change speed, \\ resets it, R loops. Space plays and pauses.")
    ]

    var body: some View {
        // Compact enough to fit inside the default 420-point player window as a sheet.
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Welcome to FastPlayer")
                    .appFont(.display, weight: .semibold)
                Text("A quick player for audio and video. Three things worth knowing:")
                    .appFont(.body)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(tips) { tip in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Image(systemName: tip.symbol)
                            .appFont(.title)
                            .foregroundStyle(.tint)
                            .frame(width: 26)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tip.title).appFont(.headline, weight: .bold)
                            Text(tip.detail)
                                .appFont(.body)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            HStack {
                Text("Reopen it from Help › Welcome to FastPlayer.")
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Skip", action: onSkip)
                    .keyboardShortcut(.cancelAction)
                Button("Open a File…", action: onOpenFile)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 520)
    }
}

#Preview {
    WelcomeView(onOpenFile: {}, onSkip: {})
}

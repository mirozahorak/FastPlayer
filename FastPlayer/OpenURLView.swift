import SwiftUI

/// File › Open URL…: plays an HLS stream (.m3u8) or a media file over http(s).
struct OpenURLView: View {
    let onOpen: (URL) -> Void
    let onCancel: () -> Void

    @State private var text = ""
    @State private var error: StreamURL.ValidationError?
    @State private var recent = StreamURL.recent
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Open URL")
                    .appFont(.title, weight: .semibold)
                Text("Paste the address of a stream or a media file.")
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
            }

            TextField("https://example.com/live/stream.m3u8", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onSubmit(open)
                .onChange(of: text) { error = nil }
                .accessibilityLabel("Stream address")

            if let error {
                Label(message(for: error), systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text("Supported: \(MediaFileSupport.streamFormatsDescription). Streams have no waveform.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }

            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Recent")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear") {
                            StreamURL.clearRecent()
                            recent = []
                        }
                        .buttonStyle(.link)
                        .appFont(.caption)
                    }
                    ForEach(recent, id: \.self) { url in
                        Button { text = url.absoluteString; open() } label: {
                            Text(url.absoluteString)
                                .appFont(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(url.absoluteString)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Open", action: open)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 460)
        // No clipboard prefill: reading the pasteboard unasked triggers the macOS paste-privacy prompt.
        .onAppear { fieldFocused = true }
    }

    private func open() {
        switch StreamURL.validate(text) {
        case .success(let url): onOpen(url)
        case .failure(let failure): error = failure
        }
    }

    private func message(for error: StreamURL.ValidationError) -> LocalizedStringKey {
        switch error {
        case .empty: "Enter an address."
        case .notAWebAddress: "Use an address that starts with http:// or https://."
        case .missingHost: "That address has no server name."
        }
    }
}

#Preview {
    OpenURLView(onOpen: { _ in }, onCancel: {})
}

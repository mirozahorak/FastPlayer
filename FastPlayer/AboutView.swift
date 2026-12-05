import SwiftUI

/// Links to this project. Update `repository` if the public repository moves.
enum ProjectLinks {
    static let repository = URL(string: "https://github.com/mirozahorak/FastPlayer")!
    static let issues = URL(string: "https://github.com/mirozahorak/FastPlayer/issues")!
    static let license = URL(string: "https://github.com/mirozahorak/FastPlayer/blob/main/LICENSE")!
    /// The developer's page listing their other apps (About and Help › More Apps by This Developer…).
    static let moreApps = URL(string: "https://mirozahorak.github.io/misia-apps/")!
}

struct AboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return String(localized: "Version \(short) (\(build))")
    }

    private var copyright: String? {
        Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .accessibilityHidden(true)
                Text("FastPlayer")
                    .appFont(.display, weight: .bold)
                Text(version)
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("A fast audio and video player for the Mac, with a waveform you can click to find any moment.")
                    .appFont(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                HStack(spacing: 16) {
                    Link("Source Code", destination: ProjectLinks.repository)
                    Link("Report an Issue", destination: ProjectLinks.issues)
                    Link("MIT License", destination: ProjectLinks.license)
                }
                .appFont(.callout)
                .padding(.top, 6)
            }
            .padding(.horizontal, 28)
            .padding(.top, 28)
            .padding(.bottom, 20)

            Divider()

            Link(destination: ProjectLinks.moreApps) {
                HStack(spacing: 12) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 18, weight: .regular))
                        .frame(width: 36, height: 36)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("More Apps by This Developer")
                            .appFont(.body, weight: .semibold)
                            .foregroundStyle(.primary)
                        Text("Small, focused Mac apps")
                            .appFont(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right")
                        .appFont(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
            .accessibilityHint(Text("Opens the developer’s website"))

            if let copyright {
                Text(copyright)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 18)
            }
        }
        .frame(width: 440)
    }
}

#Preview {
    AboutView()
}

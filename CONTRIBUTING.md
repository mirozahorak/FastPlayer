# Contributing to FastPlayer

Thanks for helping. FastPlayer is a small app with a narrow goal: open media instantly, play
it smoothly, and let people find the moment they need. Contributions that keep it fast and
simple are the most welcome.

## Before you start

- **Bugs:** open an issue with your macOS version, the FastPlayer version (FastPlayer › About
  FastPlayer), and the format of the file or stream. A small sample file helps most.
- **Features:** open an issue first so we can agree on the shape before you write code.
  FastPlayer plays what AVFoundation can decode; adding codecs (MKV, AVI, WebM…) means a
  third-party decoder and is out of scope for now.
- **Security problems:** see [SECURITY.md](SECURITY.md). Please don't file them as issues.

## Building

You need macOS 15.7 or later and Xcode 26 or later. No Apple Developer account is required.

```bash
git clone https://github.com/mirozahorak/FastPlayer.git
cd FastPlayer
open FastPlayer.xcodeproj   # then ⌘R
```

Or from the command line:

```bash
xcodebuild -project FastPlayer.xcodeproj -scheme FastPlayer -configuration Debug build
```

A fresh clone signs the app ad hoc ("Sign to Run Locally"). To sign with your own team, copy
`Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` and fill in your
Team ID. That file is ignored by git; never commit it.

## Tests

```bash
Tests/run-regressions.sh
```

The script compiles the app's playback, waveform, cache and streaming code into two
command-line test programs and runs them against generated fixtures, including a local
HTTP server on 127.0.0.1 for the streaming checks. It never touches your real
`~/Library`. Install `ffmpeg` (`brew install ffmpeg`) to include the HLS and subtitle checks;
without it they are skipped.

Run it before opening a pull request, and add a check to `Tests/FeatureRegression.swift`
when you change behavior it covers.

## Pull requests

- Keep each pull request to one change, with a short description of what and why.
- Match the existing style: SwiftUI, `@MainActor` by default, no new dependencies.
- User-facing text goes through the String Catalog (`FastPlayer/Localizable.xcstrings`).
  Use plain string literals in SwiftUI views, or `String(localized:)` elsewhere. If you
  can, add the Slovak translation too; otherwise say so and it will be added.
- Use the player's text styles (`.appFont(...)`) instead of fixed point sizes, so the
  Text Size setting keeps working.
- Check both a short and a long file, a video, and a stream (File › Open URL…) if your
  change touches playback.

## Code of conduct

Be kind and assume good intent. Harassment or personal attacks are not tolerated in issues,
pull requests or discussions.

## License

By contributing you agree that your contributions are licensed under the
[MIT License](LICENSE).

# FastPlayer

**An audio player for the Mac (it plays video too).** It opens in under half a second, shows
the whole file as a waveform, and lets you click anywhere to jump straight to the moment you
need. Free and open source.

![FastPlayer playing a podcast episode, with the played part of the waveform in mint](docs/images/waveform.png)

## Why FastPlayer

- **Fast.** The first window is up in about 0.3–0.5 s. A 720p video shows its first frame
  about 0.1 s after you open it, and 4K HEVC uses hardware decoding (about 4 % CPU).
  Audio playback sits under 1 % CPU.
- **A waveform you can use.** Every audio and video file gets a waveform. Click to jump, drag
  to preview a spot, and see where the speech or music is before you get there. A one-hour
  file takes 1–3 s the first time; after that it shows instantly from the cache.
- **Made for the keyboard.** Space plays, ← and → skip by the interval you choose (⇧ for
  1 second, ⌘ for 30), `[` and `]` change speed from 0.5× to 4×, R loops, ⌘G goes to an
  exact time. Help › Keyboard Shortcuts (⌘/) lists every key.
- **Works with the media keys.** The Play key, AirPods and Control Center control FastPlayer,
  and the Now Playing panel shows the title, artist, album and artwork.
- **Streams, too.** File › Open URL… (⌘L) plays HLS (`.m3u8`) streams and media files over
  http or https, with buffering and live states.
- **Respectful.** No account, no analytics, no ads. Sandboxed, and it reads only the files you
  open. English and Slovak.

*Speeds measured on an Apple silicon Mac with macOS 27.2.*

| Live HLS stream | Open URL |
|---|---|
| ![A live HLS radio stream with a LIVE indicator instead of a waveform](docs/images/live-stream.png) | ![The Open URL sheet](docs/images/open-url.png) |

| Settings | In Slovak |
|---|---|
| ![Settings › General: text size and waveform cache limit](docs/images/settings.png) | ![The empty player window in Slovak](docs/images/slovak.png) |

## Features

- Audio: MP3, AAC, M4A (AAC and ALAC), WAV, FLAC, Ogg Vorbis and Opus, AIFF.
- Video: MP4, M4V, MOV (H.264 and HEVC, up to 4K60).
- Streams: HLS (`.m3u8`, live and on demand) and progressive MP4, MP3 and AAC over http(s).
- Waveform seeking with a drag preview; a cache with a size limit you choose (50 MB by default).
- Speed from 0.5× to 4× with pitch preservation, gapless loop, Go to Time (`12:34`,
  `1:02:03` or `90`), a perceptual volume curve, mute and a transient action HUD.
- Skip back and forward intervals you choose (5, 10, 15 or 30 seconds) for the arrow keys,
  transport buttons and media keys.
- Resume where you left off in long audio files, with a Start Over button when a file reopens.
- Alternate audio tracks and subtitles. Subtitles are off by default (or on in your preferred
  language); forced subtitles that translate signs or foreign dialogue still show.
- Text size setting (Small to Extra Large) for the player and popovers.
- Settings › Playback collects skip intervals, default speed, pitch preservation, resume and
  subtitle defaults; Settings › General holds text size and the waveform cache.
- One window per file, drag and drop, Open Recent, full screen. The display stays awake
  while a video plays.

FastPlayer plays what macOS can decode. MKV, AVI, WMV, FLV, WebM and WMA need third-party
codecs and are not supported.

## Download

Download **FastPlayer-1.2.0.dmg** from the
[latest release](https://github.com/mirozahorak/FastPlayer/releases/latest), open it and drag
**FastPlayer** to Applications. The app is signed with a Developer ID and notarized by Apple,
so it opens without warnings. It needs macOS 15.7 or later and runs natively on Apple silicon
and Intel Macs.

To make FastPlayer the default player for a file type: select a file in Finder, choose
File › Get Info, pick FastPlayer under **Open with**, then click **Change All…**.

## Build from source

You need macOS 15.7 or later and Xcode 27 or later. You do **not** need an Apple Developer
account: a fresh clone signs the app ad hoc so it runs on your Mac.

```bash
git clone https://github.com/mirozahorak/FastPlayer.git
cd FastPlayer
open FastPlayer.xcodeproj
```

Press ⌘R in Xcode. Or build from the command line:

```bash
xcodebuild -project FastPlayer.xcodeproj -scheme FastPlayer -configuration Release build
```

To sign with your own team, copy `Config/Signing.local.xcconfig.example` to
`Config/Signing.local.xcconfig` and set your Team ID. That file is ignored by git.

### Tests

```bash
Tests/run-regressions.sh
```

This builds the playback, waveform, cache and streaming code into two small test programs and
runs them against generated media, including HLS streams served from 127.0.0.1. Install
`ffmpeg` (`brew install ffmpeg`) to run the HLS and subtitle checks too.

## Project layout

| Path | What it is |
|---|---|
| `FastPlayer/AppState.swift` | Playback: AVPlayer, streams, subtitles, waveform jobs |
| `FastPlayer/ContentView.swift` | The player window |
| `FastPlayer/WaveformGenerator.swift`, `WaveformView.swift`, `WaveformCacheManager.swift` | Waveform decoding, drawing and the LRU cache |
| `FastPlayer/OpenURLView.swift` | File › Open URL… |
| `FastPlayer/SettingsView.swift`, `AppSettings.swift` | Settings and the shared options |
| `FastPlayer/AboutView.swift` | About FastPlayer and the developer's other apps |
| `FastPlayer/Localizable.xcstrings` | English and Slovak strings |
| `Config/Signing.xcconfig` | Code signing defaults (ad hoc), with an optional local override |
| `Tests/` | Regression programs and the fixture server |
| `scripts/build-release.sh` | Builds the signed, notarized DMG (maintainers; see `HOW_TO_RELEASE.md`) |

## Contributing

Bug reports, translations and pull requests are welcome. See
[CONTRIBUTING.md](CONTRIBUTING.md). Please report security problems privately, as described in
[SECURITY.md](SECURITY.md).

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

FastPlayer is released under the [MIT License](LICENSE).

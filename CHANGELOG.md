# Changelog

All notable changes to FastPlayer are listed here. Versions follow
[Semantic Versioning](https://semver.org).

## 1.1.0 (2026-12-05)

First open-source release.

- **Waveform seeking.** Every audio and video file gets a waveform: click to jump, drag to
  preview a spot. A one-hour file takes 1–3 s the first time and opens instantly after that.
- **Fast.** The window is up in about half a second; 4K HEVC plays with hardware decoding.
- **Keyboard first.** Space, ← and → (⇧ for 1 s, ⌥ for 30 s), `[` and `]` for speed from
  0.5× to 10×, R to loop, ⌘G to go to an exact time. Every shortcut is listed in
  Settings › Shortcuts.
- **Open URL… (⌘L)** plays HLS streams (`.m3u8`, live and on demand) and media files over
  http or https, with buffering and live states, a Retry button and recent addresses.
- **Audio tracks and subtitles.** Subtitles are off by default, or on in your preferred
  language; forced subtitles still show.
- **Settings:** text size (Small to Extra Large), a waveform cache limit (50 MB by default,
  least recently used first), subtitle defaults and supported file types.
- **Private by design.** Sandboxed, no account, no analytics; a privacy manifest is included.
- English and Slovak.

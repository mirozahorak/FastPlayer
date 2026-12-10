# Changelog

All notable changes to FastPlayer are listed here. Versions follow
[Semantic Versioning](https://semver.org).

## 1.2.0 (2026-12-10)

Audio first: one player for the Mac, done well.

- **Now Playing and media keys.** The Play/Pause key, AirPods and Control Center control
  FastPlayer. Control Center shows the title, artist, album, duration, live state and artwork.
- **Better playback.** Pitch-preserving time stretching (spectral by default), a 0.5×–4×
  speed range with coarse and fine steps, and a gapless loop for local files.
- **Perceptual volume.** The slider now uses a cubic curve, so every step is audible.
- **Remembered settings.** Volume, mute and a default speed start every new window the same way.
- **Resume.** Long audio files reopen where you left off, with an 8-second “Resumed at … ·
  Start Over” control. Positions are capped at 200 files.
- **Pause other windows** when one starts playing.
- **Keyboard shortcuts in one place.** Help › Keyboard Shortcuts (⌘/) is generated from the
  same table as the menus. Skip intervals are configurable (5/10/15/30 s), and ←/→, ⇧←/⇧→,
  ⌘←/⌘→, ⌥←/⌥→, Home/End/0, J/L and K all work as listed.
- **Feedback.** A small HUD and VoiceOver announcements for volume, mute, speed, loop, skips
  and copied time. The remaining/total time reads as one accessibility element.
- **Failed files** return the window to its empty state instead of leaving dead controls.
- **Settings** now has General and Playback tabs, tinted with the player’s mint accent.
- **Audio-first copy.** The first-run welcome sheet is gone; its tips are in the empty state.
  The About window and README call FastPlayer an audio player that also plays video.
- **Video is demoted in Open With** (`LSHandlerRank` Alternate); audio types stay Default.
  No new video features.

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

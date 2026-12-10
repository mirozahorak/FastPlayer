#!/bin/zsh
# Runs FastPlayer's regression checks. No Xcode project or signing needed: the app's
# sources are compiled straight into two command-line test programs.
#
# Usage: Tests/run-regressions.sh [ONE_HOUR_AUDIO_FILE ONE_SECOND_WAV]
#
# Without arguments the fixtures are generated in a temporary folder. ffmpeg (optional,
# `brew install ffmpeg`) adds the HLS streaming and subtitle checks.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d /tmp/FastPlayer-regression.XXXXXX)
# The test binaries are not sandboxed: point their home at a temp folder so the waveform
# cache, defaults and recent-documents list never touch the real ~/Library or ~/Documents.
test_home="$work/home"
fixtures="$work/fixtures"
mkdir -p "$test_home" "$fixtures"
server_pid=""
cleanup() {
  [[ -n "$server_pid" ]] && kill "$server_pid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

# --- Fixtures ---------------------------------------------------------------
# A 3-second 440 Hz tone for the http streaming check.
python3 - "$fixtures/tone.wav" <<'PY'
import math, struct, sys, wave
rate = 22050
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate)
    w.writeframes(b"".join(struct.pack("<h", int(12000 * math.sin(2 * math.pi * 440 * i / rate))) for i in range(rate * 3)))
PY
if [[ $# -ge 2 ]]; then
  long_audio="$1"; short_wav="$2"
else
  # One hour of tone for the long-waveform check, as compressed AAC (about 15 MB).
  python3 - "$fixtures/silent1s.wav" "$fixtures/tone60s.wav" <<'PY'
import math, struct, sys, wave
for path, seconds, amp in ((sys.argv[1], 1, 0), (sys.argv[2], 60, 9000)):
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(22050)
        w.writeframes(b"".join(struct.pack("<h", int(amp * math.sin(2 * math.pi * 500 * i / 22050))) for i in range(22050 * seconds)))
PY
  # 60 copies of a one-minute tone make a one-hour file.
  for i in {1..60}; do print "file '$fixtures/tone60s.wav'"; done > "$fixtures/list.txt"
  if command -v ffmpeg >/dev/null; then
    ffmpeg -nostdin -v error -y -f concat -safe 0 -i "$fixtures/list.txt" -c:a aac -b:a 32k "$fixtures/tone1h.m4a"
  else
    python3 - "$fixtures/tone60s.wav" "$fixtures/tone1h.wav" <<'PY'
import sys, wave
with wave.open(sys.argv[1]) as src:
    params, frames = src.getparams(), src.readframes(src.getnframes())
with wave.open(sys.argv[2], "wb") as dst:
    dst.setparams(params)
    for _ in range(60): dst.writeframes(frames)
PY
    afconvert -f m4af -d aac -b 32000 "$fixtures/tone1h.wav" "$fixtures/tone1h.m4a"
    rm -f "$fixtures/tone1h.wav"
  fi
  long_audio="$fixtures/tone1h.m4a"; short_wav="$fixtures/silent1s.wav"
fi
if command -v ffmpeg >/dev/null; then
  F=(ffmpeg -nostdin -v error -y)
  mkdir -p "$fixtures/vod" "$fixtures/live"
  $F -f lavfi -i testsrc2=size=640x360:rate=30 -f lavfi -i sine=frequency=440 -t 8 \
    -c:v libx264 -pix_fmt yuv420p -c:a aac -f hls -hls_time 2 -hls_playlist_type vod "$fixtures/vod/index.m3u8"
  # No EXT-X-ENDLIST: players treat it as a live stream.
  $F -f lavfi -i testsrc2=size=640x360:rate=30 -f lavfi -i sine=frequency=440 -t 8 \
    -c:v libx264 -pix_fmt yuv420p -c:a aac -f hls -hls_time 2 -hls_flags omit_endlist "$fixtures/live/index.m3u8"
  mkdir -p "$fixtures/radio"
  # Audio-only live HLS, like an internet radio stream.
  $F -f lavfi -i sine=frequency=440 -t 8 -c:a aac -f hls -hls_time 2 -hls_flags omit_endlist "$fixtures/radio/index.m3u8"
  printf '1\n00:00:01,000 --> 00:00:05,000\nHello\n' > "$fixtures/en.srt"
  printf '1\n00:00:01,000 --> 00:00:05,000\nAhoj\n' > "$fixtures/sk.srt"
  $F -f lavfi -i testsrc2=size=640x360:rate=30 -f lavfi -i sine=frequency=440 -f lavfi -i sine=frequency=880 \
    -i "$fixtures/en.srt" -i "$fixtures/sk.srt" -t 6 -map 0 -map 1 -map 2 -map 3 -map 4 \
    -c:v libx264 -pix_fmt yuv420p -c:a aac -c:s mov_text \
    -metadata:s:a:0 language=eng -metadata:s:a:1 language=slk \
    -metadata:s:s:0 language=eng -metadata:s:s:1 language=slk "$fixtures/tracks_subs.mp4"
  # Two English audio tracks with the same label: only the track ID tells them apart.
  $F -f lavfi -i testsrc2=size=320x180:rate=30 -f lavfi -i sine=frequency=440 -f lavfi -i sine=frequency=880 \
    -t 6 -map 0 -map 1 -map 2 -c:v libx264 -pix_fmt yuv420p -c:a aac \
    -metadata:s:a:0 language=eng -metadata:s:a:1 language=eng "$fixtures/tracks_same_language.mp4"
fi

# --- Local http server for the streaming checks (127.0.0.1 only) --------------
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 Tests/serve-fixtures.py "$port" "$fixtures" >/dev/null 2>&1 &
server_pid=$!
for _ in {1..50}; do curl -s -o /dev/null "http://127.0.0.1:$port/" && break; sleep 0.1; done

# --- Build and run ------------------------------------------------------------
app_sources=(FastPlayer/AppState.swift FastPlayer/AppSettings.swift FastPlayer/MenuActions.swift
  FastPlayer/Shortcuts.swift FastPlayer/NowPlaying.swift FastPlayer/FileOpenSupport.swift
  FastPlayer/WaveformCacheManager.swift FastPlayer/WaveformGenerator.swift)
swift_flags=(-parse-as-library -default-isolation MainActor -target "$(uname -m)-apple-macos15.7")

swiftc $swift_flags $app_sources Tests/PlaybackRegression.swift -o "$work/PlaybackRegression"
swiftc $swift_flags $app_sources Tests/FeatureRegression.swift -o "$work/FeatureRegression"

CFFIXED_USER_HOME="$test_home" "$work/PlaybackRegression" "$long_audio" "$short_wav"
CFFIXED_USER_HOME="$test_home" "$work/FeatureRegression" "$fixtures" "http://127.0.0.1:$port/"
echo "ALL REGRESSIONS PASSED"

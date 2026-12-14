#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

command -v ffmpeg >/dev/null || { echo 'Install FFmpeg to regenerate the demo files.' >&2; exit 1; }

# Synthetic H.264 motion for local playback, fullscreen, and seek tests.
ffmpeg -nostdin -hide_banner -loglevel error -y \
  -f lavfi -i 'testsrc2=size=1280x720:rate=30:duration=8' \
  -c:v libx264 -preset fast -crf 22 -pix_fmt yuv420p -movflags +faststart Resources/silent-h264.mp4

# Flash and tone together every two seconds for a visible and audible playback check.
ffmpeg -nostdin -hide_banner -loglevel error -y \
  -f lavfi -i 'color=c=0x10251D:size=1280x720:rate=30:duration=8' \
  -f lavfi -i 'sine=frequency=880:sample_rate=48000:duration=8' \
  -vf "drawbox=x=464:y=184:w=352:h=352:color=0x3BD479:t=fill:enable='lt(mod(t,2),0.18)'" \
  -af "volume='if(lt(mod(t,2),0.18),0.5,0)':eval=frame" \
  -c:v libx264 -preset fast -crf 20 -pix_fmt yuv420p -c:a aac -movflags +faststart Resources/playback-demo.mp4

# Quiet sample tone with fades for the bundled audio-only entry point.
ffmpeg -nostdin -hide_banner -loglevel error -y \
  -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=22.126' \
  -af 'volume=0.3,afade=t=in:d=0.4,afade=t=out:st=21:d=1.126' \
  -c:a aac -b:a 96k -movflags +faststart Resources/audio-test-tone.m4a

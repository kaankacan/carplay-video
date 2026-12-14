#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/models
export MACOSX_DEPLOYMENT_TARGET=14.0

run_model() {
  local name="$1"
  shift
  xcrun --sdk macosx swiftc "$@" -o "build/models/$name"
  "build/models/$name"
}

run_model media -D TEST_MEDIA_LIBRARY Shared/Import/Input.swift App/Library/MediaLibrary.swift Tests/MediaInputTests.swift
run_model playlist Shared/Playback/MediaLink.swift Shared/IPTV/IPTVPlaylist.swift Tests/IPTVModelTests.swift
run_model cast Shared/ScreenCast/CastSessionState.swift Tests/ScreenCastStateChecks.swift
run_model search App/CarPlay/Browser/CarYouTubeSearch.swift Tests/CarYouTubeSearchTests.swift

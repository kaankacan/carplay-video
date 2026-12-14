#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

export APP_BUNDLE_ID="${APP_BUNDLE_ID:-org.carplayvideo.demo}"
export DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"
export CARPLAYVIDEO_BUILD_NUMBER="${CARPLAYVIDEO_BUILD_NUMBER:-${PROJECT_BUILD_NUMBER:-1}}"
export YOUTUBE_DATA_API_KEY="${YOUTUBE_DATA_API_KEY:-}"
export CARPLAYVIDEO_LIVE_YOUTUBE_WEB_TEST="${CARPLAYVIDEO_LIVE_YOUTUBE_WEB_TEST:-0}"

if ! [[ "$APP_BUNDLE_ID" =~ ^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$ ]]; then
  echo 'APP_BUNDLE_ID must be a reverse-DNS bundle identifier.' >&2
  exit 1
fi
if ! [[ "$CARPLAYVIDEO_BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]]; then
  echo 'CARPLAYVIDEO_BUILD_NUMBER must be a positive integer.' >&2
  exit 1
fi
if ! [[ "$YOUTUBE_DATA_API_KEY" =~ ^[a-zA-Z0-9_-]*$ ]]; then
  echo 'YOUTUBE_DATA_API_KEY contains unexpected characters.' >&2
  exit 1
fi
case "${1:-}" in
  "") spec=project.yml ;;
  --simulator-tests)
    case "${2:-video}" in
      video) spec=project-simulator.yml ;;
      audio) spec=project-simulator-audio.yml ;;
      browser) spec=project-simulator-browser.yml ;;
      *) echo 'Unknown simulator CarPlay category (expected video, audio or browser).' >&2; exit 1 ;;
    esac ;;
  --carplay) spec=project-carplay.yml ;;
  --carplay-audio) spec=project-carplay-audio.yml ;;
  --carplay-audio-video) spec=project-carplay-audio-video.yml ;;
  --carplay-browser) spec=project-carplay-browser.yml ;;
  *) echo 'Usage: generate-project.sh [--simulator-tests [video|audio|browser]|--carplay|--carplay-audio|--carplay-audio-video|--carplay-browser]' >&2; exit 1 ;;
esac
if [[ "$spec" == *browser.yml ]]; then
  python3 - <<'PY'
from pathlib import Path
import plistlib

info = plistlib.loads(Path('Config/App-Info.plist').read_bytes())
scenes = info['UIApplicationSceneManifest']['UISceneConfigurations']
scenes.pop('CPTemplateApplicationSceneSessionRoleApplication', None)
scenes['UIWindowSceneSessionRoleCarPlay'] = [{
    'UISceneConfigurationName': 'CarPlay Browser',
    'UISceneClassName': 'UIWindowScene',
    'UISceneDelegateClassName': '$(PRODUCT_MODULE_NAME).CarWindowSceneDelegate',
}]
target = Path('build/Config/App-Window-Info.plist')
target.parent.mkdir(parents=True, exist_ok=True)
target.write_bytes(plistlib.dumps(info))
PY
fi
xcodegen generate --spec "$spec"

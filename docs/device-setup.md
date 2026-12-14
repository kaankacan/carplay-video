# Device setup

[Back to the project](../README.md)

## Choose a target

Re-run the generator from the repository root to change the active configuration. It overwrites the generated Xcode project. Keep changes to targets and build settings in the YAML files.

| Generator arguments | Use |
| --- | --- |
| No arguments | iPhone app and a debug dashboard preview. Start here. |
| `--simulator-tests browser` | Hosted dashboard and iPhone test targets. |
| `--carplay-audio` | Audio template scene. |
| `--carplay` | Video template scene. |
| `--carplay-audio-video` | Audio template scene with audio and video capabilities. |
| `--carplay-browser` | Experimental dashboard window configuration. |

The `CarDisplay` scheme runs the dashboard in a normal iPhone scene using the debug argument `-test-window-browser`. It is useful for layout, keyboard and navigation work. It cannot validate a vehicle display, a head unit's audio routing or Apple's delivery of a CarPlay scene.

## Sign your own build

1. Choose your own reverse-DNS bundle ID. The app uses it directly and the share extension adds `.share`.
2. Set `APP_BUNDLE_ID` and `DEVELOPMENT_TEAM` in your local shell before generating the project. Use the same team for both targets.
3. Check the app and extension share the Keychain group ending in `.inbox`. This enables the share sheet to deliver links to the app.
4. For vehicle testing, check [Apple’s CarPlay setup guide](https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development) and use only capabilities granted to your own team and provisioning profiles. Selecting a project configuration does not grant entitlements.

Display and video support vary by device, OS and vehicle. A visible icon alone does not confirm a display scene was provided. Use the audio-only option while driving. Do interactive testing with the vehicle safely stationary.

## Check the physical setup

- Launch on iPhone first, then connect the compatible display. Confirm the expected interface appears.
- Try a bundled local clip before testing a network stream. Check audio, video, returning to the browser and reconnecting the display.
- On a supported iPhone running iOS 27 or later, start screen sharing and confirm the system prompt. Test portrait and both landscape orientations. Stop sharing and confirm the display clears.
- For troubleshooting, check **Settings → Playback diagnostics** in the app. Remove personal details before sharing any diagnostics.

The sample includes no signing credentials. Review the [privacy notes](../SECURITY.md) before using non-test inputs.

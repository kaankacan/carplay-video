![CarPlay Video. A Swift media player with a browser, IPTV and screen sharing.](docs/media/cover.svg)

# CarPlay Video

Build an iPhone media player, try its dashboard in Simulator, or reuse the playlist parser in your own Swift app. The project includes a WebKit browser, a channel library, playback with AVPlayer and VLCKit, and screen sharing.

**[Run the app](#run-the-app)** · **[Use the Swift package](#use-the-swift-package)** · **[Architecture](docs/architecture.md)** · **[Contribute](CONTRIBUTING.md)** · [Türkçe](docs/README.tr.md)

> **Just want an app on your iPhone?** [CarFlick is available on the App Store](https://apps.apple.com/app/id6846163306). It’s a separately maintained product with its own features and pricing.

## Run the app

Use a Mac with Xcode 27, an iOS 27 Simulator runtime, and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The first build fetches the pinned Swift dependencies. No API key is required for the browser or playlist library.

```sh
git clone https://github.com/kaankacan/carplay-video.git
cd carplay-video
bash scripts/generate-project.sh
open CarPlayVideo.xcodeproj
```

Choose an iPhone simulator, select a scheme, and press **⌘R**.

| Scheme | Try this first |
| --- | --- |
| **CarPlayVideo** | Open **TV / IPTV**, import an M3U file, then search for a channel and mark it as a favorite. |
| **CarDisplay** | Rotate the simulator to landscape. Open the dashboard browser, type a web address on the on-screen keyboard, and try the fullscreen controls. |

`CarDisplay` runs the dashboard controller inside the iPhone app. This lets you work on the UI without a car. Real CarPlay sessions require appropriate Apple capabilities, signing and compatible hardware. See [device setup](docs/device-setup.md) for the differences.

## What you can build

| Feature | How it works | Start here |
| --- | --- | --- |
| Browser | WebKit tabs, favorites, site search and video controls | [Browser session](App/Browser/BrowserSession.swift) |
| Channels | M3U imports from a file or URL, grouped results, favorites and fullscreen dashboard playback | [Playlist store](App/IPTV/IPTVStore.swift) |
| Playback | AVPlayer and VLCKit handle native streams. Web video stays in WebKit. | [Playback engine](App/Playback/StreamPlaybackEngine.swift) |
| Screen sharing | The iPhone requests system consent. The receiver adapts to frame orientation. | [Capture session](App/ScreenCast/ScreenCastSession.swift) |
| Dashboard | A compact browser, keyboard, channel grid and audio controls | [Dashboard controller](App/CarPlay/Browser/CarWindowBrowserController.swift) |

The interface includes English, Turkish, German, French, Italian, Spanish and Brazilian Portuguese. Use media you have permission to access. The app ships with synthetic test clips and no channel subscriptions.

### Watch a channel in the dashboard preview

Open **TV / IPTV** in **CarDisplay** and select a video channel. The picture stretches to fill the available space without cropping. Tap the picture to show the controls and use the diagonal arrows to restore the original aspect ratio. The small back arrow in the top right stays visible and returns you to the channel list.

## Use the Swift package

[CarVideoCore](Package.swift) runs on **iOS 17+** and **macOS 14+**. The package has no third-party dependencies. In Xcode, add this repository as a local package and select the `CarVideoCore` product.

This example resolves a relative channel address without connecting to a provider.

```swift
import CarVideoCore

let source = try MediaLink.playlistURL("https://media.example/tv/list.m3u")
let document = try IPTVPlaylistParser.parse("""
#EXTM3U
#EXTINF:-1 group-title="Travel",Alpine Road
streams/alpine.m3u8
""", source: source)

if case let .channels(channels) = document {
    print(channels.map(\.name))  // ["Alpine Road"]
}
```

For large files, use `IPTVPlaylistParser.parse(file:source:)` off the main thread. It reads 64 KiB at a time. Parsed channels still occupy memory. A single HLS stream returns `.hls` instead of a channel list.

## Test locally

```sh
swift test
python3 -B -m unittest discover -s Tests -p 'test_*.py'
node --test Tests/browser-audio.test.cjs Tests/car-video-focus.test.cjs
```

[Testing instructions](CONTRIBUTING.md#test-the-dashboard) cover the hosted browser, IPTV stress cases, screen rotation and audio handoff. [Security and privacy](SECURITY.md) explains how to keep credentials and private playlist URLs out of changes.

## License

The project's source is offered under the [Mozilla Public License 2.0](LICENSE). Dependencies retain their own [licenses and notices](THIRD_PARTY_NOTICES.md). CarPlay is a trademark of Apple Inc. This independent project is not affiliated with Apple.

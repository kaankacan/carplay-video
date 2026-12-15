# Architecture

[Back to the project](../README.md)

## Where the code runs

| Boundary | Ownership |
| --- | --- |
| [Shared](../Shared) | Parsing, channel identity, link validation and cast state. Swift Package Manager exposes these as `CarVideoCore`. |
| [App/Application](../App/Application) | The iPhone scene, navigation state, settings, home screen and favorites. |
| [App/CarPlay](../App/CarPlay) | Display scenes, dashboard navigation and the on-screen keyboard. |
| [Share](../Share) | Validates a URL or text from the system share sheet and places it in the shared inbox. |
| [Config](../Config) | Entitlements, app and extension property lists. The scene registration is chosen at project generation. |

The app and extension compile the same files from `Shared/` directly. The package target compiles the portable API from that directory. The iOS Keychain inbox is excluded from the package. When changing a type, run both package and app tests. Avoid linking the standalone package into a target that already compiles the shared files.

## Follow an import

1. [IPTVStore](../App/IPTV/IPTVStore.swift) opens a security-scoped file or downloads a provider response to a temporary file. Redirect and HTTP errors are handled before parsing.
2. [IPTVPlaylistParser](../Shared/IPTV/IPTVPlaylist.swift) carries unfinished lines across reads, resolves relative links, distinguishes HLS from M3U catalogs and drops duplicate URLs.
3. [IPTVCatalogArchive](../App/IPTV/IPTVCatalogArchive.swift) writes metadata and batches of 256 channels to a temporary archive. The completed archive replaces the previous file. It can also read the earlier single JSON snapshot.
4. The store publishes the updated catalog. The [phone](../App/IPTV/IPTVPhoneView.swift) and [dashboard](../App/IPTV/IPTVLibraryViewController.swift) share the store. Recent IDs and favorites are saved separately.

The importer has no fixed total file-size or channel-count cutoff. Memory and free disk still matter. A single malformed line is limited to 16 KiB. The web loader times out after 20 seconds of inactivity or 15 minutes total so a live stream cannot download forever.

## Follow a video

A browser page owns its WebKit playback. The dashboard controller delegates focus and audio handoff to [CarBrowserMedia](../App/CarPlay/Browser/CarBrowserMedia.swift). Direct links and channels go through the [stream engine](../App/Playback/StreamPlaybackEngine.swift). Keep a single active playback owner during a transition. Test the path from a failed channel to a web video as well as the reverse path.

The [stream controller](../App/Playback/StreamPlayerViewController.swift) starts dashboard video channels in fill mode. The engine applies the selected aspect ratio to AVPlayer and VLCKit, including when VLC creates its video output after audio starts. The browser and channel player share a [back button](../App/Playback/CarVideoBackButton.swift) with a 24-point icon and a 44-point tap target. The browser restores the page. The channel player closes the stream and reveals the existing library.

## Follow a shared screen

The phone starts capture after the system consent flow. [ScreenCastSession](../App/ScreenCast/ScreenCastSession.swift) owns the capture and session lifetime. [CastPresentation](../Shared/ScreenCast/CastSessionState.swift) decides orientation and sizing from frames and user overrides. The [car view](../App/ScreenCast/ScreenCastViewController.swift) displays the result. Test delayed frames from a previous session and both landscape orientations.

## Change a feature

- **New shortcut** — start in [BrowserShortcuts](../App/Browser/BrowserShortcuts.swift) and [CarShortcutArtwork](../App/Browser/CarShortcutArtwork.swift).
- **Keyboard layout** — update [CarBrowserKeyboard](../App/CarPlay/Browser/CarBrowserKeyboard.swift) and the [keyboard tests](../CarPlayTests/CarBrowserKeyboardTests.swift).
- **New media format** — update [MediaLink](../Shared/Playback/MediaLink.swift), then test playback and cancellation in the native and fallback engines.
- **New language** — add matching localizations in `Resources/`, including the system capture explanation, and update the [phone navigation tests](../UITests/PhoneNavigationTests.swift).

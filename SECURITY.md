# Privacy and security

## What stays on the device

The library, playlist archive, channel history and local favorites are stored on the device. Shared links travel through a Keychain access group belonging to the app and its share extension. The standalone Swift package performs no network requests and uses no app account.

## What leaves the device

Opening a website contacts its operator. WebKit can persist cookies. A playlist import connects to the provider and can include redirects. Channel logos are requested from addresses supplied in playlists. Media playback also contacts the selected source. The app supports legacy HTTP media, so use HTTPS whenever possible and import only trusted lists.

The optional `YOUTUBE_DATA_API_KEY` is empty by default. If you supply a key at generation time, it can appear in the generated project and built app. Restrict it to your application and required APIs. Never embed a server credential or share a configured build as a source example.

Screen sharing requires explicit system approval. Start with a clean display and silence private notifications. Stop sharing when finished.

## Sending a report

Use a minimal reproduction with a reserved domain such as `media.example`. Replace the entire stream URL, including paths, query strings and headers. Crop account details, device IDs and notifications out of captures. Do not attach raw crash logs or private playlists to public issues.

For a security problem, use the repository's private vulnerability reporting channel if available. Otherwise ask the maintainer for a private contact without posting the underlying details. If a credential has been published, revoke it at the provider before cleaning Git history.

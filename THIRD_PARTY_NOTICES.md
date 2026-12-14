# Third-party software

Xcode resolves the iOS app’s dependencies from [project.yml](project.yml). Their terms remain in effect independently of the project's [source license](LICENSE).

| Component | Version | Source | Notice in the app |
| --- | --- | --- | --- |
| SwiftSoup | 2.14.5 | [scinfu/SwiftSoup](https://github.com/scinfu/SwiftSoup/tree/2.14.5) | [MIT and jsoup attribution](Resources/CarPlayVideo-License-SwiftSoup.txt) |
| VLCKit | 4.0.0-a27 | [videolan/vlckit](https://github.com/videolan/vlckit/tree/4.0.0-a27) | [LGPL 2.1 or later](Resources/CarPlayVideo-License-VLCKit.txt) |
| libVLC components | As bundled by VLCKit | [Build script](https://github.com/videolan/vlckit/blob/4.0.0-a27/compileAndBuildVLCKit.sh) and [patches](https://github.com/videolan/vlckit/tree/4.0.0-a27/libvlc/patches) | [Component notices](Resources/CarPlayVideo-License-libVLC.txt) |

If you distribute a binary, review the exact linked components, their licenses and any source or relinking obligations for that build. This repository includes source and sample media, with no prebuilt player frameworks.

[Sample media](scripts/generate-sample-media.sh) uses synthetic video patterns and diagnostic tones. [The icon](docs/media/icon.svg) and [README illustration](docs/media/cover.svg) are project artwork. Names of third-party products belong to their respective owners.

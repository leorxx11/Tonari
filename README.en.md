<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Tonari icon">
</p>

<h1 align="center">Tonari</h1>

<p align="center">
  An ASMR / doujin voice player for iOS that organizes your collection by DLsite work (RJ code).
</p>

<p align="center">
  <a href="https://github.com/leorxx11/Tonari/releases/latest"><img src="https://img.shields.io/github/v/release/leorxx11/Tonari" alt="Release"></a>
  <img src="https://img.shields.io/badge/iOS-26.1%2B-black" alt="iOS 26.1+">
  <img src="https://img.shields.io/badge/Swift-6-F05138" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · English
</p>

<p align="center">
  <img src="docs/screenshots/overview.png" alt="Home, works, work page and player with subtitles">
</p>

<p align="center"><sub>Home · Works · Work page · Player with subtitles. The works, covers and voice actors shown are fictional demo data.</sub></p>

The app's interface is in Chinese.

## Features

- **Organized by work**: import folders whose names contain an RJ code; Tonari finds each work and, through a Tonari server you deploy yourself, pulls the cover, voice actors, circle, tags and description from DLsite. Without a server, works still import and play, just without those details.
- **FANZA works**: import folders as FANZA works and Tonari reads their product codes (e.g. SSIS-001); through the Tonari server it matches each to FANZA's digital edition and pulls the jacket, sample images, actresses, maker and ratings. Their page follows FANZA's mobile layout, with the preview movie and live reviews, and a code shared by several works can be matched again by hand. The library keeps a wall for DLsite and one for FANZA, plus an actress index; Discover switches to FANZA for daily, weekly and monthly rankings, new releases, sales and an actress's works, with a local wishlist shared with DLsite.
- **Local and cloud**: local folders, 115 cloud drive (QR-code login), Baidu Netdisk and WebDAV servers. Remote works stream directly, and 115 works can be downloaded for offline listening.
- **Playback modeled on Apple Music**: background audio, lock-screen controls and AirPlay, with recently played works in the lock screen's playback suggestions when headphones connect; a sleep timer by time or by track count that fades out at the end; playback speed, four play modes, and per-work resume.
- **Subtitles**: srt / lrc / vtt / ass files are matched automatically and scroll like lyrics; Picture-in-Picture subtitles keep the current line visible over other apps.
- **Video**: decoded by mdk-sdk, so MKV, HEVC and 10-bit files play; live recordings on 115 whose data is split into many small pieces go to the system player instead. A 115 video that won't play can switch to 115's transcode, with its place in the queue and VIP speed-up.
- **DLsite online**: browse rankings, new releases and sales, open live work pages with chobit previews, and save works to the local wishlist, all through the Tonari server.
- **One search**: a single field finds works in your library, on DLsite and on FANZA, by RJ code and product code too.
- **Translation**: plug in any OpenAI-compatible service to translate titles, descriptions and track names into Chinese.
- **More**: favorite groups, playback stats, Shortcuts and Siri, background blur, full backup and restore.

The full spec (in Chinese) is in [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md).

## Install

Tonari is not on the App Store and needs iOS 26.1 or later. Two ways to install it:

- Download the unsigned ipa from [Releases](https://github.com/leorxx11/Tonari/releases/latest) and sign it with a sideloading tool (for example Sideloadly or AltStore / SideStore) or your own certificate.
- Or follow Build below and run it from Xcode on your own iPhone.

A free Apple ID's signature lasts 7 days; when it expires, re-sign with the same Apple ID and install over it, and your data stays. A different certificate or Bundle ID makes a different app, see the [usage guide](docs/USAGE.en.md#backups-and-re-signing).

## Build

Development and CI use Xcode 27. Swift package dependencies (GRDB, SwiftSoup, mdk-sdk) download the first time the project opens.

```bash
git clone https://github.com/leorxx11/Tonari.git
open Tonari/ios/Tonari.xcodeproj
```

In Xcode, select the Tonari target → Signing & Capabilities, switch Team to your own, change the Bundle Identifier to one of yours (for example `com.example.tonari`), then run on your device.

Baidu Netdisk needs keys of a Baidu Netdisk open platform app: create one on the [Baidu Netdisk open platform](https://pan.baidu.com/union) and put its AppKey and SecretKey in `shared/Config/Secrets.xcconfig` (ignored by git):

```
BAIDU_APP_KEY = your AppKey
BAIDU_SECRET_KEY = your SecretKey
```

The app builds without them; signing in to Baidu Netdisk then reports that the keys are missing.

Tests and an unsigned Release build from the command line:

```bash
cd shared/TonariCore && swift test
```

```bash
cd ios && xcodebuild -project Tonari.xcodeproj -scheme Tonari -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

## Usage

Which folder to import, how subtitles are matched, and what to know about backups and re-signing: see the [usage guide](docs/USAGE.en.md).

## Project layout

| Path | Contents |
|---|---|
| `ios/Tonari/` | The app (SwiftUI) |
| `shared/App/` | Playback, import and metadata state shared by iOS and Mac |
| `mac/` | Native Mac app (in development) |
| `shared/TonariCore/` | Logic-only Swift package: database, import, DLsite, FANZA, 115, Baidu Netdisk, WebDAV, subtitles, translation, backup; `swift test` runs on macOS |
| `shared/Packages/MDK/` | mdk-sdk binary and its Swift wrapper |
| `server/` | Go server that looks up and parses DLsite and FANZA, see the [server design](docs/SERVER.md) (in Chinese) |
| `docs/` | [Usage guide](docs/USAGE.en.md); [spec](docs/REQUIREMENTS.md), [plan and implementation notes](docs/PLAN.md), [server design](docs/SERVER.md), [UI mockups](docs/design/) (in Chinese) |
| `AGENTS.md` | Working agreement for AI coding agents |

The original Flutter version is archived on the [`flutter`](https://github.com/leorxx11/Tonari/tree/flutter) branch and no longer maintained.

## Third-party components

| Component | Used for | License |
|---|---|---|
| [GRDB.swift](https://github.com/groue/GRDB.swift) | SQLite database | MIT |
| [SwiftSoup](https://github.com/scinfu/SwiftSoup) | HTML parsing | MIT |
| [mdk-sdk](https://github.com/wang-bin/mdk-sdk) | Video playback | Proprietary; open-source projects can request a free key from the author, see its README |

## Disclaimer

Tonari is an unofficial third-party client with no affiliation with DLsite, FANZA (DMM), 115, Baidu or their operators. The 115 and Baidu Netdisk icons in the app are trademarks of their owners and are not covered by this project's MIT license. The app neither provides nor hosts any content; buy works on DLsite or FANZA.

## Links

- [LINUX DO](https://linux.do/): the community where Tonari is shared

## License

[MIT](LICENSE)

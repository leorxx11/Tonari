# Tonari Privacy Policy

[简体中文](PRIVACY.md) · English

Last updated: 2026-12-25

Tonari is an open-source ASMR / doujin audio player for iOS, maintained by an individual developer. Tonari has no account system and uses no third-party analytics, advertising or crash-reporting services. The Tonari server used to look up DLsite and FANZA is one you enter in Settings yourself; the app has no server address built in and connects to none unless you enter one.

## Where your data lives

Your library, play history, favorites, settings and cover images are stored only in Tonari's sandbox on your iPhone. Sign-in credentials for each service (cookies, passwords, access tokens) are stored in the iOS Keychain.

## Services the app connects to

Only when you use the related feature, and directly from your device:

- **DLsite image servers / chobit**: covers and sample images of DLsite works are downloaded, and previews played, from them.
- **The Tonari server you enter**: when you import or view works, their RJ numbers or product codes (found in work folder names, which may be on a cloud drive) and FANZA content IDs are sent to fetch work information, reviews, and preview and sample links; browsing rankings, new releases and sales in Discover, opening the works of a voice actor, circle, tag, series or actress, or searching, sends the matching names or IDs and the words you search for. Requests carry the token you entered. The Tonari server only caches lookups in memory and logs the ID involved when a site request fails; whoever runs the server holds its logs and access records.
- **FANZA (DMM) image and sample servers**: covers, sample images and actress photos of FANZA works are downloaded, and samples played, from them.
- **115, WebDAV servers, Baidu Netdisk**: browsing, playing and downloading the files you keep there.
- **A translation service you configure yourself** (OpenAI-compatible API): when translation is on, work titles, descriptions and track names (which may come from cloud file names) are sent for translation.

How each service handles your data is governed by its own privacy policy.

## Backups

Backups are exported to a location you choose and include the Keychain credentials in plain text. Keep backup files somewhere safe.

## Diagnostics and system features

- The diagnostic log is off until you turn it on; crash reports are collected through iOS MetricKit. Both stay on the device and leave it only when you export them.
- Recently played works are provided to iOS for lock-screen playback suggestions, handled by the system.

## Contact and changes

Please open a [GitHub issue](https://github.com/leorxx11/Tonari/issues) with questions. Changes to this policy are made on this page, with the date above updated.

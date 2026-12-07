# Usage

[简体中文](USAGE.md) · English

The app's interface is in Chinese; labels are quoted as they appear in the app, with English in parentheses.

## Which folder to import

Tap ＋ in the 资料库 (Library) tab, then 从「文件」导入 (Import from Files), and choose what to pick in the Files app: DLsite 作品 (DLsite works) takes a folder and finds works by RJ number, FANZA 作品 (FANZA works) takes a folder and finds them by product code (see FANZA works below), and 视频 (Videos) takes video files for the video library. Later rescans of the folder use the kind chosen most recently.

A DLsite work's folder name needs `RJ` plus 6–8 digits anywhere in it, in any letter case, for example `RJ01234567 Title` or `[Circle] RJ01234567`.

**One work**: pick the work's own folder.

```text
RJ01234567 Title/  ← pick this to import one work
```

**Many works**: pick a folder holding works; each RJ folder one level down is a work.

```text
ASMR/  ← pick this to import 3 works
├── RJ01234567 Title/
├── RJ01234568 Title/
└── [Circle] RJ01234569/
```

**Many works, grouped one level deeper**: works may sit two levels below the picked folder, but no deeper. Works and group folders can be mixed at the same level.

```text
ASMR/  ← pick this to import 3 works
├── Ear cleaning/
│   ├── RJ01234567 Title/
│   └── RJ01234568 Title/
└── Sleep/
    └── RJ01234569 Title/
```

Folders on 115, Google Drive, Baidu Netdisk and WebDAV follow the same rules: in the 浏览 (Browse) tab, long-press a folder and choose 按 DLsite 作品导入 (Import as DLsite works) or 按 FANZA 作品导入 (Import as FANZA works); a folder whose name carries a number lists its kind first. Or open the folder and tap 导入此文件夹 (Import This Folder) at the top right, where each item shows in brackets how many matching folders this level holds. Long-press a single video to add it to the video library (加入视频库). Works already in the library are skipped, so after adding new works to a folder you can either import it again or open 设置 → 媒体库 → 媒体来源 (Settings → Library → Media Sources) and long-press a source for 检查新增 (Check for New Works), or tap 全部检查 (Check All), which also lets you review and optionally remove works that disappeared from the source. If you batch-renamed or modified files inside existing work folders, long-press that source and choose 重扫全部作品文件 (Rescan All Work Files) (pausable and resumable; renamed 115/Drive/Baidu audio tracks keep their playback progress and subtitle offset). You can also rescan a single work from its folder's long-press menu or its detail page's ⋯ → 重新扫描此作品.

To sign out of 115, Google Drive or Baidu Netdisk, swipe left on it or long-press it in the 浏览 (Browse) tab and tap 退出登录 (Sign Out), or sign out from its page under 设置 → 网盘 (Settings → Cloud Drives).

## The server

Work details (title, cover, voice actors or actresses, rating, previews and so on) and the 发现 (Discover) tab are looked up on DLsite and FANZA by a Tonari server. Enter its address and token under 设置 → 服务器 (Settings → Server) and tap 保存 (Save). You deploy the server yourself, as described below.

- Without one, DLsite works still import and play, just without details; they are filled in once you save a server. FANZA works need the server before they can be imported.
- The app sends the server only work IDs, product codes, actress IDs, voice actor and circle names, and search words; your local and cloud files never pass through it. Images and previews are downloaded by the phone directly.

## FANZA works

A FANZA work's folder name needs a product code: 2–6 letters, a hyphen and 3–5 digits, optionally with up to 3 digits before the letters, in any letter case, for example `SSIS-001`, `ssis-001 Title`, `hhd800.com@SSIS-001`, `3DSVR-0001` or `300MIUM-001`. The hyphen is required, and no letter or digit may touch either end of the code: `SSIS001` and `SSIS-001C` are not found, `SSIS-001-C` and `SSIS-001_ch` are. Single works, many works and grouped works follow the same rules as DLsite.

- After import, each product code is matched to its FANZA digital release. A release whose code is exactly the product code comes first; when there is none, a suffixed edition is used (such as `START-023-V`, a bonus-footage edition), and the work page says so. When a code matches several (for example the same code reused in different years), the latest release is used; if it picks the wrong one, choose ⋯ → 重新匹配 (Rematch) on the work page and pick from everything the search found. A suffix after the code in a folder name (such as `-V` or `-C`) does not get in the way. A code with no digital release on FANZA is reported, and the work still plays.
- 预览 (Preview), beside the play button on the work page, plays straight from FANZA, which serves previews to Japanese IP addresses only. The phone needs a Japanese exit; otherwise the app says the preview needs a Japanese network.
- FANZA works can't be downloaded to the device (下载到本机) yet.
- Switch the top of the 发现 (Discover) tab to FANZA for its rankings, new releases and sales; FANZA and DLsite are searched from the 搜索 (Search) tab.

## Deploying your own server

The server lives in the repository's `server/` folder. It builds into a single binary. FANZA serves Japanese addresses only, so a machine with a Japanese IP works best; if yours is elsewhere, or a site blocks its address, add the environment variable `HTTPS_PROXY=http://127.0.0.1:7890` (with your own proxy; `socks5://` works too) and the server reaches the sites through it.

1. Build it on any machine with Go, setting `GOARCH` to the server's architecture:

   ```bash
   cd server && CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -o tonari-server ./cmd/tonari-server
   ```

2. Run it on the server with two environment variables: `TONARI_TOKEN`, a random string you generate (for example with `openssl rand -hex 32`) and also enter in the app; and `TONARI_LISTEN`, the address to listen on, such as `127.0.0.1:8080`, or a unix socket path when it starts with `/`.

   ```bash
   TONARI_TOKEN=<token> TONARI_LISTEN=127.0.0.1:8080 ./tonari-server
   ```

   To keep it running, write a systemd service modeled on `server/deploy/tonari-server.service`, with the variables in its `EnvironmentFile`.

3. Put an HTTPS reverse proxy in front of it (with Caddy: `<domain> { reverse_proxy 127.0.0.1:8080 }`). The app also takes an `http://` address, but then the token travels in plain text.
4. Open `https://<domain>/v1/health` in a browser; `{"status":"ok"}` means it works. Then enter `https://<domain>` and the token in the app.

## Signing in to Google Drive

Tap Google 云端硬盘 (Google Drive) in the 浏览 (Browse) tab, or 登录 Google (Sign In to Google) under 设置 → 网盘 → Google 云端硬盘 (Settings → Cloud Drives → Google Drive), then sign in and allow access on the Google page that opens. Tonari asks for read-only access and never changes or uploads anything.

- The sign-in page warns that Google hasn't verified this app: tap Advanced, then Go to Tonari (unsafe). Reading a whole Drive requires a paid security review by Google, which this personal project has not gone through.
- From mainland China you need a proxy; otherwise the app reports that it cannot reach Google.
- To browse and import a folder someone shared with you, add a shortcut to it in My Drive.

## Signing in to Baidu Netdisk

Tap 百度网盘 (Baidu Netdisk) in the 浏览 (Browse) tab, or 登录百度网盘 (Sign In to Baidu Netdisk) under 设置 → 网盘 → 百度网盘 (Settings → Cloud Drives → Baidu Netdisk). The page shows an authorization code and a QR code:

- Tap 在本机授权 (Authorize on This Device), sign in on the Baidu page that opens and approve access;
- or scan the QR code with another device and approve on the page it opens.

Tonari finishes signing in once you approve. The code is valid for 5 minutes; when it expires, tap 刷新授权码 (Refresh Code). Tonari only reads files and never changes or uploads anything. Streaming and download speeds depend on the limits Baidu sets for your membership level. Signing out of Baidu Netdisk also clears the Baidu account sign-in on the approval page, so you can sign in with another account next time.

## Inside a work and subtitles

Anything goes inside a work's folder: every audio, video, image, subtitle, text and PDF file is found recursively. Subtitles are matched to audio like this:

```text
RJ01234567 Title/
├── WAV/
│   ├── 01 Intro.wav
│   ├── 01 Intro.wav.vtt  ← matched: the audio file name plus a subtitle extension (DLsite style)
│   ├── 02 Main.wav
│   └── 02 Main.srt  ← matched: same name as the audio, different extension
├── MP3/  ← with several track folders, the work page opens the main one; switch any time
│   └── …
└── Subtitles/
    └── 01 Intro.vtt  ← not matched: not in the same folder as the audio
```

- A subtitle must sit in the **same folder** as its audio, with a matching name. srt / lrc / vtt / ass / ssa are supported; UTF-8, UTF-16, Shift-JIS and GB18030 text are detected automatically.
- When a track has both an srt / vtt / lrc and an ass / ssa, the former wins.
- Unmatched subtitles can still be opened from 全部文件 (All Files) on the work page. After fixing a name or location, choose ⋯ → 重新扫描此作品 (Rescan This Work) on the work page to match them again.

## Backups and re-signing

- A backup folder holds credentials in plain text (115 cookie, Google and Baidu sign-in tokens, WebDAV passwords, LLM API keys, the server token). Keep it private.
- A new signing certificate or Bundle ID makes a different app, and data does not carry over: export a backup from the old app and restore it in the new one. After restoring, import each local folder again to re-grant access.

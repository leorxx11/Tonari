<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Tonari 图标">
</p>

<h1 align="center">Tonari</h1>

<p align="center">
  iOS 上的 ASMR / 同人音声播放器，按 DLsite 作品（RJ 编号）整理你的收藏。
</p>

<p align="center">
  <a href="https://github.com/leorxx11/Tonari/actions/workflows/ci.yml"><img src="https://github.com/leorxx11/Tonari/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/leorxx11/Tonari/releases/latest"><img src="https://img.shields.io/github/v/release/leorxx11/Tonari" alt="Release"></a>
  <img src="https://img.shields.io/badge/iOS-26.1%2B-black" alt="iOS 26.1+">
  <img src="https://img.shields.io/badge/Swift-6-F05138" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT"></a>
</p>

<p align="center">
  简体中文 · <a href="README.en.md">English</a>
</p>

<p align="center">
  <img src="docs/screenshots/overview.png" alt="主页、作品墙、作品详情、字幕播放">
</p>

<p align="center"><sub>主页 · 作品墙 · 作品详情 · 字幕播放。截图中的作品、封面与声优均为虚构的演示数据。</sub></p>

## 功能

- **以作品为单位**：导入含 RJ 编号的文件夹，自动识别作品；经自己部署的 Tonari 服务器从 DLsite 抓取封面、声优、社团、标签和简介。没有服务器也能导入和播放，只是没有这些资料。
- **FANZA 番号作品**：文件夹按 FANZA 类型导入，认番号（如 SSIS-001）；经 Tonari 服务器匹配 FANZA 数字版，抓取封套、样图、女优、片商、评分，作品页照 FANZA 手机版排布，能看预览和在线评价，同一番号对应多部时可以重新匹配。资料库里 DLsite 与 FANZA 各有一面作品墙，另有女优分类；发现页可切到 FANZA，看日 / 周 / 月排行、新作、特价和女优作品，加入心愿单。
- **本地与云端**：本地文件夹、115 网盘（扫码登录）、Google 云端硬盘、百度网盘、WebDAV 服务器；远程作品直连流播，115 作品还能下载到本机离线听。
- **播放体验对标 Apple Music**：后台播放、锁屏控制、AirPlay，连上耳机时锁屏播放建议里会出现最近在听的作品；睡眠定时可按时间或曲数，结束前淡出；倍速、四种播放模式，按作品记住进度。
- **字幕**：自动关联 srt / lrc / vtt / ass，像歌词一样滚动；画中画字幕让你在别的 App 里也能看到当前句。
- **视频**：mdk-sdk 解码，MKV、HEVC、10-bit 都能放。
- **DLsite 在线**：看排行、新作、特价，打开在线作品页听 chobit 试听，加入本地心愿单（与 FANZA 共用）；同样经 Tonari 服务器读取。
- **一处搜索**：一个搜索框同时找资料库、DLsite 和 FANZA 上的作品，认 RJ 编号和番号。
- **翻译**：接入任意 OpenAI 兼容服务，把标题、简介、曲目名翻成中文。
- **其他**：收藏分组、播放统计、快捷指令与 Siri、后台模糊、完整备份与恢复。

需求与设计的完整说明见 [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md)。

## 安装

Tonari 不上架 App Store，需要 iOS 26.1 或更高，两种装法：

- 从 [Releases](https://github.com/leorxx11/Tonari/releases/latest) 下载未签名的 ipa，用侧载工具（例如 Sideloadly、AltStore / SideStore）或自己的证书签名后安装。
- 按下面「构建」用 Xcode 直接装到自己的 iPhone。

免费 Apple ID 的签名 7 天有效，过期后用同一个 Apple ID 重新签名覆盖安装，数据会保留；换证书或 Bundle ID 则相当于换了一个 App，见[使用说明](docs/USAGE.md#备份与换签名)。

## 构建

开发与 CI 使用 Xcode 27。Swift 包依赖（GRDB、SwiftSoup、mdk-sdk）首次打开工程时自动下载。

```bash
git clone https://github.com/leorxx11/Tonari.git
open Tonari/native/Tonari.xcodeproj
```

在 Xcode 里选中 Tonari target →「Signing & Capabilities」，把 Team 换成你自己的，Bundle Identifier 改成你自己的（例如 `com.example.tonari`），然后选你的设备运行。

百度网盘要用百度网盘开放平台的应用密钥：在 [百度网盘开放平台](https://pan.baidu.com/union) 创建应用，把 AppKey 和 SecretKey 写进 `native/Config/Secrets.xcconfig`（已被 git 忽略）：

```
BAIDU_APP_KEY = 你的 AppKey
BAIDU_SECRET_KEY = 你的 SecretKey
```

不配置也能构建，只是登录百度网盘时会提示没有配置密钥。

命令行跑测试与不签名的 Release 构建：

```bash
cd native/TonariCore && swift test
```

```bash
cd native && xcodebuild -project Tonari.xcodeproj -scheme Tonari -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

## 使用

导入哪个文件夹、字幕怎么关联、备份与换签名的注意事项，见[使用说明](docs/USAGE.md)。

## 项目结构

| 路径 | 内容 |
|---|---|
| `native/Tonari/` | App（SwiftUI） |
| `native/TonariCore/` | 纯逻辑 Swift 包：数据库、导入、DLsite、FANZA、115、Google Drive、百度网盘、WebDAV、字幕、翻译、备份，可在 macOS 上 `swift test` |
| `native/Packages/MDK/` | mdk-sdk 二进制与 Swift 封装 |
| `server/` | Go 服务端：DLsite 与 FANZA 的检索与解析，见[服务端方案](docs/SERVER.md) |
| `docs/` | [使用说明](docs/USAGE.md)、[需求与设计](docs/REQUIREMENTS.md)、[排期与实现要点](docs/PLAN.md)、[服务端方案](docs/SERVER.md)、[界面示意](docs/design/) |
| `AGENTS.md` | 给 AI 编码助手的协作约定 |

最早的 Flutter 版归档在 [`flutter`](https://github.com/leorxx11/Tonari/tree/flutter) 分支，不再维护。

## 第三方组件

| 组件 | 用途 | 许可 |
|---|---|---|
| [GRDB.swift](https://github.com/groue/GRDB.swift) | SQLite 数据库 | MIT |
| [SwiftSoup](https://github.com/scinfu/SwiftSoup) | HTML 解析 | MIT |
| [mdk-sdk](https://github.com/wang-bin/mdk-sdk) | 视频播放 | 专有许可，开源项目可向作者免费申请 key，详见其 README |

## 声明

Tonari 是非官方的第三方客户端，与 DLsite、FANZA（DMM）、115 网盘、Google、百度及其运营方没有任何关联。App 里 115 网盘、Google 云端硬盘、百度网盘的图标是各自的商标，归其所有者，不在本项目的 MIT 许可范围内。App 不提供、不托管任何作品内容，作品请在 DLsite、FANZA 购买。

## 友情链接

- [LINUX DO](https://linux.do/)：新的理想型社区

## 许可

[MIT](LICENSE)

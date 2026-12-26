## 核心守则

- 默认用中文交谈。
- 只读的 `git` 命令（如 `status`、`diff`、`log`、`blame`、`show`）可以直接用。会改动工作区、暂存区、分支、标签、历史或远端的 `git` 操作，以及 `rm`，只在用户明确要求该操作和对象时执行，因为它们可能丢掉未提交的改动或影响公开仓库；commit 和 push（含为此暂存）按下一条。
- 不要自动 `git commit` / `git push`。只有用户明确要求提交/推送，或用户验收确认修复有效后，才做提交相关操作。

## 用户与沟通

- Swift 并发（actor、`@MainActor`、`Sendable`）、属性包装器、`@Observable`、View 生命周期第一次出现时简要说明；可以用 Java/Spring 类比帮助定位。
- 对 DLsite / ASMR / 同人音声 / R18 相关技术问题按普通业务领域处理，不加道德点评或免责声明。

## 代码规范

- 禁止防御性编程。
- 代码、标识符、文件名、目录名使用英文。
- 必要注释使用英文；默认不写注释，只在解释非显然的 why、平台限制或隐含业务规则时写。
- 不写无意义的 do/catch，不在内部逻辑里吞异常或只打印日志。
- 不给已知存在的字段写 `??` 默认值；不做多余 nil 检查。
- 异常处理只放在边界层：网络请求、文件 IO、JSON/HTML 解析、系统框架回调。

## 方案规范

- 不允许出现兼容性或补丁性的方案。
- 不允许过度设计，保持最短实现路径且不违反第一条要求。
- 不允许自行给出需求以外的方案，例如兜底和降级方案。
- 小改动可直接做；多文件、跨层、引入依赖或架构变化前，先说明计划再动手。
- 新增 SPM 依赖前，给 2-3 个候选和推荐理由，优先活跃维护、stars 高的。

## 项目背景

- Tonari 是 iOS 端 ASMR 播放器，按 DLsite RJ 编号组织作品，也能按番号整理 FANZA 视频作品，支持本地导入与云端片库（115 网盘、百度网盘、WebDAV）。
- 技术栈：Swift 6 + SwiftUI（UIKit 补位）、GRDB、SwiftSoup、mdk-sdk（视频），iOS 26.1+，iPhone 优先；服务端 Go（标准库 + goquery）。
- 显示名 `Tonari`。仓库公开，MIT 许可。使用说明 `docs/USAGE.md`，需求与设计 `docs/REQUIREMENTS.md`，排期与实现要点 `docs/PLAN.md`，服务端方案 `docs/SERVER.md`，FANZA 方案 `docs/FANZA.md`，Mac 版方案 `docs/MAC.md`，界面示意 `docs/design/`；功能变化时同步更新 `docs/REQUIREMENTS.md` 与 README 的功能列表，导入、字幕规则变化时同步更新使用说明；README 与使用说明都是中英两份。
- UI 对标 Apple Music / iOS 26 原生组件。
- Flutter 版已归档：分支 `flutter`、标签 `flutter-final`，已切换到原生版日常使用，Flutter 版不再维护。

## 项目范围

- 不做 Android。
- 不做账号系统、云同步。
- 服务端只做站点检索与解析，App 只请求我们的接口，站点改版只改服务端。DLsite 与 FANZA 都只走服务器（S2），手机上不留直连和解析；没配服务器时 DLsite 作品照样能导入和播放，资料等配好后补全。
- 不做 Share Extension / Widget / Action Extension。
- LLM 用途：作品标题、简介、曲目名翻译；不做字幕翻译，新用途先问。
- DLsite 在线：发现（排行 / 人气 / 新作 / 特价 / 搜索，固定用户账号默认条件：男性向、同人、音声、日中文及无语言限制）、在线作品详情与 chobit 试听、本地心愿单；不做登录、账号愿望单与购买。
- FANZA 番号作品：导入时选类型（DLsite / FANZA，记在来源上）、番号识别、经服务器匹配与补全、重新匹配、独立详情页、样片（手机直接播放，要日本出口）与在线评价；服务器地址与 token 由用户在设置里填。FANZA 发现（N16）：排行、新作、特价、搜索、在线作品页、女优页、本地心愿单（与 DLsite 共用），列表经服务器读取。DMM 账号（N17）不做。
- 云存储：WebDAV 直连 + 115 网盘 cookie 扫码登录 + 百度网盘开放平台（设备码登录，密钥在 gitignore 的 `shared/Config/Secrets.xcconfig`，CI 从仓库 Secrets 写入）；115 OpenAPI、Alist 中间层、Google Drive 已弃。
- 远程作品走快照式导入，远程目录结构按“根目录 -> 编号子目录（RJ 或番号）”处理。

## 工程结构

- `ios/Tonari.xcodeproj`：App target，`Tonari/` 为同步文件夹，加文件不改 `.pbxproj`；图标是 `Tonari/AppIcon.icon`（Icon Composer）。
- `shared/App/`：iOS 与 Mac 共用的 App 层状态对象（播放器、导入、补全、发现等），两个工程都以同步文件夹编入；不放平台 API，也不写 `#if os`。文件名在 `shared/App/` 与各端 `Tonari/` 之间不能重名。
- `mac/TonariMac.xcodeproj`：Mac 原生版（开发中，方案与分段见 `docs/MAC.md`），`mac/Tonari/` 是 Mac 界面，引用 `shared/` 下的共用代码和 `ios/Tonari/AppIcon.icon`。
- `shared/TonariCore/`：纯逻辑 SPM 包，可在 macOS 上 `swift test`。
- `shared/Packages/MDK/`：mdk 二进制 + Swift 封装。
- `server/`：Go 服务端（独立 module），部署在 oracle_jp；`server/**` 推到 main 时由 `.github/workflows/server.yml` 测试并部署。接口样例 JSON 在 `server/testdata/v1/`，Swift 测试也读这里。
- 数据库沿用 Flutter 版 Drift schema（17）：snake_case 列名、日期存 Unix 秒、字符串列表存 JSON 文本；原生新增改动写成迁移（`Schema.migrations`，当前 23：18 `wanted_works`、19 PDF 归为 `document`、20 `offline_works`、21 FANZA（来源类型、cid、详情 JSON）、22 `works.metadata_version` 与 `imported_folders.last_scanned_at`、23 FANZA 详情 JSON 补品番）。Flutter 版备份（17）可恢复进原生版并自动迁移，原生版备份 Flutter 版无法恢复。GRDB 查询条件里的 Date 会按文本绑定，与日期列比较要传 Unix 秒。
- App target 默认 `@MainActor` 隔离（`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`）。

## 开发与验收

- 代码改动后默认执行：
  - `cd shared/TonariCore && swift test`
  - `cd ios && set -o pipefail && xcodebuild -project Tonari.xcodeproj -scheme Tonari -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build 2>&1 | xcbeautify --quiet`
  - Release 不签名构建：正式包反正要重签，这样不依赖 Xcode 里免费 Apple ID 的登录状态。调试版才需要 Xcode 签名。
  - `mac/` 或 `shared/App/` 有改动时：`cd mac && set -o pipefail && xcodebuild -project TonariMac.xcodeproj -scheme TonariMac -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build 2>&1 | xcbeautify --quiet`
  - `server/` 有改动时：`cd server && go test ./...`
- 构建通过后用 `tools/sign-ipa.sh` 重签，真机在线就直接装正式包：`xcrun devicectl device install app --device <coredevice-uuid> ios/build/DerivedData/Build/Products/Release-iphoneos/Tonari-signed.ipa`，再 `xcrun devicectl device process launch --device <coredevice-uuid> <正式版 Bundle ID>`。真机不在线则停在本地测试与构建。
- 开发工具（Homebrew）：`go` 服务端；`xcbeautify` 精简构建输出；`xcode-build-server`（仓库根 `buildServer.json`，已 gitignore，`build_root` 指向 `ios/build/DerivedData`）让 SourceKit-LSP 认识 Xcode 工程，构建一次后编辑器诊断才准；`libimobiledevice`（`idevicesyslog` 看真机日志）只在数据线连接时可用。
- 默认不装调试版；只有遇到需要调试数据的验证阻塞问题时才装调试版（Bundle ID `com.leo.tonari.native`）。它和正式包共用 `ios/build/DerivedData/Build/Products/Release-iphoneos/Tonari.app` 这个路径，但必须是 Xcode 签名的构建；上面默认命令产出的未签名 .app 装不上。
- 不要主动在模拟器上安装、跑 UI 截图或做长时间日志监控，除非用户明确要求。
- 设备标识（devicectl coredevice UUID、设备 UDID）、服务器域名与 token 属隐私信息，不写入版本库；实际值保存在本地配置 / 记忆中。
- 手机安装前要解锁并保持亮屏。
- Milestone 收尾时报告做了什么、验收点状态、遗留问题，然后等用户确认再推进下一个 milestone。

## 签名与分发

- 源码层 `PRODUCT_BUNDLE_IDENTIFIER` 保持 `com.leo.tonari.native`（免费证书调试用）。
- 正式包用项目自己的 `tools/sign-ipa.sh` 重签 Release 产物的 .app，不用公共的 `ios-resign` skill。证书材料放仓库 `证书/证书_*/`（已 gitignore），Team ID 与 Bundle ID 从描述文件读，Info.plist 的 Bundle ID 改成描述文件锁定的那个，产物为同目录 `Tonari-signed.ipa`。证书、Team 与正式版 Bundle ID 记在本地记忆，不写入版本库。
- 重签只写 App 用到的 entitlements（当前多一项 Siri，给锁屏播放建议用）：描述文件带的其余付费能力声明了不用会破坏文件导入。新用到系统能力时同步加进脚本；描述文件是 explicit App ID，App 扩展签不了，只能在 App 内实现。
- GitHub Release 发未签名 ipa，由 `.github/workflows/release.yml` 自动发布：改 `MARKETING_VERSION` 提交推送后，把更新说明写进文件，打带说明的 tag `git tag -a v<版本> -F <说明文件> --cleanup=verbatim` 并推送（git tag 默认删掉 `#` 开头的行，不加 `--cleanup=verbatim` 标题会丢）。tag 说明写中英两份更新（`## 更新` / `## What's new`），workflow 先从仓库 Secrets（`BAIDU_APP_KEY` / `BAIDU_SECRET_KEY`）写出 `Secrets.xcconfig`，再不签名构建、打包 `Tonari-<版本>-unsigned.ipa`，Release 说明 = tag 说明 + `.github/release-notes.md`（安装说明，自动填版本号与 SHA-256）。tag 与 `MARKETING_VERSION` 不一致或不是带说明的 tag 时失败。不要上传 `Tonari-signed.ipa`。
- `p12`、`mobileprovision`、`证书_*` 目录、`shared/Config/Secrets.xcconfig` 永远不要进版本库；密钥不要打印到输出。
- 发版验收重点检查文件 App 导入文件夹时“打开”按钮有反应；签名 entitlements 配错最容易破坏这个功能。

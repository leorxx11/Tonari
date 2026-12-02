# Tonari 隐私政策

简体中文 · [English](PRIVACY.en.md)

更新日期：2026-12-02

Tonari 是开源的 iOS ASMR / 同人音声播放器，由个人开发者维护。Tonari 没有服务器和账号系统，不接入任何第三方统计、广告或崩溃收集服务，开发者收不到你的任何数据。

## 数据存在哪里

作品库、播放记录、收藏、设置和封面图片只存在你 iPhone 上 Tonari 的沙盒里。各服务的登录凭据（Cookie、密码、访问令牌）存在 iOS 钥匙串里。

## App 会连接哪些服务

只在你使用对应功能时，由你的设备直接连接，不经过开发者的任何服务器：

- **DLsite / chobit**：获取作品信息、封面和试听；登录后同步愿望单。
- **115 网盘、WebDAV 服务器、Google 云端硬盘、百度网盘**：浏览、播放、下载你存放在上面的文件。
- **你自己配置的翻译服务**（OpenAI 兼容接口）：开启翻译后，发送作品标题、简介和曲目名（可能来自云端文件名）用于翻译。

各服务如何处理你的数据，以它们自己的隐私政策为准。

## Google 用户数据

连接 Google 云端硬盘时，Tonari 只申请只读权限 `drive.readonly`，用途仅限：

- 列出你浏览的文件夹里的文件和子文件夹；
- 在设备上播放、下载其中的音频、视频、字幕、图片和文档。

Tonari 不修改、不删除、不上传你云端硬盘里的任何内容。访问令牌只保存在设备钥匙串里；Google 数据只在你的设备和 Google 服务器之间传输，除上面你自己开启的翻译外，不发给开发者或任何第三方，也不用于广告或训练 AI 模型。

Tonari 对通过 Google API 获得的数据的使用遵守 [Google API 服务用户数据政策](https://developers.google.com/terms/api-services-user-data-policy)，包括其中的有限使用要求。

你可以随时在 Tonari 里退出 Google 登录，或在 [Google 账号的第三方访问页面](https://myaccount.google.com/permissions) 撤销 Tonari 的权限。

## 备份

备份导出到你选择的位置，包含钥匙串里的登录凭据（明文），请自行妥善保管备份文件。

## 诊断与系统功能

- 诊断日志需手动开启，崩溃报告通过 iOS MetricKit 收集；两者都只存在设备上，只有你主动导出时才会离开设备。
- 最近播放的作品会提供给 iOS，用于锁屏播放建议，由系统处理。

## 联系与变更

问题请在 [GitHub Issues](https://github.com/leorxx11/Tonari/issues) 提出。政策变更会更新本页和上方日期。

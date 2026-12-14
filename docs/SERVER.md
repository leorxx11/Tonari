# Tonari 服务端方案

2026-12-05 定；S1（FANZA 接口）2026-12-05 上线，App 端在 N15 接入；N16 加了 FANZA 列表接口；S2 加了 DLsite 接口。站点的检索、抓取与解析放到自己维护的服务器上，App 只请求我们的接口：站点改版时只改服务端、重新部署，不用发 App；服务器在日本，FANZA、MGS 这类只认日本 IP 的站点，手机不用走日本出口（FANZA 样片除外，见第 6 节）。

## 1. 选型

| 项 | 决策 | 理由 |
|---|---|---|
| 语言 | Go | 编出单个静态二进制，ARM 服务器直接跑，内存占用小；MetaTube 也是 Go |
| 站点库 | [metatube-sdk-go](https://github.com/metatube-community/metatube-sdk-go)（Apache-2.0），作为库引用、锁定版本 | 已维护 MGS、FC2、一本道、加勒比、HEYZO、javbus 等几十个站点和番号识别，以后加站点基本现成 |
| HTML 解析 | [goquery](https://github.com/PuerkitoBio/goquery)（S2） | DLsite 的商品 JSON 接口没有简介正文，只能解析作品页；CSS 选择器写法与原来 Swift 端一致 |
| 仓库 | 同仓库 `server/`，独立 Go module | App 与接口同一次提交里一起改；接口样例 JSON 两边共用 |
| 不用 Swift | — | TonariCore 依赖 AVFoundation，编不过 Linux，能共享的只有数据模型，用样例 JSON 代替 |

FANZA 与 DLsite 自己写，不用 MetaTube：

- MetaTube 没有 DLsite。
- MetaTube 的 FANZA 搜索解析网页搜索结果，混有 DVD 通贩，按编号相似度排序，不核对品番；我们用 GraphQL 搜索后逐个核对 `makerContentId`（见 [FANZA.md](FANZA.md) 第 5 节）。它的作品模型也没有评分分布、评价列表、收藏数、排名、相关标签、女优头像，GraphQL 客户端在 `internal/` 里，外部引用不到。
- 它只能按关键词 / 番号搜，没有排行、新作、特价这类列表。

所以 FANZA、DLsite 阶段用不到 MetaTube，做第一个其他站点时再引入依赖。不跑它自带的服务，不 fork；要改它内部代码时再 fork。引入时保留 Apache-2.0 的 NOTICE。

## 2. 目录

```
server/
  go.mod                 标准库 + goquery
  cmd/tonari-server/     入口：读环境变量、监听 unix socket 或 TCP
  internal/api/          路由、鉴权、错误格式、缓存；黄金样例测试与 live 测试
  internal/fanza/        GraphQL 查询与解析、番号匹配
  internal/dlsite/       DLsite 作品页、统计、列表与 chobit 试听
  testdata/v1/           接口样例 JSON（fanza/、dlsite/、errors/），Go 与 Swift 测试共用
  testdata/upstream/     录下的站点响应，测试时回放
  deploy/                systemd 单元
```

接入其他站点时加对应目录。

## 3. 接口

- 前缀 `/v1`，JSON，字段 camelCase，时间用 ISO 8601（UTC）。字段只增不改；要改就在同一次提交里两边一起改。
- 鉴权：`Authorization: Bearer <token>`，token 写在服务器的环境文件里，可配多个（逗号分隔），任一个都能用，加新 token 不影响旧的。`/v1/health` 不鉴权，部署后探活用。
- 错误：HTTP 状态码加 `{"error": {"code": "...", "message": "..."}}`。`code` 有 `unauthorized`（401）、`bad_request`（400，参数不对）、`not_found`（404）、`upstream`（502，站点请求或解析失败，`message` 写明站点与原因）。
- 样例：`server/testdata/v1/` 下每个接口一份响应，加上三种错误。测试时用 `testdata/upstream/` 里录下的站点响应回放，输出必须与样例逐字节一致；Swift 测试解码同一批文件。录制时把标题、简介、女优与导演名、系列名、相关标签、评价正文都换成占位文字（仓库公开），结构不变；DLsite 网页只留解析要读的部分，列表只留 3 部。站点改版或改了查询后，用 `go test ./internal/api -record fanza -update`（或 `-record dlsite`）只重录那一个站点，FANZA 要走日本出口。
- 实时检查：`go test -tags live ./...` 请求真实站点：MIDV-001 匹配出两部且 2021 年的在前；SSIS-001 详情的关键字段都有值；评价有内容、能翻页；样片与封面能下载；DLsite 的作品、翻译版、列表、搜索、统计和试听都有内容。`server.yml` 每天 09:00（日本时间）在服务器上跑一次，失败时 GitHub 发邮件，这就是站点改版的信号。

S1 的 FANZA 接口：

| 接口 | 说明 |
|---|---|
| `GET /v1/fanza/match?number=SSIS-001` | 番号匹配，作品字段都是 cid、品番、标题、正封、配信开始日、女优名。`candidates`：品番是这个番号的作品，品番完全一致的在前，带后缀的变体版本（`START-023-V`、`MIDV-001ai`）在后，组内配信开始日新的在前；空数组表示没有数字版。`others`：搜索搜到的其余作品，配信开始日新的在前。番号不分大小写，格式不对返回 400 |
| `GET /v1/fanza/works/{cid}` | 作品详情，字段见 FANZA.md 第 4 节；`description` 是纯文本（原文的 `<br>` 转成换行，连续空行压成一行）；`releaseStatus` 为 `preOrder`（配信前）/ `new`（新作）/ null，`contentType` 为 `2d` / `vr`，`rating.distribution` 依次是 1–5 星的人数，`hasSampleMovie` 表示有没有样片；传 `?fresh=1` 时绕过缓存并回写最新结果 |
| `POST /v1/fanza/stats/batch` | 批量查统计数据，请求体 `{"cids": [...]}`（1–20 个），一次 GraphQL 别名查询返回 `{"items": [...]}`（每项含 `cid`、`rankWeek`、`rankMonth`、`wishlistCount`、`rating`），下架或不存在的 cid 省略，不缓存 |
| `GET /v1/fanza/works/{cid}/reviews?sort=&page=` | 评价列表，每页 10 条，`hasMore` 表示还有下一页；`sort` 取 `helpful`（默认）/ `newest` / `rating`，`page` 从 1 开始 |
| `GET /v1/fanza/works/{cid}/sample` | 样片 mp4 链接 `url`，带签名，每次现取；没有样片时返回 404 |

各字段的确切形状以 `testdata/v1/fanza/` 下的样例为准。

N16 的 FANZA 列表接口，都返回 `{"items": [...], "hasMore": bool, "total": int | null}`，每页 20 部，`page` 从 1 开始：

| 接口 | 说明 |
|---|---|
| `GET /v1/fanza/ranking?term=daily\|weekly\|monthly&page=` | 销量排行，各 100 名，条目带 `rank` |
| `GET /v1/fanza/new?page=` | 新作，配信日新的在前，不含配信前 |
| `GET /v1/fanza/sale?page=` | 特价中，人气序 |
| `GET /v1/fanza/search?q=&sort=&page=` | 关键词搜索，`q` 是番号时转成 FANZA 认的搜索词（`SSIS-001` → `ssis00001`）；`sort` 取 `popular`（默认）/ `newest` / `rating` / `cheapest`；带 `total` |
| `GET /v1/fanza/actresses/{id}/works?page=` | 女优作品，配信日最新在前，含预约；带 `total` |

列表条目：`cid`、`number`（番号，制造商编号不是番号时为 null）、标题、`frontCoverUrl`（正封 ps）、女优名、`contentType`、`releaseStatus`、`exclusive`、`deliveryStartAt`、`rating`（平均分、人数）、`price`（`regular` / `effective` / `saleEndsAt`）、`rank`。FANZA 的列表查询只给 id，服务端每页再批量查一次详情补齐。

S2 的 DLsite 接口：

| 接口 | 说明 |
|---|---|
| `GET /v1/dlsite/works/{id}` | 作品页上的资料；翻译版缺的样图、声优等用原版的补上（原版下架时只给翻译版的）。`releaseDate` 是日期 `2026-02-09`，`descriptionHtml` 保留 HTML，App 按段落显示和翻译；`?fresh=1` 同 FANZA |
| `GET /v1/dlsite/works/{id}/sample` | chobit 试听：`tracks`（标题、m4a 链接、时长）与 `videos`（标题、mp4 链接、海报）；翻译版没有时取原版的，都没有时两个空数组 |
| `POST /v1/dlsite/stats/batch` | 销量、评分、价格、排名，请求体 `{"productIds": [...]}`（1–30 个），查不到的省略，不缓存 |
| `GET /v1/dlsite/ranking?floor=&term=day\|week\|month` | 音声前 100 名，一页给完 |
| `GET /v1/dlsite/new?floor=&page=`、`GET /v1/dlsite/sale?floor=&page=` | 新作（发售日新的在前）、特价（人气序） |
| `GET /v1/dlsite/search?floor=&sort=&page=` | 加 `q` / `creator` / `circle` / `genre` / `series` 之一筛选，都不加就是全部；`sort` 取 `popular`（默认）/ `newest` / `oldest` / `sales` / `cheapest` / `priciest` / `rating` / `reviews` |

`floor` 取 `maniax`（成人向）/ `home`（全年龄）。列表返回 `{"items": [...], "total": int}`，每页 30 部，都带账号默认条件（男性向、同人、音声、日中文及无语言限制）；标题、封面、价格由一次 `product/info/ajax` 补齐。作品编号格式不对返回 400。

## 4. 缓存

内存缓存，按接口设有效期：详情 1 天（传 `?fresh=1` 跳过读缓存并刷新）；chobit 试听 1 天；列表 1 小时；匹配、搜索、评价 10 分钟；批量统计与样片链接不缓存。重启即清空，不落盘。元数据由 App 入库保存，服务端缓存只为减少对站点的重复请求。

## 5. 部署

服务器 oracle_jp（大阪，ARM64，4 核 / 24 GB）。上面已有 Caddy（Docker），以及本仓库 `ci.yml` 生成测试报告用的 self-hosted runner（`[self-hosted, Linux, ARM64]`）。服务器上的配置变更照例记到 `~/ci-setup-notes.md`。

- **运行**：systemd 服务 `tonari-server`（单元文件 `server/deploy/tonari-server.service`），以 runner 用户 `github-runner` 运行，二进制在 `/srv/tonari-server/tonari-server`。环境文件 `/etc/tonari-server.env`（root，600）有两项：`TONARI_TOKEN`（多个用逗号分隔），以及 `TONARI_LISTEN=/srv/tonari-server/run/tonari.sock`（以 `/` 开头即 unix socket，否则按 TCP 地址监听）。`/srv/tonari-server/run` 挂进 Caddy 容器，由 Caddy 反代 HTTPS，做法与服务器上的 nocode 站点相同。空载内存约 12 MB。域名、token 不进仓库。
- **CI**：`.github/workflows/server.yml`，跑在上述 runner 上，Go 由 `setup-go` 装进 runner 的工具缓存，不改系统。推到 main 且改了 `server/**` 时：`go vet` / `go test` → 编译 → 替换二进制 → `sudo systemctl restart tonari-server` → 经 socket 请求 `/v1/health`。每天定时只跑测试加实时检查；手动触发则测试、实时检查、部署都跑。`ci.yml`（App 测试）忽略 `server/**` 的改动。
- **首次搭建**（一次性，需要 sudo；做完记进服务器的 `~/ci-setup-notes.md`）：
  1. DNS：给选定的域名加一条 A 记录，指向服务器。
  2. 目录：`sudo install -d -o github-runner -g github-runner /srv/tonari-server /srv/tonari-server/run`
  3. 环境文件：`/etc/tonari-server.env` 写入 `TONARI_TOKEN=`（`openssl rand -hex 32` 生成）与 `TONARI_LISTEN=/srv/tonari-server/run/tonari.sock`，权限 600。
  4. 服务：把 `server/deploy/tonari-server.service` 复制到 `/etc/systemd/system/`，执行 `systemctl daemon-reload` 与 `systemctl enable tonari-server`；第一次部署时由 CI 启动。
  5. sudoers：`/etc/sudoers.d/tonari-server` 只放一行 `github-runner ALL=(root) NOPASSWD: /usr/bin/systemctl restart tonari-server`，用 `visudo -c` 检查。
  6. Caddy（`/opt/komari-server/`）：`docker-compose.yaml` 给 caddy 加挂载 `/srv/tonari-server/run:/srv/tonari-run`；Caddyfile 加站点 `<域名> { reverse_proxy unix//srv/tonari-run/tonari.sock }`；然后 `sudo docker compose up -d --force-recreate caddy`（Caddyfile 是单文件挂载，只 reload 看不到改动）。
  7. 推送代码，或手动触发 `server.yml`，完成第一次部署。
- **代理**：站点请求走 Go 的默认传输，环境文件里加 `HTTPS_PROXY=http://…`（或 `socks5://…`）就经代理访问站点，服务器 IP 被站点封时用。
- **其他用户自己部署**：同一个二进制加一份环境文件，前面放 HTTPS 反代，步骤见使用说明的「自己部署服务器」。

## 6. App 侧

- 设置里有「服务器」（N15）：填地址与 token，地址存偏好，token 存 Keychain，都随备份导出。没配置时，FANZA 导入和发现页直接提示先配置服务器；DLsite 作品照样能导入和播放，保存服务器后自动补全资料。
- FANZA 的匹配、详情、评价和样片链接都请求服务器；封面、样图、女优头像由手机直接从 DMM 图片 CDN 下载（实测不限 IP）。
- **样片**：链接由服务器取，手机直接播放。样片 CDN 只认日本 IP（2026-12-05 实测：美国、香港、台湾都返回 403，换另一个日本 IP 能播，说明链接不绑定请求方 IP），所以手机要走日本出口。N15 定为不中转：播放前先用 `Range: bytes=0-0` 探一下，403 时提示样片需要日本网络。
- **DLsite**（S2）：补全、发现、搜索、chobit 解析都请求服务器，手机上没有直连和解析；图片和试听文件由手机直接下载。

## 7. 访问实测（2026-12-05，oracle_jp）

| 站点 | 服务器请求 | 手机用非日本 IP 直连 |
|---|---|---|
| FANZA GraphQL | 正常，约 0.1 秒 | 不涉及（只由服务器请求） |
| FANZA 图片 `pics.dmm.co.jp` / `awsimgsrc.dmm.co.jp` | 正常 | 正常 / 没有 403（探测工具拿不到状态码） |
| FANZA 样片 `tencc3001.dmm.co.jp` | 正常 | 403 |
| DLsite 作品页、`product/info/ajax`、排行、`fsr/ajax`、chobit 接口 | 正常，内容与本机一致 | 商品接口正常 |
| DLsite 图片、chobit 封面与试听 | — | 正常 |
| MGS | 正常 | 拿不到内容（只认日本 IP） |
| FC2、javbus（带 Cookie）、jav321、一本道、10musume、加勒比、Tokyo-Hot、Getchu、DUGA、AVE | 正常 | 未测 |
| fc2ppvdb、avbase | Cloudflare 返回 403，与 IP 无关 | 同左 |
| HEYZO、SOD | 没测出结论（试的编号 404；`ec.sod.co.jp` 解析不到） | — |

并发 10、各 60 次请求：FANZA 0.7 秒、DLsite 1.1 秒，都没有被限流。

## 8. S1 验收

- 推送 `server/` 的改动后自动部署，`/v1/health` 正常；不带 token 或 token 错误返回 401。
- `match`：SSIS-001 → `ssis00001`；START-190 → `1start00190`；MIDV-001 返回两部原版加 AI 重制版，2021 年的 `midv00001` 在前、`48midv00001ai` 在最后；START-023 只有变体 `1start00023v`；ABP-001 的 `candidates` 为空，SDABP-001、MABP-001 在 `others`。
- `works`：SSIS-001 的字段齐全，与 `testdata/v1/` 的样例一致；`reviews` 能翻页、切换排序；`sample` 返回的链接从日本 IP 能播放。
- 定时的实时检查能跑；故意改坏一个查询字段时检查失败并发出邮件。

## 9. 待定

- 其他站点（MGS、无码等，MetaTube 已支持）：做不做、何时做。
- FC2 不做（2026-12-14）：番号就是官方商品 ID，在售作品的官方页和样片接口资料齐全，但下架作品官方只给「お探しの商品が見つかりませんでした」（状态码仍是 200）；fc2ppvdb、fc2hub 被 Cloudflare 挡，javdb 详情要登录；Wayback 存档不是每部都有，有也拿不到样图和样片。

## 10. 实现时同步更新

README 功能列表（中英）；使用说明加服务器配置与自己部署的说明（中英）；REQUIREMENTS 的技术栈与 3.2 / 3.3；隐私政策（中英）。隐私政策现在写的是「没有服务器」「不经过开发者的任何服务器」，要改成：App 会把番号、作品编号发给用户在设置里填的服务器；网盘与 Google 数据仍只在设备和各服务之间传输。

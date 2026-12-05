# FANZA 番号作品接入方案

2026-12-03 定稿；2026-12-05 改为经服务端：对 FANZA 的请求与解析都放在自己的服务器上（[SERVER.md](SERVER.md)），App 只请求我们的接口。S1 服务端 2026-12-05 上线；N15 App 端 2026-12-05 验收通过（与下文的出入见第 6 节末尾）；N16 发现 2026-12-05 实现，待验收（见第 7 节）。目标是在现有 DLsite 体系旁边接入 FANZA（DMM 成人动画区）的番号作品：导入、元数据、独立详情页，之后再做发现与账号。界面示意见 [design/fanza-detail.html](design/fanza-detail.html)。

## 1. 范围与分段

| 阶段 | 内容 |
|---|---|
| S1 服务端 | 服务骨架与部署；FANZA 接口：番号匹配、详情、评价、样片链接（见 SERVER.md） |
| N15 FANZA 番号作品 | App 端：导入时选类型、番号识别、后台补全元数据、独立详情页、样片、评价、重新匹配 |
| N16 FANZA 发现 | 发现 Tab 加 FANZA：销量榜、新作、搜索、在线作品页、女优作品、待入库 |
| N17 FANZA 账号 | DMM 网页登录、FANZA 收藏夹读写；N16 完成后先验证登录态能否用于 GraphQL 再定 |

每段收尾验收后再进下一段。

**FANZA 自身的限制**：只有 DVD 通贩、没有数字版的作品（如 Prestige 的 ABP 系列），在数字区查不到，只能提示没有数字版。

**待定**（我提的建议，你还没确认）：

- MGS、FC2、无码等其他站点：服务端可以借 MetaTube 接入，做不做、何时做待定。
- 购买与已购库：建议不做，数字版有 DRM，App 里放不了。

## 2. 数据来源（服务端，2026-12-03 / 12-05 实测）

服务端全部走 `https://api.video.dmm.co.jp/graphql`（POST JSON）。不登录，请求头带 `Referer: https://video.dmm.co.jp/` 与 `Fanza-Device: BROWSER`，不需要 Cookie。网页本身是 Next.js 空壳，不解析 HTML；查询语句从前端 JS 里取，写死在服务端。

- **详情** `ContentPageData(id:)`：`ppvContent` 给标题、简介、`makerContentId`（品番）、配信开始日、`makerReleasedAt`、时长（秒）、女优（名字、读音、头像）、片商、厂牌、系列、导演、类型、相关标签、封面、样图、样片、周 / 月排名、收藏数、是否独占；`reviewSummary` 给平均分、总数和 1–5 星分布。
- **评价列表** `reviews(contentId, sort, limit, offset)`：按页取，没有总数，靠多取一条判断有没有下一页；`sort` 的枚举 `HELPFUL_COUNT_DESC` / `RELEASE_DESC` / `VALUE_DESC` 对应「最有帮助 / 最新 / 评分最高」。
- **枚举值**：`releaseStatus` 有 `PRE_ORDER`（配信前）、`LATEST_RELEASE`（新作），其余为 null；`contentType` 有 `TWO_DIMENSION`、`VR`。GraphQL 关了 introspection，字段名、枚举值只能从前端 JS 或报错信息里找（报错会提示相近的枚举值）。
- **搜索与列表** `legacySearchPPV`：`queryWord` 关键词，`floor: AV`，`sort` 取 `SALES_RANK_SCORE` / `DELIVERY_START_DATE` / `RELEASE_DATE` / `REVIEW_RANK_SCORE` / `LOWEST_PRICE`；`facetLimit` 必须 ≥1。结果只有 `id`（cid）和标题等，**没有** `makerContentId`。
- **图片**：GraphQL 给的地址在 `https://awsimgsrc.dmm.co.jp/pics_dig/digital/video/{cid}/` 下：`{cid}pl.jpg` 是 2184×1468 的横版封套（背封 + 书脊 + 正封），`{cid}ps.jpg` 是 1032×1468 的正封；样图大图 `{cid}jp-{n}.jpg`、小图 `{cid}-{n}.jpg`；女优头像在 `…/pics_dig/mono/actjpgs/` 下。旧地址 `pics.dmm.co.jp/digital/video/…` 仍可用。下载不用 Referer 或 Cookie，手机直连不限 IP。
- **样片**：`sample2DMovie.highestMovieUrl` 是带签名的 mp4 链接（`tencc3001.dmm.co.jp/pv/…`），每次用时现取，不入库。链接不绑定请求方 IP，但 CDN 只认日本 IP（见 SERVER.md 第 6 节）。
- **网络**：服务器在日本，GraphQL 直接可用，平均约 0.1 秒；并发 10、请求 60 次也没有被限流。
- **年龄确认**：只有网页要 Cookie `age_check_done=1`，GraphQL 不需要。

FANZA 前端发布频繁（2026-12-03 取到的构建就是当天打的），GraphQL schema 一改，查询就会失败。服务端每天的实时检查会发现这类失败；从前端 JS 重新取查询语句、改服务端后重新部署即可，App 不用动。

## 3. 导入

- **导入时选类型**：DLsite 或 FANZA。资料库 ＋ 的本地导入和「浏览」Tab 的远程导入都先选类型；类型记在来源上（`imported_folders.catalog`），重新扫描时沿用，不再问。服务器没配置时选 FANZA 直接提示先去「设置 → 服务器」，不导入，免得每部作品各写一条失败消息。
- **识别规则与现在一样**：所选文件夹本身、子文件夹、孙文件夹，文件夹名含编号即为一部作品，作品内部递归扫描。DLsite 认 `RJ` + 6–8 位数字；FANZA 认番号。
- **番号**：`\d{0,3}[A-Z]{2,6}-\d{3,5}`，不区分大小写，前后不能紧挨字母或数字，取文件夹名里第一个。必须有连字符，否则 `hhd800.com@SSIS-001` 会先认出 `HHD800`。存为大写前缀 + 连字符 + 原样数字，例如 `ssis-001` → `SSIS-001`、`3DSVR-0001`、`300MIUM-001`。
- **作品来源**由编号格式区分：`RJ` + 数字为 DLsite，其余为 FANZA。作品表不加类型列。

## 4. 数据模型（迁移 21）

- `imported_folders.catalog TEXT NOT NULL DEFAULT 'dlsite'`
- `works.fanza_content_id TEXT NULL`：匹配到的 cid。刷新时不用重搜，手动选的结果也保留。
- `works.fanza_detail TEXT NULL`：FANZA 独有字段的 JSON（见下）。

与 DLsite 共用的列：

| FANZA | works 列 |
|---|---|
| title / description | title / description_html。FANZA 原文用 `<br>` 换行、常一连十几个；服务端转成换行、连续空行压成一行，接口给纯文本 |
| makerReleasedAt（商品发售日） | release_date |
| actresses 名字 | voice_actors |
| maker | circle_id / circle_name |
| series | series_id / series_name |
| genres | genres_json |
| 正封 ps；封套 pl + 样图 | main_image_url；sample_image_urls（pl 打头），缓存到 `images/<番号>/` |
| reviewSummary 平均分 / 总数 | rating / rating_count |
| 收藏数 | wishlist_count |
| 周 / 月排名 | rank_week / rank_month |

`fanza_detail` JSON：配信开始日、时长（秒）、厂牌、导演、内容类型（2D / VR）、相关标签、女优（id、名字、读音、头像地址）、是否独占、评分分布（1–5 星各多少）。女优头像不缓存，在线加载。

资料库的分类复用现有列：女优进「声优」，片商进「社团」，标签、系列照旧。FANZA 作品的卡片、筛选标签和详情页文案显示「女优 / 片商」。资料库的拆分见第 6 节末尾。

## 5. 匹配与补全

服务端 `GET /v1/fanza/match?number=` 负责匹配：

1. 番号转成搜索词：前缀小写，数字补零到 5 位（`SSIS-001` → `ssis00001`，`3DSVR-0001` → `3dsvr00001`）。带连字符的番号搜不到。
2. 用 `legacySearchPPV` 搜索，拿到候选 cid。搜索是模糊匹配：搜 `abp00001` 会返回 SDABP-001 和 MABP-001。
3. 逐个取 `ContentPageData`，只留 `makerContentId` 与番号前缀相同、数字相等、没有后缀的（排除 `MIDV-001ai` 这类）。
4. 返回全部命中的作品，配信开始日新的在前。

App 取第一个写进 `fanza_content_id`，再用 `GET /v1/fanza/works/{cid}` 按第 4 节写入。候选为空时写消息「FANZA 上没有 SSIS-001 的数字版」；请求失败时（服务器没配置、连不上、站点出错）写消息并带上原因。两种情况作品都照常可以播放。

同一番号可能对应不同作品：实测 `MIDV-001` 有 2021 年的 `midv00001` 和 2009 年的 `48midv00001`，程序无法判断用户要哪部。所以详情页 ⋯ 里提供「重新匹配」：列出 `match` 返回的全部候选（封面、标题、cid、配信日、女优），选中后改写 cid，并刷新元数据和图片。

后台补全、手动刷新（元数据 / 图片 / 统计）、全库统计更新、串行节奏、每次启动最多尝试两次，都沿用 `MetadataEnrichment` 与 `EnrichmentQueue` 的现有流程，按作品来源分派：DLsite 由 App 直连，FANZA 走服务端。

翻译照旧：标题与简介可以用 LLM 翻译，提示词去掉「DLsite」字样；原文 / 译文随详情页整页开关切换。

## 6. 作品详情页

FANZA 作品用独立的详情页，区块与顺序照 FANZA 手机版作品页，购买区换成本地播放区：

| FANZA 手机版 | Tonari |
|---|---|
| 封套（定高，两侧模糊铺满）+ 样片播放键 | 改为左右翻的图库（封套 pl 打头，接样图，3:2，同 DLsite 作品页）；样片按钮挪到播放区 |
| 独占 / 配信前等标签，标题（两行折叠） | 同 |
| 评分（条数）· 第一位女优 + 「全部」· 收藏人数 · 排名 | 同 |
| 样图横滑（约 3.5 张） | 并进顶部图库，不再单列 |
| 画质选择、价格、购买、加购物车、收藏 | **播放区**：播放 / 继续播放、预览、全部文件 |
| 通贩链接、视听设备 | 不做 |
| 商品コメント | 作品介绍（折叠 3 行） |
| 商品情報表 | 作品信息表，行序照原版：类型（含相关标签）、出演、系列、片商、厂牌、导演、配信开始、发售日、时长、内容类型、FANZA 编号、品番 |
| 出演者卡片 + 该女优作品横滑 | 女优卡片（头像、名字、读音）；点开是女优页（N16）：资料库里的作品 + FANZA 上的作品 |
| 「买了这部的人还买了」、最近看过 | 不做 |
| 用户评价：平均分、分布、排序、列表 | 同，评价列表经服务器在线加载 |
| 面包屑、广告、分享 | 不做 |

顶栏：返回、番号、♡ 收藏、⋯（加入分组 · 重新匹配 · 在 FANZA 中打开 · 刷新元数据 / 图片 / 统计 · 显示原文 / 译文 · 下载到本机 · 重新扫描 · 移除）。

类型、标签名是 FANZA 给的日文，原样显示，不翻译。作品信息表的行标签用中文（类型、出演、系列、片商、厂牌、导演、配信开始、发售日、时长、内容类型、FANZA 编号、品番）。

卡片用正封 ps（1032×1468 的竖版海报）：FANZA 作品墙网格一排 3 张、大封面一排 2 张、列表是竖版小图；和 DLsite 混排的地方（主页书架、收藏、分组、两边一起的作品墙）保持 4:3 框，海报居中、两边是它自己的模糊。

**N15 实现与上文的出入**：

- 评价没有剧透折叠：FANZA 评价没有剧透字段（GraphQL 与前端查询都核对过），改为长评折叠 4 行，可展开。
- 不做离线下载：⋯ 里没有「下载到本机」，播放区没有下载进度。
- 样片：手机直接播放；先用 `Range: bytes=0-0` 探一下，403 时提示需要日本网络，不进播放器。
- 播放作品里的视频会更新作品的最近播放（DLsite 作品同样适用）。
- 播放区与出演（2026-12-05 定，设计稿 [design/fanza-detail-restyle.html](design/fanza-detail-restyle.html) 方案 A + D）：评分、收藏、排名并成一行；播放按钮下面一行写它要播的文件（文件名、时长、大小、看到哪里，开始看过才有进度条），右边「N 个文件 ›」进全部文件；出演两位起改成一排横滑头像（76pt，名字与读音在下），只有一位时仍是一行。
- 区块顺序（2026-12-05 定）：播放区之后依次是出演、作品信息表、作品介绍、用户评价；评分一行不再列第一位女优和「全部」；播放区只留播放 / 继续播放、预览和「全部文件」，不再有「从头播放」小字和视频行。
- 顶部改为图库（2026-12-05 定）：原来的封套加样片键像视频，改成和 DLsite 一样左右翻的图库，封套 pl 打头；主图改用正封 ps；样片按钮放进播放区，界面上叫「预览」。已入库的作品要在 ⋯ 里先「刷新元数据」再「只刷新图片」，才会换成新的主图和图库。
- 资料库拆开（2026-12-05 定）：「作品」改为「DLsite」，并列一行「FANZA」（没有作品时也显示，空墙给导入或「设置服务器」按钮）；分类里去掉社团、标签，加「女优」，「声优」只算 DLsite。FANZA 墙没有销量排序、按番号排，排序单独记；墙里的导入直接按该类型。不放进视频库：FANZA 作品有番号、元数据和详情页，是作品不是零散视频。主页、搜索、收藏、分组不分来源。

## 7. N16 / N17 要点

- **发现（N16，2026-12-05 定并实现）**：发现 Tab 顶部分段切换 DLsite / FANZA（记住上次）。FANZA 页：排行榜（日 / 周 / 月，先列前 5，点开是完整榜单）、新作、特价两条横滑；工具栏是搜索 FANZA 和心愿单（与 DLsite 统一爱心图标）。服务器没配置时整页提示先去设置。不排除 VR，卡片上标出。列表显示价格，特价写折后价、折扣和截止日。
  - 列表由服务端提供（接口见 SERVER.md 第 3 节）。2026-12-05 实测：排行是 `ppvContentRanking`，过滤写 `daily / weekly / monthly: {floor: AV}`，各 100 名；新作是 `legacySearchPPV` 按 `DELIVERY_START_DATE`、`excludeUndelivered`；特价加 `filter: {isSaleItemsOnly: true}`；女优作品用 `filter: {actressIds: …}`。排行和搜索结果都没有 `makerContentId`，每页再批量查一次 `ppvContent`（顺带 `reviewSummary`）补上番号、正封、女优、价格和评分。查询语句取自 FANZA 前端（`ContentRankingPage`、`FloorTopAllSale`、`ActressContents`、`AvSearch`）。
  - **在线作品页**：复用 N15 详情页的区块（图库、标签与标题、评分行、出演、作品信息、简介、评价），图片走网络、不入库；播放区换成「心愿单 · 预览 · 在 FANZA 中打开」。已入库的作品从列表点开直接进资料库页。没有番号的作品（多是合集）能看，但不能加心愿单。
  - **女优页**：资料库作品页和在线页点女优都进这里：头像、名字、读音，「资料库里 N 部」，下面是 FANZA 上她的作品（销量序，翻页）。
  - **心愿单**：复用 `wanted_works`，FANZA 条目按番号存，与 DLsite 共用同一页，按加入时间交错挂在中轴树干两侧（左 DLsite 4:3、右 FANZA 竖版正封，设计稿 [design/wishlist.html](design/wishlist.html) 方案 A）；未入库的 FANZA 条目点开按番号匹配，取配信最新的一部。
- **账号**：DMM 网页登录（WebView，App 不碰密码，只存 Cookie），收藏夹读 `BookmarkContentList`，写 `AddBookmarkContent` / `DeleteBookmarkContent`。登录态怎么带进 GraphQL、由 App 直接请求还是经服务器转发，都还没验证。

## 8. N15 验收

- 本地按 FANZA 类型导入一个目录，里面有 `SSIS-001`、`START-190`、`MIDV-001`、`ABP-001` 四个文件夹：前三部补全成功（START-190 匹配到 `1start00190`，MIDV-001 匹配到 2021 年那部）；ABP-001 写一条「没有数字版」的消息，仍能播放。
- MIDV-001 用「重新匹配」换成 2009 年那部，重启后保持。
- 115 / WebDAV 目录按 FANZA 类型导入，同样能识别；重新扫描不再问类型。
- 详情页各区块与 FANZA 网页一致；样片能全屏播放；评价列表能加载、切换排序。
- 手机不走日本出口时，补全和图片都正常。
- 服务器没配置或连不上时，消息里写明原因。
- 备份恢复后，FANZA 作品、匹配结果、来源类型和服务器配置都还在。

## 9. N16 验收

- 发现页顶部切到 FANZA：日 / 周 / 月榜前 5 与完整榜单（翻到 100 名为止）、新作和特价横滑都能加载；下拉刷新；资料库里已有的作品标「已有 / 已在资料库」，点开进资料库页。
- 特价条目有折后价、划掉的原价、折扣和截止日；VR 作品在列表里标 VR。
- 搜索 FANZA：关键词能搜到，四种排序能切换，往下滚自动加载下一页。
- 在线作品页：图库、标题、评分行、预览、出演、作品信息、简介、评价都有；加入 / 移出心愿单生效；「在 FANZA 中打开」能跳转。
- 女优页：资料库作品页和在线页点女优都能进；「资料库里 N 部」与 FANZA 上她的作品（翻页）都正确。
- 心愿单：DLsite 与 FANZA 条目左右交错挂在中轴树干两侧，各自保留原比例封面；按番号导入后标为已入库。
- 服务器没配置时，FANZA 发现页提示先去设置。

## 10. 实现时同步更新

AGENTS.md 项目范围；REQUIREMENTS 的定位与 3.1、3.2、3.3；README 功能列表（中英）；使用说明的导入规则和服务器配置（中英）；PLAN 的阶段表与界面方案链接。

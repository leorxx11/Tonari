# FANZA 番号作品接入方案

2026-12-03 定稿，待实现。在现有 DLsite 体系旁边接入 FANZA（DMM 成人动画区）的番号作品：导入、元数据、独立详情页，之后再做发现与账号。界面示意见 [design/fanza-detail.html](design/fanza-detail.html)。

## 1. 范围与分段

| 阶段 | 内容 |
|---|---|
| N15 FANZA 番号作品 | 导入时选类型、番号识别、后台补全元数据、独立详情页、样片、评价、重新匹配 |
| N16 FANZA 发现 | 发现 Tab 加 FANZA：销量榜、新作、搜索、在线作品页、女优作品、待入库 |
| N17 FANZA 账号 | DMM 网页登录、FANZA 收藏夹读写；N16 完成后先验证登录态能否用于 GraphQL 再定 |

每段收尾验收后再进下一段。

**不做**：MGS、FC2、无码等其他站点；FANZA 上只有 DVD 通贩、没有数字版的作品（如 Prestige 的 ABP 系列）；购买与已购库（数字版有 DRM，App 放不了）。

## 2. 数据来源（2026-12-03 实测）

全部走 `https://api.video.dmm.co.jp/graphql`（POST JSON），不登录，请求头带 `Referer: https://video.dmm.co.jp/` 与 `Fanza-Device: BROWSER`，不需要 Cookie。网页本身是 Next.js 空壳，不解析 HTML。查询语句从前端 JS 里取，写死在 App 里。

- **详情** `ContentPageData(id:)`：`ppvContent` 给标题、简介、`makerContentId`（番号）、配信开始日、`makerReleasedAt`、时长（秒）、女优（名字、读音、头像）、片商、厂牌、系列、导演、类型、相关标签、封面、样图、样片、周 / 月排名、收藏数、是否独占；`reviewSummary` 给平均分、总数、1–5 星分布。
- **评价列表** `UserReviews`：按页取，排序有「最有帮助 / 最新 / 评分最高」。
- **搜索与列表** `legacySearchPPV`：`queryWord` 关键词，`floor: AV`，`sort` 取 `SALES_RANK_SCORE` / `DELIVERY_START_DATE` / `RELEASE_DATE` / `REVIEW_RANK_SCORE` / `LOWEST_PRICE`；`facetLimit` 必须 ≥1。结果只有 `id`（cid）和标题等，**没有** `makerContentId`。
- **图片**：封面 `…/{cid}pl.jpg` 为 2184×1468 横版封套（背封 + 书脊 + 正封），`…/{cid}ps.jpg` 为 1032×1468 正封；样图 `…/{cid}jp-{n}.jpg`。图片直接下载，不用 Referer 或 Cookie。
- **样片**：`sample2DMovie.highestMovieUrl` 是带签名的 mp4 链接，每次用时现取，不入库。
- **网络**：需要日本出口。非日本出口下 GraphQL 返回什么还没测，N15 里实测后定报错文案。
- **年龄确认**：只有网页要 Cookie `age_check_done=1`，GraphQL 不需要。

FANZA 前端发布频繁（2026-12-03 取到的构建就是当天打的），GraphQL schema 改了查询就会失败，要重新从前端 JS 里取查询语句。

## 3. 导入

- **导入时选类型**：DLsite 或 FANZA。资料库 ＋ 的本地导入和「浏览」Tab 的远程导入都先选类型；类型记在来源上（`imported_folders.catalog`），重新扫描沿用，不再问。
- **识别规则与现在一样**：所选文件夹本身、子文件夹、孙文件夹，文件夹名含编号即为一部作品，作品内部递归扫描。DLsite 认 `RJ` + 6–8 位数字；FANZA 认番号。
- **番号**：`\d{0,3}[A-Z]{2,6}-\d{3,5}`，不区分大小写，前后不能紧挨字母数字，取文件夹名里第一个。必须有连字符，否则 `hhd800.com@SSIS-001` 会先认出 `HHD800`。存为大写前缀 + 连字符 + 原样数字，例如 `ssis-001` → `SSIS-001`、`3DSVR-0001`、`300MIUM-001`。
- **作品来源**由编号格式区分：`RJ` + 数字为 DLsite，其余为 FANZA。作品表不加类型列。

## 4. 数据模型（迁移 21）

- `imported_folders.catalog TEXT NOT NULL DEFAULT 'dlsite'`
- `works.fanza_content_id TEXT NULL`：匹配到的 cid。刷新不用重搜，手动选择的结果也保留。
- `works.fanza_detail TEXT NULL`：FANZA 独有字段的 JSON（见下）。

与 DLsite 共用的列：

| FANZA | works 列 |
|---|---|
| title / description | title / description_html（纯文本） |
| makerReleasedAt（商品发售日） | release_date |
| actresses 名字 | voice_actors |
| maker | circle_id / circle_name |
| series | series_id / series_name |
| genres | genres_json |
| 封面 pl、样图 | main_image_url / sample_image_urls，缓存到 `images/<番号>/` |
| reviewSummary 平均分 / 总数 | rating / rating_count |
| 收藏数 | wishlist_count |
| 周 / 月排名 | rank_week / rank_month |

`fanza_detail` JSON：配信开始日、时长（秒）、厂牌、导演、内容类型（2D / VR）、相关标签、女优（id、名字、读音、头像地址）、是否独占、评分分布（1–5 星各多少）。女优头像不缓存，在线加载。

资料库的分类复用现有列：女优进「声优」，片商进「社团」，标签、系列照旧。FANZA 作品的卡片、筛选标签与详情页文案显示「女优 / 片商」。分类索引页是否拆开另议。

## 5. 匹配与补全

1. 番号转搜索词：前缀小写 + 数字补零到 5 位（`SSIS-001` → `ssis00001`，`3DSVR-0001` → `3dsvr00001`）。带连字符的番号搜不到。
2. `legacySearchPPV` 搜索，得到候选 cid。搜索是模糊匹配：`abp00001` 返回 SDABP-001 和 MABP-001。
3. 逐个取 `ContentPageData`，只留 `makerContentId` 与番号前缀相同、数字相等、没有后缀的（排除 `MIDV-001ai` 这类）。
4. 多部命中时取配信开始日最新的，写 `fanza_content_id`，再按第 4 节写入。
5. 没有命中：写消息「FANZA 上没有 SSIS-001 的数字版」，作品照常可播放。

同一番号可能对应不同作品（实测 `MIDV-001` 有 2021 年 `midv00001` 和 2009 年 `48midv00001`），程序无法判断用户要哪部，所以详情页 ⋯ 提供「重新匹配」：列出全部命中的候选（封面、标题、cid、配信日、女优），选中后改写 cid 并刷新元数据与图片。

后台补全、手动刷新（元数据 / 图片 / 统计）、全库统计更新、串行节奏、每次启动最多尝试两次，都沿用 `MetadataEnrichment` 与 `EnrichmentQueue` 的现有流程，按作品来源分派到 DLsite 或 FANZA。

翻译沿用：标题与简介可用 LLM 翻译，提示词去掉「DLsite」字样；原文 / 译文随详情页整页开关。

## 6. 作品详情页

FANZA 作品用独立的详情页，区块与顺序照 FANZA 手机版作品页，把购买区换成本地播放区：

| FANZA 手机版 | Tonari |
|---|---|
| 封套（定高，两侧模糊铺满）+ 样片播放键 | 同；样片全屏播放 |
| 独占 / 配信前等标签，标题（两行折叠） | 同 |
| 评分（条数）· 第一位女优 + 「全部」· 收藏人数 · 排名 | 同 |
| 样图横滑（约 3.5 张） | 同，点开全屏看图 |
| 画质选择、价格、购买、加购物车、收藏 | **播放区**：继续播放 / 从头播放、视频文件列表、全部文件、离线下载进度 |
| 通贩链接、视听设备 | 不做 |
| 商品コメント | 作品介绍（折叠 3 行） |
| 商品情報表 | 作品信息表，行序照原版：类型（含相关标签）、出演、系列、片商、厂牌、导演、配信开始、发售日、时长、内容类型、FANZA 编号、品番 |
| 出演者卡片 + 该女优作品横滑 | 女优卡片（头像、名字、读音）；作品横滑在 N16 做 |
| 「买了这部的人还买了」、最近看过 | 不做 |
| 用户评价：平均分、分布、排序、列表 | 同，评价列表在线加载 |
| 面包屑、广告、分享 | 不做 |

顶栏：返回、番号、♡ 收藏、⋯（加入分组 · 重新匹配 · 在 FANZA 中打开 · 刷新元数据 / 图片 / 统计 · 显示原文 / 译文 · 下载到本机 · 重新扫描 · 移除）。

类型、标签名是 FANZA 给的日文，原样显示，不翻译。作品信息表的行标签用中文（类型、出演、系列、片商、厂牌、导演、配信开始、发售日、时长、内容类型、FANZA 编号、品番）。

资料库卡片仍是 4:3，FANZA 封面用 `pl` 填充裁切（两边各裁约 5%）。

## 7. N16 / N17 要点

- **发现**：发现 Tab 顶部切换 DLsite / FANZA。销量榜 `SALES_RANK_SCORE`、新作 `DELIVERY_START_DATE`、搜索 `queryWord` 都已实测可用；日 / 周 / 月排行（`ContentRankingPage`）、特价（`FloorTopAllSale`）、女优作品未测。在线作品页复用 N15 的详情页，未入库时不显示播放区；待入库复用 `wanted_works`。
- **账号**：DMM 网页登录（WebView，App 不碰密码，只存 Cookie），收藏夹读 `BookmarkContentList`、写 `AddBookmarkContent` / `DeleteBookmarkContent`。登录态怎么带进 GraphQL 还没验证。

## 8. N15 验收

- 本地选 FANZA 导入含 `SSIS-001`、`START-190`、`MIDV-001`、`ABP-001` 文件夹的目录：前三部补全成功（START-190 匹配到 `1start00190`，MIDV-001 匹配到 2021 年那部）；ABP-001 写一条「没有数字版」消息，仍能播放。
- MIDV-001 用「重新匹配」换成 2009 年那部，重启后保持。
- 115 / WebDAV 目录按 FANZA 类型导入同样识别；重新扫描不再问类型。
- 详情页各区块与 FANZA 网页一致；样片全屏播放；评价列表能加载、切换排序。
- 手机不走日本出口时，补全失败给出明确原因。
- 备份恢复后 FANZA 作品、匹配结果与来源类型都在。

## 9. 实现时同步更新

AGENTS.md 项目范围；REQUIREMENTS 定位、3.1、3.2、3.3；README 功能列表（中英）；使用说明的导入规则（中英）；PLAN 的阶段表与界面方案链接。

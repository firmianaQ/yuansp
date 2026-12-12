# YSP-v2 开放源协议规范与旧版协议迁移指南

**YSP-v2（YuanSP Source Protocol v2）** 是猿视频定义的完全独立于客户端主体的开放媒体源描述协议。所有协议模型均以 `packages/ysp_protocol` 中的 Dart 定义与 `sources/schema/*.schema.json` 为准。

---

## 1. 源清单顶层模型（`SourceManifest`）

每个视频源对应一个独立 JSON 文件（推荐以 `.ysp.json` 结尾），完整字段如下：

| 字段名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :---: | :--- | :--- |
| `id` | `string` | 是 | - | 全局唯一标识符，匹配正则 `^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$`（2~64 位） |
| `name` | `string` | 是 | - | 展示给终端用户的源名称 |
| `version` | `string` | 是 | - | 遵循 SemVer 语义化版本规范，例如 `2.0.0`、`2.1.0-beta.1` |
| `protocolVersion` | `string` | 否 | `"2.0"` | 协议版本，v2 源为 `"2.0"`，旧版兼容源为 `"1.0"` |
| `author` | `string` | 否 | `""` | 源作者昵称或 GitHub 用户名 |
| `description` | `string` | 否 | `""` | 源简介、片库范围或替换说明 |
| `icon` | `string?` | 否 | `null` | 源图标 URL |
| `homepage` | `string?` | 否 | `null` | 源所在开源仓库或项目主页链接 |
| `tags` | `string[]` | 否 | `[]` | 源商店筛选标签，如 `["开源电影", "HLS"]` |
| `nsfw` | `bool` | 否 | `false` | 限制级标记；社区公开源仓库必须保持 `false` |
| `engineType` | `enum` | 是 | `"catalog"` | 执行引擎类型：`catalog` / `cms` / `rule` / `js` / `legacyJsV1` |
| `capabilities` | `enum[]` | 否 | `[]` | 源声明具备的能力标签集合（见下表） |
| `config` | `object` | 条件必填 | `{}` | 引擎专属配置对象（`catalog` / `cms` / `rule` 必填其关键字段） |
| `scriptCode` | `string?` | 条件必填 | `null` | `js` / `legacyJsV1` 引擎使用的内联 JavaScript 代码 |
| `scriptUrl` | `string?` | 条件必填 | `null` | `js` / `legacyJsV1` 引擎使用的远程脚本 URL（与 `scriptCode` 二选一必填） |
| `updateUrl` | `string?` | 否 | `null` | 源清单自身的更新地址（通常指向 GitHub Raw `.ysp.json`） |
| `sha256` | `string?` | 否 | `null` | 64 位十六进制 SHA-256 摘要，用于防篡改校验 |
| `minAppVersion` | `string?` | 否 | `null` | 要求的最低客户端 SemVer 版本号 |
| `headers` | `Map<string,string>` | 否 | `{}` | 该源所有网络请求默认附加的 HTTP 请求头 |

### 1.1 能力标签枚举（`SourceCapability`）

| 枚举值 | 含义 | 客户端联动行为 |
| :--- | :--- | :--- |
| `home` | 支持首页分类与推荐流 | 在首页源切换下拉框展示并拉取 `loadHomeTabs` |
| `search` | 支持站内关键词搜索 | 加入全局跨源并发聚合搜索调度队列 |
| `filter` | 支持多维筛选条件 | 在分类页渲染年份/地区/排序筛选芯片栏 |
| `detail` | 支持长视频多线路详情页 | 点击卡片优先打开影院详情与多线路选集页 |
| `play` | 支持播放地址解析 | 允许触发 `resolvePlayStream` 并启播 |
| `shortFeed` | 支持竖屏沉浸短视频流 | 点击短视频卡片直接打开上下滑全屏播放器 |
| `danmaku` | 支持弹幕加载 | 播放器启用弹幕控制条并拉取弹幕轨道 |
| `creator` | 支持创作者主页 | 点击作者头像或昵称可跳转 `CreatorProfile` 作品集页 |
| `download` | 允许离线缓存下载 | 在详情页与播放页开放 M3U8/MP4 缓存队列入口 |
| `sniff` | 支持网页视频地址嗅探 | 当直链为空且存在 `SniffSpec` 时触发无头嗅探兜底 |

---

## 2. 仓库索引模型（`RepositoryManifest`）

托管于 GitHub 或静态站点的索引文件（如 `sources/registry/index.json`）：

```json
{
  "id": "yuansp.official.demos",
  "name": "猿视频官方开源示例仓库",
  "description": "仓库简介",
  "author": "yuansp",
  "homepage": "https://github.com/yuansp/yuansp",
  "updatedAt": "2026-12-06T00:00:00Z",
  "mirrors": [
    "https://mirror.ghproxy.com/",
    "https://ghfast.top/"
  ],
  "sources": [
    {
      "id": "demo.blender.cinema",
      "name": "Blender 开源影院",
      "version": "2.0.0",
      "engineType": "catalog",
      "url": "demos/blender-open-movies.ysp.json",
      "sha256": "<64位小写SHA-256>",
      "tags": ["开源电影"],
      "nsfw": false,
      "capabilities": ["home", "search", "detail", "play"]
    }
  ]
}
```

---

## 3. 内容与分页数据模型

### 3.1 分类 Tab 与筛选器（`CategoryTab` / `FilterGroup`）

- `CategoryTab`: `{ id, title, target: PageTarget, filters: FilterGroup[], layoutHint }`
- `FilterGroup`: `{ key, label, defaultValue?, options: [{ label, value }] }`
- `PageTarget`: `{ type, id, title?, extra? }`（常用 `type`：`homeTabs` / `home` / `category` / `search` / `tag` / `creator` / `detail`）

### 3.2 分页结果与分区（`ContentPage` / `ContentSection`）

- `ContentPage`:
  - `sections`: `ContentSection[]`
  - `hasMore`: `bool`
  - `nextPage`: `int?`
  - `filters`: `FilterGroup[]`（动态筛选条件）
  - `searchOnlyHint`: `bool`（为 `true` 时提醒 UI 该源无首页流、引导用户直接搜索）
- `ContentSection`:
  - `id`: `string`
  - `title`: `string?`（为空时不渲染标题头）
  - `layoutHint`: `posterGrid | landscapeGrid | waterfall | bannerCarousel | horizontalRail | shortFeed | compactList`
  - `moreTarget`: `PageTarget?`
  - `items`: `MediaItem[]`
  - `cacheTtlSec`: `int`（默认 `0` 表示不缓存）

### 3.3 媒体卡片条目（`MediaItem`）

支持长视频与短视频统一表达：
- 必填：`id`、`sourceId`、`title`
- 展示元信息：`subtitle`、`summary`、`cover`（`MediaResource`）、`aspectRatio`（瀑布流使用）、`badge`、`score`、`durationSec`、`durationText`、`likeCount`、`updatedAt`
- 互动跳转：`tags`（字符串或 `PageTarget` 列表）、`creatorId`、`creatorName`、`creatorAvatar`、`hasCreatorPage`、`detailTarget`、`nextTarget`
- 播放与行为：`playStream`（若已内嵌则无需二次详情请求）、`canDownload`、`isShortVideo`、`extra`

---

## 4. 详情、线路、流与解密模型

### 4.1 详情与多线路（`VideoDetail` / `PlayRoute` / `EpisodeItem`）

- `VideoDetail`：`id`, `sourceId`, `title`, `cover`, `score`, `year`, `region`, `tags`, `actors`, `directors`, `summary`, `remarks`, `originName`, `originUrl`, `routes: PlayRoute[]`, `recommendations: MediaItem[]`, `danmakuUrl`
- `PlayRoute`：`id`, `name`, `episodes: EpisodeItem[]`
- `EpisodeItem`：`id`, `title`, `stream?: PlayableStream`, `durationSec?`, `index`

### 4.2 可播放流与资源（`PlayableStream` / `MediaResource`）

`PlayableStream` 支持简写字符串或完整结构化对象：
- `url`: 主播放链接（需要嗅探时可为空串，由 `sniff` 接管）
- `format`: `auto | hls | mp4 | dash | flv`
- `quality`: 清晰度标签，如 `1080P`、`720P`、`4K`
- `headers`: 播放器向 CDN 拉流时必须携带的请求头（通过本地代理透传）
- `subtitles`: `SubtitleTrack[]`（`{ label, language, url, format: "vtt"|"srt"|"ass" }`）
- `danmakuUrl`: 弹幕接口地址
- `decrypt`: `MediaDecryptSpec`（`{ algorithm: "none"|"xor"|"aesCbc"|"aesEcb"|"mp4Cenc", key?, iv?, byteLength: -1, headerMagicCheck: true }`）
- `sniff`: `SniffSpec`（`{ pageUrl, urlPattern, headers, timeoutMs }`）
- `ttlSeconds`: 链接有效时长（秒），客户端自动避免永久缓存有时效签名的地址
- `alternatives`: `PlayableStream[]`（同集下的多清晰度备选流）

### 4.3 弹幕与错误码（`DanmakuItem` / `YspErrorCode`）

- `DanmakuItem`：`{ timeSec, text, colorHex: "#FFFFFF", mode: "scroll"|"top"|"bottom" }`
- `YspErrorCode`：10 个标准错误枚举：`networkTimeout`、`networkUnreachable`、`schemaInvalid`、`checksumMismatch`、`scriptError`、`scriptTimeout`、`parseError`、`unsupportedEngine`、`notFound`、`cancelled`。

---

## 5. 与旧版安卓 `lib-model` 协议逐项迁移对照表

旧版安卓插件协议强依赖 19 个同步阻塞 JavaScript 函数与拼接 URL 黑魔法；YSP-v2 已全面升级为声明式模型与异步沙盒：

| 旧版安卓 `lib-model` 接口/约定 | 问题与局限 | YSP-v2 协议对应升级方案 | 兼容垫片处理 |
| :--- | :--- | :--- | :--- |
| `getModuleConfig()` | 混杂版本号与中文名，字符串全等比较版本 | 顶层 `SourceManifest` 标准 JSON 字段 + `SemVer` 严格比对 | `legacyJsV1` 自动提取 `mid`/`moduleName` |
| `initModel(initJson)` | 必须每次冷启动同步阻塞初始化 | 仅在需要时按 `config` 懒初始化，无全局阻塞 | 垫片自动触发并注入初始字典 |
| `getHomeList()` / `getCommonList()` | 返回结构不统一，混用 `videoId`/`info`/`durationStr` | `loadHomeTabs()` + `loadSectionPage()` 返回标准 `ContentPage` | `MediaItem.fromJson` 兼容 `videoId`/`info` |
| `getSearchList(keyword, page)` | 无并发聚合能力、无空首页提示 | `search()` + 引擎并发 `aggregateSearch()` 流式吐出 + `searchOnlyHint` | 垫片将旧列表转为 `ContentSection` |
| `getVideoDetail(id)` | 线路/剧集结构脆弱，无关联推荐和外挂字幕 | `loadVideoDetail()` 返回 `VideoDetail`（`routes` + `recommendations`） | 兼容 `detail`/`infoShort`/`vid` 字段别名 |
| `getVideoPlayUrl(vid)` | 无法表达有效期 TTL 与备选清晰度 | `resolvePlayStream()` 返回 `PlayableStream`（含 `ttlSeconds` 与 `alternatives`） | 兼容 `playerUrl` 字段别名 |
| `getUserInfo(uid)` | 与具体站点强耦合 | 标准 `CreatorProfile`（`avatar`、`banner`、`followerCount` 等） | 兼容 `intro`/`fanCount`/`focusCount` |
| `ItemStyleConfig`（24 项像素配置） | 源脚本侵入 UI 布局，平板与桌面端严重错位 | 7 种语义化 `LayoutHint`，客户端按视口断点自适应渲染 | 未声明时默认映射 `posterGrid` |
| URL 拼接 `?headers=...&encrypt=1` | 特殊字符转义易出错、扩展性差 | 结构化 `MediaResource` 与 `MediaDecryptSpec` | 仅建议迁移为结构化对象 |
| 同步 HTTP 与逐字节 JS 图片解密回调 | 阻塞 V8 与主线程，导致滑动掉帧和 ANR | 异步 `ysp.httpGet` / `ysp.httpRace` + 本地 Isolate `MediaDecryptor` | 旧版 JS 在独立线程池隔离运行 |
| 全局共享存储 / 内存变量 | 多个源之间可能互相污染缓存 Key | 按 `sourceId::key` 物理隔离的 `SourceKvEntries` 表 | 删除源时自动清理隔离 KV |

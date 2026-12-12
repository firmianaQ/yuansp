# YSP-v2 协议参考

[文档目录](README.md) · [编写第一个源](SOURCE_AUTHORING.md) · [仓库分发](GITHUB_DISTRIBUTION.md) · [旧版迁移](#从旧版脚本迁移)

源清单描述一个可安装的视频源，仓库索引列出多个清单及其下载地址。编辑 JSON 时参考 [Schema](../sources/schema/)，应用解析行为见 [Dart 数据模型](../packages/ysp_protocol/lib/src/models/)和[清单校验器](../packages/ysp_protocol/lib/src/validation/manifest_validator.dart)。字段可解析不代表当前平台实现了该功能。

## 源清单

[SourceManifest](../packages/ysp_protocol/lib/src/models/source_manifest.dart) 对应一份 `.ysp.json`。[源清单 Schema](../sources/schema/source.schema.json) 要求提供 `id`、`name`、`version`、`engineType`，执行器还需要相应的配置或脚本。下表中的可空类型表示 Dart 模型允许缺省，编写 JSON 时可以省略未使用的可选字段。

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
| `tags` | `string[]` | 否 | `[]` | 清单分类标签，如 `["开源电影", "HLS"]` |
| `nsfw` | `bool` | 否 | `false` | 限制级标记，公开示例保持 `false` |
| `engineType` | `enum` | 是 | - | 可选值为 `catalog` / `cms` / `rule` / `js` / `legacyJsV1` |
| `capabilities` | `enum[]` | 否 | `[]` | 源声明具备的能力标签集合（见下表） |
| `config` | `object` | 条件必填 | `{}` | 引擎专属配置对象（`catalog` / `cms` / `rule` 必填其关键字段） |
| `scriptCode` | `string?` | 条件必填 | `null` | `js` / `legacyJsV1` 引擎使用的内联 JavaScript 代码 |
| `scriptUrl` | `string?` | 条件必填 | `null` | `js` / `legacyJsV1` 引擎使用的远程脚本 URL（与 `scriptCode` 至少提供一个） |
| `updateUrl` | `string?` | 否 | `null` | 源清单自身的更新地址（通常指向 GitHub Raw `.ysp.json`） |
| `sha256` | `string?` | 否 | `null` | 可选的 64 位十六进制摘要。订阅安装使用索引条目中的摘要 |
| `minAppVersion` | `string?` | 否 | `null` | 要求的最低客户端 SemVer 版本号 |
| `headers` | `Map<string,string>` | 否 | `{}` | 源级 HTTP 请求头，具体使用方式取决于执行器 |

### 能力声明

`capabilities` 是不重复的字符串数组。只声明实际可用的能力，客户端还会结合具体数据和播放器支持情况决定可用操作。

| 枚举 | 用途 |
| --- | --- |
| `home`、`filter`、`search` | 分类与首页、筛选、关键词搜索 |
| `detail`、`play`、`download` | 作品详情和选集、解析播放流、允许缓存 |
| `shortFeed`、`creator` | 短视频流、创作者主页 |
| `danmaku`、`sniff` | 弹幕、页面媒体地址探测 |

面向公开索引的 `catalog` 需要在 `config` 里提供 `tabs`、`sections`、`items` 数组之一，或 `catalogUrl`、`m3uUrl` 之一。`cms` 需要 `apiBase`，`rule` 至少提供 `home` 或 `search` 对象。脚本引擎从顶层读取 `scriptCode` 或 `scriptUrl`。详见[引擎选择与示例](SOURCE_AUTHORING.md#选择引擎)。

## 仓库索引

[RepositoryManifest](../packages/ysp_protocol/lib/src/models/repository_manifest.dart) 对应 [index.json](../sources/registry/index.json)。[索引 Schema](../sources/schema/repository.schema.json) 区分以下两层字段。

| 位置 | 必填字段 | 常用可选字段 |
| --- | --- | --- |
| 仓库 | `id`、`name`、`sources` 数组 | `description`、`author`、`homepage`、`updatedAt`、`mirrors` |
| `sources[]` 条目 | `id`、`name`、`version`、`engineType`、`url` | `sha256`、`icon`、`description`、`tags`、`nsfw`、`capabilities` |

每个条目对应一份清单。`url` 可以是绝对地址或相对于索引文件的路径。生成器还会写入 ISO 8601 时间戳和清单原始字节的 SHA-256。客户端默认核验条目提供的摘要。注意[发布目录与相对路径](GITHUB_DISTRIBUTION.md#发布可订阅的地址)，不要把整个索引作为单个视频源导入。

## 分类、分页与媒体卡片

以下结构定义在 [content_models.dart](../packages/ysp_protocol/lib/src/models/content_models.dart)。分类的 `target` 用来请求一页内容，页面由多个分区组成，分区中每条 `MediaItem` 对应一张卡片。

| 对象 | 字段及约定 |
| --- | --- |
| `CategoryTab` | `id`、`title`、`target`、`filters`、`layoutHint` |
| `PageTarget` | `type`、`id`、可选 `title` 和 `extra`。常见目标类型有 `home`、`category`、`search`、`tag`、`creator`、`detail` |
| `FilterGroup` | `key`、`label`、`defaultValue`、`options`，每个选项包含 `label` 与 `value` |
| `ContentPage` | `sections`、`hasMore`、`nextPage`、`filters`、`searchOnlyHint`。最后一页设 `hasMore` 为 `false` |
| `ContentSection` | `id`、`title`、`layoutHint`、`moreTarget`、`items` 和 `cacheTtlSec`，缓存时间默认 0 秒 |

`layoutHint` 支持 `posterGrid`、`landscapeGrid`、`waterfall`、`bannerCarousel`、`horizontalRail`、`shortFeed`、`compactList`。具体排版由客户端根据可用宽度决定。

### MediaItem

- **标识**　提供 `id`、`sourceId`、`title`。同一源中每部作品的 `id` 应唯一且稳定，以便关联历史和收藏。
- **展示**　`subtitle`、`summary`、`cover`、`aspectRatio`、`badge`、`score`、`durationSec`、`durationText`、`likeCount`、`updatedAt`。
- **跳转**　`tags`、`creatorId`、`creatorName`、`creatorAvatar`、`hasCreatorPage`、`detailTarget`、`nextTarget`。
- **播放**　`playStream`、`canDownload`、`isShortVideo` 和扩展对象 `extra`。详情入口通常使用 `detailTarget`，直接播放的卡片可附上 `playStream`。

## 详情、选集和媒体流

`VideoDetail` 用 `id`、`sourceId`、`title` 标识作品。可提供 `cover`、`score`、`year`、`region`、`tags`、`actors`、`directors`、`summary`、`remarks`、`originName`、`originUrl`、`recommendations` 和 `danmakuUrl`。

- `routes[]` 的每个 `PlayRoute` 包含 `id`、`name` 和 `episodes`。
- `episodes[]` 的每个 `EpisodeItem` 包含 `id`、`title`，可附带 `stream`、`durationSec`、`index`。需要动态解析时，脚本通过剧集 ID 查找播放流。
- `CreatorProfile` 包含 `id`、`name`、`avatar`、`bio`、`banner`、`videoCount`、`followerCount` 和 `followingCount`。

[media_models.dart](../packages/ysp_protocol/lib/src/models/media_models.dart) 定义以下媒体对象。

| 对象 | 字段及约定 |
| --- | --- |
| `MediaResource` | `url`、`headers`、`decrypt`，用于封面或头像等资源 |
| `PlayableStream` | `url`、`format`、`quality`、`headers`、`subtitles`、`danmakuUrl`、`decrypt`、`sniff`、`ttlSeconds` 和备选流 `alternatives`。格式提示为 `auto`、`hls`、`mp4`、`dash`、`flv` |
| `SubtitleTrack` | `label`、`language`、`url`、`format` |
| `DanmakuItem` | `timeSec`、`text`、`colorHex`、`mode`。模式为 `scroll`、`top` 或 `bottom` |
| `MediaDecryptSpec` | `algorithm` 可取 `none`、`xor`、`aesCbc`、`aesEcb`、`mp4Cenc`。还可提供 `key`、`iv`、`byteLength`（默认 -1）、`headerMagicCheck`（默认 `true`） |
| `SniffSpec` | `pageUrl`、`urlPattern`、`headers`、`timeoutMs` |

## 从旧版脚本迁移

旧模块可先对照[兼容适配器](../packages/ysp_engine/lib/src/utils/legacy_v1_adapter.dart)检查 `legacyJsV1` 的转换范围。迁移到 `js` 时，按[脚本执行器](../packages/ysp_engine/lib/src/executors/script_js_executor.dart)实际调用的全局函数实现，参数类型和返回值见 [JS 接口表](SOURCE_AUTHORING.md#编写-js-源)。

| 旧版约定 | YSP-v2 写法 |
| --- | --- |
| `getModuleConfig()`、`initModel(initJson)` | 把元数据放在清单顶层，将引擎参数放入 `config`，在需要时初始化脚本状态 |
| 首页与 `getCommonList()` | `getHomeTabs()` 返回分类，`getSectionPage()` 返回 `ContentPage` |
| 搜索列表 | `search()` 返回分区和分页信息 |
| `getVideoDetail()` | 解析 `targetJson`，返回带 `routes[].episodes` 的 `VideoDetail` |
| `getVideoPlayUrl()` | `resolvePlayStream()` 接收剧集 ID 和已有流信息，返回 `PlayableStream` |
| `getUserInfo()` | `getCreatorProfile()` 返回 `CreatorProfile` |

## 错误码

[YspErrorCode](../packages/ysp_protocol/lib/src/errors/ysp_error.dart) 区分网络错误 `networkTimeout`、`networkUnreachable`，清单和完整性错误 `schemaInvalid`、`checksumMismatch`，执行错误 `scriptError`、`scriptTimeout`、`parseError`、`unsupportedEngine`，以及 `notFound`、`cancelled`。具体排查步骤见[验证与排错](SOURCE_AUTHORING.md#验证与排错)。

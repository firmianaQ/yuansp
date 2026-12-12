# 编写第一个 YSP-v2 视频源

[文档目录](README.md) · [协议字段](PROTOCOL_V2.md) · [仓库分发](GITHUB_DISTRIBUTION.md) · [AI 写源工具](../skills/yuansp-source-authoring/README.md)

如果只是连接 WebDAV、Emby、Jellyfin 或 Plex，可以直接在客户端[添加个人媒体库](USER_GUIDE.md#视频源)。需要分享自有片单或接入获授权的接口时，再编写视频源。以下示例中的 `example.org` 是占位域名，试播前请替换为自己的媒体地址。

## 选择引擎

| 已有数据 | `engineType` | 参考资料 |
| --- | --- | --- |
| 固定片单、远程 JSON 或 M3U | `catalog` | [电影片单](../sources/demos/blender-open-movies.ysp.json)、[测试频道](../sources/demos/iptv-sample.ysp.json)、[短视频](../sources/demos/open-shorts-feed.ysp.json) |
| 自建 MacCMS v10 服务 | `cms` | [CMS 模板](../sources/demos/maccms-v10-template.ysp.json) |
| 结构稳定的 JSON 或 HTML 页面 | `rule` | [声明式规则模板](../sources/demos/declarative-rule-template.ysp.json) |
| 多步接口调用或自定义数据转换 | `js` | [脚本接口](#编写-js-源) |
| 维护旧版模块 | `legacyJsV1` | [旧脚本示例](../sources/demos/legacy-v1-compat-sample.js)、[迁移对照](PROTOCOL_V2.md#从旧版脚本迁移) |

## 创建单片片单

把下面的 JSON 保存为 UTF-8 编码的 `my-library.ysp.json`。将 `playStream.url` 换成设备能访问的 MP4 文件地址。`config.items` 中的每个对象对应一张卡片。

```json
{
  "id": "example.library",
  "name": "我的旅行片单",
  "version": "1.0.0",
  "protocolVersion": "2.0",
  "engineType": "catalog",
  "capabilities": ["home", "search", "detail", "play"],
  "config": {
    "items": [
      {
        "id": "trip-001",
        "sourceId": "example.library",
        "title": "湖边日出",
        "playStream": {
          "url": "https://example.org/media/sunrise.mp4",
          "format": "mp4"
        }
      }
    ]
  }
}
```

1. 打开客户端「视频源」→「高级扩展」→「JSON 解析」→「从本地选择文件」，选中清单。点「试运行」检查结果，再点「确认添加」。
2. 切换到「我的旅行片单」，搜索「日出」，打开详情并播放。增加影片时，为每个条目分配不同的 `id`。更新标题或播放链接时保留原来的 `id`，便于关联收藏和观看历史。
3. 需要分类时可使用 `config.tabs` 和 `config.sections`。多线路和选集参照[电影片单中的详情配置](../sources/demos/blender-open-movies.ysp.json)。已有远程片单时，改用 `config.catalogUrl` 指向 JSON，或用 `config.m3uUrl` 指向 M3U 列表。

## 接入 CMS 或声明式规则

对于自建 MacCMS v10 服务，先把 `config.apiBase` 指向实际的采集接口。用能命中的关键词检查搜索，再核实详情里的线路和集数。

```json
{
  "id": "example.cms",
  "name": "我的媒体站",
  "version": "1.0.0",
  "engineType": "cms",
  "capabilities": ["home", "search", "detail", "play"],
  "config": {
    "apiBase": "https://example.org/api.php/provide/vod/"
  }
}
```

使用 `rule` 时，从[完整规则模板](../sources/demos/declarative-rule-template.ysp.json)复制一份，替换源标识、站点地址和请求头。按以下顺序逐项验证，避免列表为空时同时排查详情和播放。

1. 在 `config.home` 或 `config.search` 里设置 `request`，用 `list` 选出条目集合。如果响应是包含 `items` 数组的 JSON 对象，可从 `jsonpath` 和 `$.items[*]` 开始。
2. 在 `fields` 中相对于单个条目映射 `id`、`title`、`cover`。HTML 使用 `css` 选择器和 `attr` 读取属性，需要截取文本时再补充 `regex`。
3. 将列表中的作品 ID 传给详情请求，核对 `routes` 和 `episodes`。用两部不同作品验证详情不会串片，再测试第二页、空结果和最后一页。

## 编写 JS 源

设置 `engineType` 为 `js`。把脚本作为 JSON 字符串写入 `scriptCode`，或在 `scriptUrl` 中提供自己维护的脚本地址。内联脚本可随清单一起校验摘要。客户端使用 QuickJS-NG，不要依赖浏览器 DOM 或 Node.js 模块。

[脚本执行器](../packages/ysp_engine/lib/src/executors/script_js_executor.dart)按以下名称调用全局函数。`targetJson` 和 `filtersJson` 是 JSON 字符串，使用 `JSON.parse` 后再读取字段。页码从 1 开始。返回普通数组或对象，异步操作可使用 `async` / `await`。

| 全局函数 | 返回值 |
| --- | --- |
| `getHomeTabs()` | `CategoryTab[]`，每个分类提供可继续请求的 `target` |
| `getSectionPage(targetJson, page, pageSize, filtersJson)` | `ContentPage`，条目放在 `sections[].items` 中 |
| `search(keyword, page, filtersJson)` | `ContentPage`，空结果也返回分页对象 |
| `getVideoDetail(targetJson)` | `VideoDetail`，剧集放在 `routes[].episodes` 中 |
| `resolvePlayStream(episodeId, existingJson)` | `PlayableStream`，其中 `existingJson` 是已有流的 JSON 字符串或 `null` |
| `getCreatorProfile(creatorId)` | 可选的 `CreatorProfile` |

[JS 片单模板](../sources/demos/script-js-v2-template.ysp.json)用内联数据演示前五个入口。试运行时可搜索「大雄兔」，打开详情并选择「正片」。封面和视频需要联网。改写模板时请更换清单 `id`，并保持条目、详情与剧集之间的标识对应。

下面的片段演示分类与详情请求。它假设接口直接返回符合协议的 `VideoDetail` 对象，完整脚本还须实现所用的其他入口。

```js
async function getHomeTabs() {
  return [{ id: 'trips', title: '旅行', target: { type: 'category', id: 'trips' } }];
}

async function getVideoDetail(targetJson) {
  const { id } = JSON.parse(targetJson);
  const url = 'https://example.org/api/videos/' + encodeURIComponent(id);
  const response = await ysp.httpGet(url, { Accept: 'application/json' });
  if (response.statusCode !== 200) throw new Error('HTTP ' + response.statusCode);
  return JSON.parse(response.body);
}
```

`ysp.httpGet(url, headers)`、`ysp.httpPostJson(url, body, headers)` 和 `ysp.httpPostForm(url, form, headers)` 返回包含 `statusCode`、`body` 的响应对象。`ysp.httpRace(urls, headers)` 返回选中的地址。`ysp.kvGet(key)` 和 `ysp.kvSet(key, value)` 用于按源保存字符串。请勿把私人令牌写入公开脚本。

## 验证与排错

| 检查内容 | 操作 |
| --- | --- |
| 清单格式 | 在编辑器中关联[源清单 Schema](../sources/schema/source.schema.json)。准备入库时按[索引说明](GITHUB_DISTRIBUTION.md#生成与校验索引)生成并核验 |
| 内联 JS | 使用[验证脚本](../skills/yuansp-source-authoring/README.md#验证内联脚本)测试分类、列表、封面、搜索、详情和首集地址。脚本会联网 |
| 客户端播放 | 用「试运行」和实际播放验证分页、搜索、换集、拖动和续播。出现异常时查看「设置」→「运行日志」 |
| `parseError` 或空列表 | 检查接口响应是否仍为预期格式，核对选择器、字段大小写与 `sections[].items` |
| `scriptError` 或 `scriptTimeout` | 核对全局函数名、字符串参数解析、异步请求及循环退出条件 |
| `checksumMismatch` | 检查已发布的清单字节、索引版本和中间缓存是否一致 |

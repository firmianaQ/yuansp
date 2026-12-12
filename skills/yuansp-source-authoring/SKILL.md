---
name: yuansp-source-authoring
description: 将任意视频或短剧网站逆向解析为 猿视频（YuanSP）可离线导入的 YSP-v2 扩展解析源（.ysp.json / .js），支持 QuickJS-NG 沙盒引擎、防盗链请求头、AES/XOR 加密封面解码与 M3U8/MP4 流提取，并提供本地沙盒自动化验证与手机 Download 目录扫描导入指南。当用户提供某个网站域名或页面 URL 要求“做成猿视频源”、“解析某网站接入 App”或询问如何编写/调试/导入解析源时触发。
---

# 猿视频（YuanSP）网站解析源制作与实测验收规范

> **交付格式**　为自有或已获授权的媒体服务生成独立的自包含单文件（推荐 `.ysp.json` 或 `.js`）。客户端支持扫描下载目录、手动选择文件和订阅源仓库。交付单文件时请按文末步骤说明本地导入方式。

---

## 一、网站 5 步快速侦察工作流

拿到用户给出的目标站点 URL（例如 `https://example.com/`）后，按以下顺序逐层抓包侦察，严禁凭空猜测字段或选择器：

1. **抓取首页与分类页（List & Pagination）**
   - 请求首页 `/` 与典型分类页，识别有效内容卡片标签（如 `<article class="drama-card">`），同时留意是否存在**广告占位节点**（如带 `pm-ssp-card`、`data-nosnippet` 或 `推广` 标记的卡片，必须在解析脚本中精准过滤）。
   - 检查分页 URL 规律（如 `/ai-duanju/2/`、`?page=2`、`page/2/`），确认是否存在下一页按钮标记（如 `data-pager-dir="next"`）。
2. **定位真实封面与图片加密协议（Encrypted Cover）**
   - 优先提取 `data-src` / `data-original` / `src`（跳过 `loading.png` / `placeholder` 占位图）。
   - 若图片字节开头不是 `FF D8 FF`（JPEG）、`89 50 4E 47`（PNG）、`52 49 46 46 ... 57 45 42 50`（WEBP），立即排查站点 JS（如 `crypto-image*.js`、`/cdn-config.js`、页面内联配置 JSON）获取实时动态密钥 `key`、`iv`、加密模式（`AES-CBC` / `AES-ECB` / `XOR`）与填充方式。
   - **动态配置禁止硬编码**：若站点存在 `/cdn-config.js` 等配置接口，源脚本应在首次运行时动态抓取并用 `ysp.kvSet` 缓存（例如缓存 1 小时），失效后再自动刷新。
3. **侦察详情页与多集列表（Detail & Episodes）**
   - 请求详情或首集播放页，优先寻找页面内嵌的 **SSR JSON 数据块**（如 `<script id="ninePlayData" type="application/json">`、`__NEXT_DATA__`、`window.__INITIAL_STATE__`），比纯正脆弱 HTML 正则更稳定。
   - 若多集短剧超过首屏分页阈值（如超过 30 集），检查是否需要额外请求分集 API（如 `/videos/{id}/episodes`）补全全部剧集。
4. **抓出播放流 API 与防盗链请求头（Playback & CDN Headers）**
   - 打开浏览器 Network 面板或检索播放页 JS，追踪最终获取 `.m3u8` / `.mp4` 的接口（常见 `GET` 携带 token 参数或 `POST /api/.../playback`）。
   - 记录并原样回传所有必需请求头（如 `Referer`、`Origin`、`x-cdn-auth`、`x-cdn-app`、`User-Agent`）。App 内置 `LocalMediaProxyServer` 会自动重写 `.m3u8` 内所有分片 `.ts` 与 `#EXT-X-KEY` 密钥地址并透传这组 Header。
5. **确认站内搜索接口（Search）**
   - 验证 `/search/?q={keyword}` 或对应 POST 搜索接口返回的 HTML/JSON 结构是否与分类页一致，并注意使用 `encodeURIComponent(keyword)`。

---

## 二、引擎选型决策矩阵

| 场景 | 推荐引擎（`engineType`） | 说明 |
| --- | --- | --- |
| 需动态抓 Key、POST 拿流、合并防盗链 Header、处理 SSR JSON（**绝大多数现代网站**） | **`js`** | 基于全端统一的 QuickJS-NG 引擎，单文件自包含内联 `scriptCode`，兼容性最高 |
| 标准苹果 CMS v10 API（`/api.php/provide/vod/`） | `cms` | 零代码配置即可使用 |
| 纯静态 HTML 正则/CSS 选择器且直出 `.m3u8` 无动态加密 | `rule` | 声明式规则 |
| 静态/本地 M3U 直播单或固定片单 JSON | `catalog` | 零代码片单 |

---

## 三、YSP-v2 `js` 单文件源标准格式

文件名推荐：`<source_slug>.ysp.json`（UTF-8 编码，顶层 JSON 严禁写注释，源码放入字符串字段 `scriptCode` 内）：

```json
{
  "schemaVersion": "2.0",
  "id": "demo.site_name",
  "name": "站点显示名称",
  "version": "1.0.0",
  "protocolVersion": "2.0",
  "author": "author",
  "description": "一句话描述站点内容与引擎特性",
  "tags": ["短剧", "短视频"],
  "nsfw": false,
  "engineType": "js",
  "capabilities": ["home", "search", "detail", "play", "shortFeed"],
  "headers": {
    "Referer": "https://example.com/",
    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
  },
  "scriptCode": "// 所有 JS 解析源码写在这里（注意字符串转义）"
}
```

### 字段与能力说明

- `id` 应唯一且稳定。协议允许 2 至 64 个字符，以英文字母或数字开头，其余字符可使用英文字母、数字、点、下划线和横线。建议使用小写字母并至少取 3 个字符。
- `capabilities`：包含 `search` 时，App 源列表卡片和源发现页顶栏才会显示搜索入口图标；包含 `shortFeed` 时优先适配竖屏沉浸短剧连刷体验。

---

## 四、QuickJS-NG 沙盒宿主 API 与编写避坑手册

`app/` 使用 **QuickJS-NG** 作为五端统一 JavaScript 运行时。编写 `scriptCode` 时务必遵守以下环境边界：

### 1. 可用的异步全局 API（`ysp.*`，全部返回 `Promise`）

- `await ysp.httpGet(url, headers?)` → 返回 `{ statusCode, headers, body, error? }`
- `await ysp.httpPostJson(url, bodyObjOrString, headers?)` → 自动带 `Content-Type: application/json`，返回 `{ statusCode, headers, body, error? }`
- `await ysp.httpPostForm(url, formMap, headers?)` → 自动带 `Content-Type: application/x-www-form-urlencoded`
- `await ysp.httpRace(urlsArray, headers?)` → 多线路并发测速竞速，返回最快连通的 URL 字符串
- `await ysp.kvGet(key)` / `await ysp.kvSet(key, valueString)` → 按当前 `sourceId` 隔离持久化的轻量键值存储（适合缓存动态密钥、Cookie、Session）
- `await ysp.crypto.md5(text)` / `base64Encode(text)` / `base64Decode(text)` / `aesEncrypt(text, key, mode, iv)` / `aesDecrypt(text, key, mode, iv)`
- `await ysp.saveFile(relPath, stringOrByteArray)` → 写入本地媒体代理临时目录并返回 `http://127.0.0.1:<port>/files/...` 可播放地址
- `ysp.log(level, msg)` → 向 App 内「源运行调试日志」输出实时排查信息（`level` 可选 `'info'` / `'warn'` / `'error'` / `'debug'`）

### 2. QuickJS 沙盒严禁踩坑清单

- **没有浏览器环境**：不存在 `window`、`document`、`DOMParser`、`fetch`、`XMLHttpRequest`、`URL`、`URLSearchParams`、`localStorage`、`atob`/`btoa`、`TextEncoder`。
- **HTML 提取**：请使用简洁稳健的正则表达式与字符实体解码函数（处理 `&amp;` / `&quot;` / `&#34;` / `&lt;` / `&gt;` / 空白折行）提取目标块。
- **所有导出函数必须是全局顶层 `async function`**：App 内置 `ScriptJsExecutor` 严格按函数名调用以下 5 个异步函数：`getHomeTabs`、`getSectionPage`、`search`、`getVideoDetail`、`resolvePlayStream`。

---

## 五、5 大标准导出函数契约

### 1. `async function getHomeTabs()`

返回 `CategoryTab[]` 数组：

```json
[
  { "id": "home", "title": "首页推荐", "target": { "type": "home", "id": "/" } },
  { "id": "duanju", "title": "精选短剧", "target": { "type": "category", "id": "/ai-duanju/" } }
]
```

### 2. `async function getSectionPage(targetJson, page, pageSize, filtersJson)`

注意：`targetJson` 与 `filtersJson` 传入可能是 JSON 字符串也可能是已解析对象，脚本开头务必兼容处理：
`var target = typeof targetJson === 'string' ? JSON.parse(targetJson || '{}') : (targetJson || {});`

返回标准 `ContentPage`：

```json
{
  "sections": [
    {
      "id": "list_1",
      "title": "",
      "layoutHint": "posterGrid",
      "items": [
        {
          "id": "3848",
          "title": "作品名称",
          "subtitle": "更新至 35 集 · 9.5分",
          "summary": "作品简介",
          "badge": "热播",
          "score": "9.5",
          "isShortVideo": true,
          "cover": {
            "url": "https://pic.example.com/xxx.jpg",
            "headers": { "Referer": "https://example.com/" },
            "decrypt": {
              "algorithm": "aesCbc",
              "key": "16位UTF8密钥",
              "iv": "16位UTF8向量",
              "byteLength": -1,
              "headerMagicCheck": true
            }
          },
          "detailTarget": { "type": "detail", "id": "3848", "title": "作品名称" }
        }
      ]
    }
  ],
  "hasMore": true,
  "nextPage": 2
}
```

> **加密图片支持说明**：`ysp_proxy` 中的 `MediaDecryptor` 已同时兼容 **PKCS7 填充** 与 **NoPadding（零填充截断）** 的 `AES-CBC` / `AES-ECB` 解密，并支持 `XOR`。只要配置好 `algorithm`、`key`、`iv`（`byteLength: -1` 表示全量解密，`headerMagicCheck: true` 自动放行明文占位图），App 卡片即自动在后台 Isolate 透明还原图片，无需 JS 逐字节参与解密。

### 3. `async function search(keyword, page, filtersJson)`

根据 `keyword` 请求站点搜索页，返回与 `getSectionPage` 完全一致的 `ContentPage` 对象。

### 4. `async function getVideoDetail(targetJson)`

返回标准 `VideoDetail` 对象，App 的沉浸短视频播放器与传统详情页均依赖它拉取全部剧集：

```json
{
  "id": "3848",
  "title": "作品名称",
  "sourceId": "demo.site_name",
  "cover": { "url": "https://example.org/covers/3848.jpg" },
  "summary": "详细剧情简介",
  "routes": [
    {
      "id": "default",
      "name": "默认主线",
      "episodes": [
        { "id": "3848::1", "title": "第 1 集", "durationSec": 65 },
        { "id": "3848::2", "title": "第 2 集", "durationSec": 72 }
      ]
    }
  ]
}
```

> 建议把剧集 `id` 编码为 `作品ID::集号`（例如 `"3848::1"`），这样 `resolvePlayStream(episodeId, existingJson)` 可无状态直接拆出参数发接口，不依赖内存缓存。

### 5. `async function resolvePlayStream(episodeId, existingJson)`

接收选集 `episodeId`（以及可选已有流 `existingJson`），请求真实流地址，返回 `PlayableStream` JSON：

```json
{
  "url": "https://cdn.example.com/video/index.m3u8?auth_key=...",
  "format": "hls",
  "headers": {
    "Referer": "https://example.com/",
    "Origin": "https://example.com",
    "x-cdn-auth": "动态令牌值",
    "x-cdn-app": "162"
  }
}
```

---

## 六、自动化校验与导入手机流程

### 1. 运行本机沙盒全链路自检脚本

写完含内联 `scriptCode` 的 `js` 清单后，**必须**运行校验脚本。使用 Node.js 18 或更新版本，以下命令从仓库根目录执行。脚本会执行源代码并实际请求封面和播放地址，运行前请审阅代码。完整参数见[验证说明](README.md#验证内联脚本)。

```bash
node skills/yuansp-source-authoring/scripts/validate_source.mjs ./my-library.ysp.json
```

交付前确认五个阶段均通过，并核对输出是否符合预期。

1. `getHomeTabs` 返回非空分类。
2. `getSectionPage` 首屏有内容。若 `hasMore` 为真，检查第二页的条目数量。
3. 首张封面可下载，按配置处理后能识别图片文件头。
4. 核对 `search` 的命中数，以及首屏第一条作品的 `getVideoDetail` 结果中是否有剧集。
5. `resolvePlayStream` 返回的首集地址请求成功。对含 `.m3u8` 的 URL，工具还检查响应开头的 `#EXTM3U` 标记。

工具未执行真机解码。交付时请区分脚本检查结果和设备上的实际播放结果。

### 2. 在猿视频中导入文件

1. 将校验通过的文件保存到设备可访问的目录。使用自动扫描时放入系统下载目录。
2. 打开首页右上角 `···` →「视频源」→「高级扩展」。`.ysp.json` 或 `.json` 选「JSON 解析」，独立 `.js` 文件选「JS 脚本」。
3. 点「从本地选择文件」或「扫描视频源」，找到对应文件。在「配置预览」检查并试运行，再点「确认添加」。
4. 返回首页，切换到刚添加的视频源，复核分类、搜索、详情、换集和播放。

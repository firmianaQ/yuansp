# 猿视频（YuanSP）全平台系统架构设计文档

本文档阐述猿视频开源全平台模块化视频聚合框架的 Monorepo 分层拓扑、包间依赖流向、本地 HTTP Range 媒体代理网关原理、多端响应式断点规范、Drift SQLite 数据模型以及与传统单端旧架构的核心对比。

---

## 1. 全仓 Monorepo 架构拓扑

项目采用“协议与内核纯 Dart 化 + 跨平台 UI 单一代码库 + 零私服开放源生态”的四层架构：

```text
yuansp/
├── packages/
│   ├── ysp_protocol/          # 第 1 层：YSP-v2 开放源协议模型、SemVer、错误码与校验器
│   ├── ysp_proxy/             # 第 2 层：纯 Dart 本地 HTTP Range 206 代理与 Isolate 解密器
│   └── ysp_engine/            # 第 3 层：五轨源执行服务契约、GitHub 仓库调度、离线下载与 DLNA 投屏
├── app/                       # 第 4 层：Flutter 五端主应用（Android / iOS / iPadOS / macOS / Windows）
├── sources/                   # 开放源标准 JSON Schema、6+1 合规示例源与索引校验脚本
├── web/                       # 零后端静态 Web 官网、源商店浏览器、可视化源工坊与布局预览
├── server/
│   └── cf-github-proxy/       # 可选 Cloudflare Worker GitHub 白名单边缘加速模板
├── docs/                      # 全套工程与协议中文文档
└── .github/workflows/         # CI 校验、多端打包与发版（ci.yml）及 Pages 部署（pages.yml）
```

### 包间依赖流向（单向无环）

```text
  [sources / web]  ──(开放 JSON / 深链 yuansp://)──▶  [app (Flutter UI + Riverpod + Drift)]
                                                          │
                       ┌──────────────────────────────────┼──────────────────────────────────┐
                       ▼                                  ▼                                  ▼
                [ysp_engine]                       [ysp_proxy]                        [ysp_protocol]
            (执行/下载/GitHub/DLNA)             (Range 206 / 解密)                  (模型 / 校验 / 错误码)
                       │                                  │                                  ▲
                       └──────────────┬───────────────────┘                                  │
                                      └──────────────────────────────────────────────────────┘
```

- `ysp_protocol` 仅依赖标准 `crypto` 与 `meta`，无任何 Flutter UI 或平台通道依赖，可在纯 Dart CLI、单元测试与服务端工具链中独立运行。
- `ysp_proxy` 依赖 `ysp_protocol`，屏蔽底层 `HttpServer` 回环转发与 `MediaDecryptSpec` 字节解密。
- `ysp_engine` 依赖 `ysp_protocol` 与 `ysp_proxy`，向上层 `app` 暴露统一的 `SourceExecutionService`、`GitHubRepoService`、`OfflineDownloadService`、`DlnaCastService` 与 `JsRuntimeBridge` 抽象契约。
- `app` 通过 `app_providers.dart` 中的 Riverpod `Provider` 组装具体实现（`flutter_js` 运行时、`AppDatabase` 持久化、`media_kit` 播放器等）。

---

## 2. 本地 HTTP Range 媒体代理网关原理（`ysp_proxy`）

在传统播放器中，直接把远程地址喂给底层解码器会面临三大难题：**自定义请求头丢失（Referer/Cookie 导致 403）**、**分片或图片字节被轻微加密**、**离线缓存 M3U8 无法直接离线起播**。`LocalMediaProxyServer` 通过在 `127.0.0.1:<随机空闲端口>` 启动轻量级本地回环网关解决上述问题：

1. **静态离线托管与 Range 206 支持（`buildLocalFileUrl` / `registerLocalFile`）**：
   - 离线下载完成后，MP4 或本地化重写后的 `.m3u8` 与 `.ts` 分片存放在沙箱目录，代理服务端解析请求头 `Range: bytes=start-end`，精确返回 `206 Partial Content`、`Content-Range` 与 `Accept-Ranges: bytes`。
   - 让 `media_kit`（libmpv）在拖拽进度条时无需重新缓冲全片，实现本地零延迟快进退。
2. **动态反向代理与实时解密（`buildReverseProxyUrl`）**：
   - 将上游真实 URL、所需 `headers` 与 `MediaDecryptSpec`（`none` / `xor` / `aesCbc` / `aesEcb`）编码为本地回环路由（`http://127.0.0.1:<port>/proxy?...`）。
   - 当媒体字节流经代理时，通过 `MediaDecryptor.decryptBytes()` 在后台 Dart Isolate 中执行高吞吐量解密（支持 `headerMagicCheck` 自动识别已是明文 PNG/JPG/GIF/WEBP 的资源跳过重复处理），避免阻塞 UI 主线程。
3. **HLS 密钥与分片重写**：
   - 支持本地托管解密后的 `EXT-X-KEY` 与重写的相对分片链接，同时在 `App` 生命周期退出时调用 `cleanupTempFiles()` / `dispose()` 释放端口与临时文件。

---

## 3. 多端响应式断点与语义化布局映射规范

YSP-v2 彻底移除了旧版由数据源硬编码卡片宽高、边距、字体大小等 24 项像素级字段的做法，改由数据源声明 **7 种语义化布局提示（`LayoutHint`）**，再由客户端依据当前视口宽度动态映射：

| 屏幕宽度断点 | 设备形态 | 导航外壳形态 | `posterGrid` 列数 | `landscapeGrid` 列数 | `waterfall` 列数 | `bannerCarousel` 视野 |
| :--- | :--- | :--- | :---: | :---: | :---: | :--- |
| `< 600 px` | 手机竖屏 | 底部导航栏 `NavigationBar` | 2 列（2:3） | 1 列（16:9） | 2 列 | 单卡焦点轮播 |
| `600 ~ 1024 px` | 平板 / 折叠屏 / iPad | 侧边 `NavigationRail` | 4 列（2:3） | 2 列（16:9） | 3 列 | 宽幅焦点卡片 |
| `>= 1024 px` | macOS / Windows 桌面宽屏 | 固定展开侧边栏 + 顶部快捷搜索 | 6 列（2:3） | 4 列（16:9） | 4 列 | 双卡并排焦距视图 |

其余布局提示跨端自适应规则：
- `horizontalRail`：横向单行可滚动推荐栏，移动端卡片定宽紧凑排布，桌面端展示更多可见卡片并支持鼠标滚轮/拖拽。
- `shortFeed`：首页列表以 9:16 竖卡展示创作者与点赞热度，点击直接进入全屏上下滑沉浸流；桌面端配合上下方向键与空格键控制播放。
- `compactList`：手机端与平板端采用单列左图右文高密度列表，桌面端自动扩展为双列网格。

---

## 4. 本地 SQLite 数据模型（Drift Schema v1）

`app/lib/core/database/app_database.dart` 基于 `drift` + `drift_flutter` 维护 7 张本地持久化数据表，全部存储在设备本地，不向任何外部服务器上报：

| 数据表名（Dart 类） | 主键（Primary Key） | 核心字段说明 |
| :--- | :--- | :--- |
| `SubscribedRepos` | `url` | `repoId`、`name`、`description`、`mirrorsJson`、`sourceCount`、`enabled`、`lastSyncedAt` |
| `InstalledSources` | `id` | `name`、`version`、`engineType`、`manifestJson`、`repoUrl`、`sha256`、`enabled`、`isHidden`、`sortOrder`、`installedAt`、`updatedAt` |
| `WatchHistories` | `id` (`sourceId::videoId`) | `sourceId`、`videoId`、`title`、`coverUrl`、`episodeId`、`episodeTitle`、`routeIndex`、`positionMs`、`durationMs`、`isShortVideo`、`extraJson`、`updatedAt` |
| `Favorites` | `id` (`sourceId::videoId`) | `sourceId`、`videoId`、`title`、`coverUrl`、`subtitle`、`score`、`isShortVideo`、`pinned`、`extraJson`、`createdAt` |
| `SearchHistories` | `keyword` | `keyword`、`searchedAt` |
| `DownloadRecords` | `taskId` | `sourceId`、`videoId`、`episodeId`、`title`、`episodeTitle`、`coverUrl`、`sourceUrl`、`localPath`、`status`、`progress`、`downloadedBytes`、`totalBytes`、`totalSegments`、`completedSegments`、`errorMessage`、`createdAt`、`updatedAt` |
| `SourceKvEntries` | `cacheKey` (`sourceId::key`) | `sourceId`、`entryKey`、`entryValue`、`updatedAt`（删除源时在事务中自动级联清理） |

此外，应用偏好设置（主题模式、长按快进倍率、滑屏灵敏度、跳过片头片尾秒数、弹幕字号/透明度/区域、最大并发下载数、GitHub 首选镜像前缀等）由 `AppSettingsNotifier` 持久化于 `SharedPreferences`（键名 `yuansp_app_settings_v2`），其中的私密源临时解锁状态 `showHiddenSources` 仅保存在内存态，每次重启自动恢复隐藏。

---

## 5. 与旧版传统架构的全面对比

| 维度 | 旧版安卓传统方案 | 猿视频 YSP-v2 现代全平台架构 |
| :--- | :--- | :--- |
| **端覆盖能力** | 仅支持 Android 单端原生 | 一套 Flutter 代码覆盖 Android / iOS / iPadOS / macOS / Windows 五端 |
| **数据源生态** | 依赖固定私有站点后台推送脚本与升级包 | 纯粹零私服设计，基于 GitHub 仓库 + SHA-256 哈希核验 + 镜像容灾 |
| **源协议形态** | 强制编写包含 19 个同步函数的 JS 脚本 | 五轨引擎分级适配：Catalog 零代码 / MacCMS v10 / Rule 声明式 / 异步 JS / Legacy v1 兼容 |
| **JS 运行模型** | 主线程同步阻塞网络请求，容易引发 ANR 卡顿 | QuickJS / JSC 异步 Promise 沙盒（`httpGet` / `httpRace` / `crypto` / 隔离 KV） |
| **媒体解密方式** | 每张图片或分片逐字节回调 JS 钩子，性能损耗巨大 | 声明式 `MediaDecryptSpec`，在本地代理层后台 Isolate 原生批量高速解密 |
| **大屏投屏能力** | 绑定闭源商业投屏 SDK（含体积膨胀与隐私风险） | 纯 Dart 实现的开源 SSDP + UPnP AVTransport DLNA 投屏控制服务 |
| **UI 排版控制** | 源脚本返回 24 项像素级颜色与边距参数 | 仅需声明 7 种语义化 `LayoutHint`，客户端五端按断点自适应渲染 |

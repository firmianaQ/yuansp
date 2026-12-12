# 系统架构

[文档目录](README.md) · [客户端代码入口](../app/README.md#代码入口) · [协议参考](PROTOCOL_V2.md) · [构建与发布](MULTIPLATFORM_BUILD.md)

## 模块边界

[Flutter 客户端](../app/)在本机运行，负责界面、播放器和数据存储。三个 Dart 包通过路径依赖接入，在各自的目录下可以单独运行 `dart test`。

| 模块 | 负责的工作 | 依赖的仓库内模块 |
| --- | --- | --- |
| [ysp_protocol](../packages/ysp_protocol/) | 源清单、仓库索引、分页、播放流、校验和错误类型 | 无 |
| [ysp_proxy](../packages/ysp_proxy/) | 本地 HTTP 服务、Range 请求、媒体转发和资源解密 | `ysp_protocol` |
| [ysp_engine](../packages/ysp_engine/) | 执行视频源、同步仓库、管理下载和 DLNA 投屏 | `ysp_protocol`、`ysp_proxy` |
| [app](../app/lib/) | Riverpod 依赖组装、页面、QuickJS-NG 运行环境、播放与持久化 | 上述三个包 |

[sources](../sources/) 保存 Schema、示例和索引生成器。[web](../web/) 构建独立静态网站和源工坊。[可选 Worker](../server/cf-github-proxy/README.md) 可转发公开 GitHub 资源。运行客户端和局域网控制台都无需部署这些服务。

## 从选源到播放

1. [启动入口](../app/lib/main.dart)读取设置并启动本地媒体服务。[Riverpod 提供者](../app/lib/core/providers/app_providers.dart)把数据库、执行服务和平台实现提供给页面。
2. [本地首页](../app/lib/features/local/presentation/local_player_home_page.dart)通过[设备存储服务](../app/lib/core/storage/device_storage_service.dart)读取文件。视频源从[视频源页](../app/lib/features/sources/presentation/sources_hub_page.dart)添加，订阅仓库则由[仓库服务](../packages/ysp_engine/lib/src/services/github_repo_service_impl.dart)解析索引、下载清单并核验摘要。
3. [执行器](../packages/ysp_engine/lib/src/executors/)将片单、CMS、声明式规则和脚本的结果转换为 `CategoryTab`、`ContentPage`、`VideoDetail` 等协议对象。[网络媒体库执行器](../packages/ysp_engine/lib/src/executors/network_media_source_executor.dart)处理 WebDAV、Emby、Jellyfin、Plex、FTP 等连接。SMB 入口需要配套的 WebDAV 地址来列出媒体。
4. [详情页](../app/lib/features/player/presentation/video_detail_player_page.dart)选择线路和剧集，读取已有的 `PlayableStream` 或请求执行器解析。媒体可直接播放，也可通过代理附加请求头、处理分片或读取缓存。[播放器组件](../app/lib/features/player/widgets/ysp_player_surface.dart)处理手势、快捷键与播放控制。客户端集成了 `video_player` 和 `media_kit`（libmpv）。
5. 观看记录保存作品、线路、剧集与播放位置。排查续播问题时，先检查源更新前后的作品 ID、剧集 ID 和线路顺序，再检查进度写入和恢复。

## 局域网控制台与媒体代理

[LocalMediaProxyServer](../packages/ysp_proxy/lib/src/local_media_proxy_server.dart) 提供本地文件和上游媒体两类访问路径。`buildLocalFileUrl` 用于已注册的文件，支持按字节范围读取。`buildReverseProxyUrl` 用于转发上游请求，可处理请求头和 HLS 播放列表中的资源地址。分享日志时请移除含凭据的地址与请求头。

[应用外壳](../app/lib/app/app.dart)通过 `lanWebConsoleProvider` 接入[控制台请求处理器](../app/lib/core/lan/lan_web_console_handler.dart)。浏览器加载[内嵌页面](../app/lib/core/lan/lan_web_console_html.dart)，向同一客户端请求分类、搜索结果、详情和剧集，播放时同步观看进度。修改此页面后需重启或重新构建客户端，部署 GitHub Pages 不会更新它。

- 应用启动时优先使用 `8801`，实际地址以设置页为准。共享默认开启，服务尝试监听 `0.0.0.0`。关闭后仅监听本机回环地址。
- 控制台只列出已启用且未隐藏的源。临时显示隐藏源只影响客户端界面。请仅在可信网络开启共享，操作与排错见[局域网控制台](USER_GUIDE.md#局域网控制台)。

## 布局与数据存储

源用 `layoutHint` 表达内容布局。[响应式断点](../app/lib/shared/widgets/responsive_breakpoints.dart)按可用宽度区分小于 600、600 至不足 1100、1100 及以上三个区间，单位为 Flutter 逻辑像素。列数还会随可用空间变化。

[AppDatabase](../app/lib/core/database/app_database.dart) 用 Drift 管理 SQLite。修改表结构时请同步检查迁移和[代码生成步骤](../app/README.md#检查与测试)。

| 表 | 主键 | 主要数据 |
| --- | --- | --- |
| `SubscribedRepos` | `url` | 仓库信息、镜像、同步时间 |
| `InstalledSources` | `id` | 完整清单、版本、来源、启用与隐藏状态、排序 |
| `WatchHistories` | `sourceId::videoId` | 线路、剧集、进度与时长，时间单位为毫秒 |
| `Favorites` | `sourceId::videoId` | 作品信息、置顶状态与收藏时间 |
| `SearchHistories` | `keyword` | 关键词和搜索时间 |
| `DownloadRecords` | `taskId` | 剧集、本地路径、下载进度、分片和错误信息 |
| `SourceKvEntries` | `sourceId::key` | 按视频源隔离的键值数据 |

[应用设置](../app/lib/core/settings/app_settings.dart)通过 SharedPreferences 保存，键名为 `yuansp_app_settings_v2`。临时显示隐藏源的 `showHiddenSources` 只保留在内存中。[备份服务](../app/lib/core/backup/backup_restore_service.dart)导出设置、订阅、已安装源、收藏与观看记录，移除设置中的 GitHub 令牌。媒体文件和缓存需另行保管。

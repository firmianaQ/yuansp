import 'package:ysp_protocol/ysp_protocol.dart';

/// 全局路由路径常量（以本地视频播放与本地导入源为核心）。
abstract final class AppRoutePaths {
  /// 本地视频主屏。
  static const String home = '/';

  /// 解析源管理中心（仅支持本地下载目录扫描或选取本地文件导入）。
  static const String sources = '/sources';

  /// 我的空间（亮暗主题切换、历史、收藏、离线缓存、备份与设置）。
  static const String mine = '/mine';

  /// 单个解析源短视频流与发现主页。
  static const String sourceFeed = '/source-feed';

  /// 本地导入源预览与试跑确认页。
  static const String sourcePreview = '/source-preview';

  /// 离线缓存任务管理页。
  static const String downloads = '/downloads';

  /// 观看历史与收藏列表页。
  static const String library = '/library';

  /// 应用偏好设置页。
  static const String settings = '/settings';

  /// 长视频多线路详情播放页（兼容保留）。
  static const String detail = '/detail';

  /// Windows 剧集预览，不自动打开播放器。
  static const String windowsSeries = '/windows-series';

  /// 核心抖音式全屏竖滑短视频沉浸播放页（同时支持本地视频与远程源队列）。
  static const String shortFeed = '/short-feed';

  /// 二级标签 / 分类 / 专题列表页。
  static const String tag = '/tag';

  /// 创作者个人主页与作品集。
  static const String creator = '/creator';

  /// 已安装解析源站内及跨源聚合搜索页。
  static const String search = '/search';

  /// YSP 源本地源码查看与微调编辑页。
  static const String sourceEditor = '/source-editor';

  /// 源运行时实时日志控制台。
  static const String sourceLogs = '/source-logs';

  /// 自定义流媒体直链播放页。
  static const String directPlay = '/direct-play';

  /// 本地视频浏览器别名路由（兼容跳转）。
  static const String localVideos = '/local-videos';
}

/// 单个解析源沉浸发现页传参。
class SourceFeedRouteArgs {
  const SourceFeedRouteArgs({
    required this.source,
    this.startInImmersive = false,
  });

  /// 所属解析源清单。
  final SourceManifest source;

  /// 是否直接进入上下滑沉浸模式。
  final bool startInImmersive;
}

/// 本地源文件导入预览与试跑传参。
class SourceImportPreviewArgs {
  const SourceImportPreviewArgs({
    required this.manifest,
    required this.rawContent,
    this.filePath,
    this.isExistingSource = false,
  });

  /// 预解析出的源清单。
  final SourceManifest manifest;

  /// 原始文件内容。
  final String rawContent;

  /// 来源本地路径。
  final String? filePath;

  /// 是否为编辑/查看已安装源。
  final bool isExistingSource;
}

/// 长视频详情播放页传参。
class DetailRouteArgs {
  const DetailRouteArgs({
    required this.source,
    required this.target,
    this.item,
    this.initialEpisodeId,
    this.initialRouteIndex,
    this.initialPositionMs,
    this.windowsSeriesPlayback = false,
    this.preloadedSeries,
  });

  /// 所属源清单。
  final SourceManifest source;

  /// 详情页请求锚点。
  final PageTarget target;

  /// 原始列表条目。
  final MediaItem? item;

  /// 断点续播指定的剧集 ID。
  final String? initialEpisodeId;

  /// 断点续播指定的线路索引。
  final int? initialRouteIndex;

  /// 断点续播起始毫秒位置。
  final int? initialPositionMs;

  /// Windows 长剧入口：要求准确续播并使用桌面键位。
  final bool windowsSeriesPlayback;

  /// 已由剧集详情页加载的协议数据，避免选择后重复请求。
  final VideoDetail? preloadedSeries;
}

/// 短视频上下滑沉浸流播放页传参（同时服务本地文件队列与远程解析源队列）。
class ShortFeedRouteArgs {
  const ShortFeedRouteArgs({
    this.source,
    required this.items,
    this.initialIndex = 0,
    this.moreTarget,
    this.isLocalFeed = false,
    this.initialPositionMs = 0,
    this.initialEpisodeId,
    this.preloadedDetail,
  });

  /// 所属源清单；本地播放队列为 null 时自动使用默认本地源标识。
  final SourceManifest? source;

  /// 视频队列。
  final List<MediaItem> items;

  /// 起始播放索引。
  final int initialIndex;

  /// 触底加载更多时使用的分页锚点。
  final PageTarget? moreTarget;

  /// 是否为本地设备视频队列。
  final bool isLocalFeed;

  /// 首条视频续播起始毫秒数。
  final int initialPositionMs;

  /// 初始指定的剧集 ID（供从下载管理分集点击或续播时直接定位）。
  final String? initialEpisodeId;

  /// 预装载的剧集详情（供离线模式下无需网络即可呈现分集选集与连播）。
  final VideoDetail? preloadedDetail;
}

/// 二级标签 / 专题列表页传参。
class TagListRouteArgs {
  const TagListRouteArgs({
    required this.source,
    required this.target,
    this.isSandboxPreview = false,
  });

  /// 所属或试运行中的源清单。
  final SourceManifest source;

  /// 目标页面锚点。
  final PageTarget target;

  /// 是否属于免保存沙盒试运行模式。
  final bool isSandboxPreview;
}

/// 创作者个人作品页传参。
class CreatorRouteArgs {
  const CreatorRouteArgs({
    required this.source,
    required this.creatorId,
    this.creatorName,
    this.creatorAvatar,
  });

  /// 所属源清单。
  final SourceManifest source;

  /// 创作者 ID。
  final String creatorId;

  /// 预设展示昵称。
  final String? creatorName;

  /// 预设头像资源。
  final MediaResource? creatorAvatar;
}

/// 源编辑器页面传参。
class SourceEditorRouteArgs {
  const SourceEditorRouteArgs({
    this.initialManifest,
    this.initialRawContent,
  });

  /// 已有待编辑的源清单。
  final SourceManifest? initialManifest;

  /// 原始文本内容（JSON / JS）。
  final String? initialRawContent;
}

/// 直链或本地视频独立播放传参。
class DirectPlayRouteArgs {
  const DirectPlayRouteArgs({
    required this.title,
    required this.stream,
    this.subtitle,
  });

  /// 播放标题。
  final String title;

  /// 流配置对象。
  final PlayableStream stream;

  /// 副标题信息。
  final String? subtitle;
}

/// 搜索页传参。
class SearchRouteArgs {
  const SearchRouteArgs({
    this.initialKeyword,
    this.initialSourceId,
  });

  /// 预设搜索词。
  final String? initialKeyword;

  /// 若指定则默认按单源模式搜索该源。
  final String? initialSourceId;
}

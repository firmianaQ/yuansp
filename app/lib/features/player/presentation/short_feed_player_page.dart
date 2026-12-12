import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../core/database/app_database.dart';
import '../../../core/downloads/download_models.dart';
import '../../../core/downloads/media_cache_actions.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/window/desktop_window_service.dart';
import '../../../shared/widgets/episode_flow_chips.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../widgets/dlna_cast_sheet.dart';
import '../widgets/player_cover_image.dart';
import '../widgets/player_settings_sheet.dart';
import '../widgets/ysp_player_surface.dart';

/// 极简全屏竖滑短视频沉浸播放页：
/// 去掉右侧拥挤交互柱与全部收藏逻辑，核心交互统一收纳于右下角磨砂菜单，
/// 同时完整支持本地设备视频连刷、解析源短视频与多集短剧连播、离线下载及 DLNA 投屏。
class ShortFeedPlayerPage extends ConsumerStatefulWidget {
  const ShortFeedPlayerPage({super.key, required this.args});

  /// 短视频流路由参数。
  final ShortFeedRouteArgs args;

  @override
  ConsumerState<ShortFeedPlayerPage> createState() =>
      _ShortFeedPlayerPageState();
}

class _ShortFeedPlayerPageState extends ConsumerState<ShortFeedPlayerPage> {
  static const SourceManifest _localFallbackSource = SourceManifest(
    id: 'local.device',
    name: '本地视频',
    version: '1.0.0',
    engineType: SourceEngineType.catalog,
  );

  late PageController _pageController;
  late final YspPlayerController _playerController;
  late final AppDatabase _db;
  late final DesktopWindowService _windowService;

  late List<MediaItem> _items;
  late int _currentIndex;
  final Map<String, PlayableStream> _resolvedStreams = {};
  final Map<String, VideoDetail> _detailCache = {};
  final Map<String, int> _selectedEpIndex = {};
  final Set<String> _historyRestoredItemIds = {};

  bool _miniTopMode = false;
  bool _isDesktopFullscreen = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _resolvingCurrent = false;
  int _nextPage = 2;

  bool _isDraggingProgress = false;
  double _draggingProgressMs = 0.0;

  Timer? _historyFlushTimer;

  SourceManifest get _effectiveSource =>
      widget.args.source ?? _localFallbackSource;

  bool get _isLocal => widget.args.isLocalFeed;

  @override
  void initState() {
    super.initState();
    _db = ref.read(appDatabaseProvider);
    _windowService = ref.read(desktopWindowServiceProvider);
    _isDesktopFullscreen = _windowService.isFullScreen.value;
    _windowService.isFullScreen.addListener(_onDesktopFullScreenChanged);
    _items = List<MediaItem>.from(widget.args.items);
    _currentIndex = _items.isEmpty
        ? 0
        : widget.args.initialIndex.clamp(0, _items.length - 1);
    _hasMore = !_isLocal && widget.args.moreTarget != null;
    _pageController = PageController(initialPage: _currentIndex, keepPage: false);

    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    _playerController = YspPlayerController(
      initialSettings: settings,
      onEpisodeEndAutoNext: _handleEpisodeEnded,
    )
      ..setAspectMode(
        settings.preferShortCoverFit
            ? PlayerAspectMode.cover
            : PlayerAspectMode.contain,
      )
      ..setLoopPlay(true);

    _playerController.addListener(_onPlayerTick);
    _historyFlushTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => _saveCurrentProgressSilently(),
    );

    if (_items.isNotEmpty) {
      final firstItem = _items[_currentIndex];
      final preloaded = widget.args.preloadedDetail;
      if (preloaded != null) {
        _detailCache[firstItem.id] = preloaded;
        if (widget.args.initialEpisodeId != null &&
            widget.args.initialEpisodeId!.isNotEmpty &&
            preloaded.routes.isNotEmpty) {
          final eps = preloaded.routes.first.episodes;
          final matchedIdx = eps.indexWhere(
            (e) => e.id == widget.args.initialEpisodeId,
          );
          if (matchedIdx >= 0) {
            _selectedEpIndex[firstItem.id] = matchedIdx;
          }
        }
      }
      _activateItem(
        _currentIndex,
        initialSeekMs: widget.args.initialPositionMs,
        preferredEpisodeId: widget.args.initialEpisodeId,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
      }
    });
  }

  @override
  void dispose() {
    _windowService.isFullScreen.removeListener(_onDesktopFullScreenChanged);
    _windowService.exitFullScreenIfNeeded();
    _windowService.resetTitle();
    _historyFlushTimer?.cancel();
    _saveCurrentProgressSilently();
    _playerController.removeListener(_onPlayerTick);
    _pageController.dispose();
    _playerController.dispose();
    super.dispose();
  }

  PageController _recreatePageControllerForCurrentIndex() {
    final oldController = _pageController;
    _pageController = PageController(
      initialPage: _currentIndex,
      keepPage: false,
    );
    return oldController;
  }

  void _disposeControllerAfterFrame(PageController? controller) {
    if (controller == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller.dispose();
    });
  }

  void _setMiniTopMode(bool enabled) {
    if (_miniTopMode == enabled) return;
    PageController? oldController;
    if (!enabled) {
      // 退出迷你分栏重新挂载 PageView 时，按当前 _currentIndex 重建控制器，
      // 避免切回旧页导致 isCurrent 为 false 而一直显示占位封面
      oldController = _recreatePageControllerForCurrentIndex();
    }
    setState(() => _miniTopMode = enabled);
    _disposeControllerAfterFrame(oldController);
  }

  void _onDesktopFullScreenChanged() {
    final next = _windowService.isFullScreen.value;
    if (mounted && _isDesktopFullscreen != next) {
      PageController? oldController;
      if (next && _miniTopMode) {
        oldController = _recreatePageControllerForCurrentIndex();
      }
      setState(() {
        _isDesktopFullscreen = next;
        if (next && _miniTopMode) {
          _miniTopMode = false;
        }
      });
      _disposeControllerAfterFrame(oldController);
    }
  }

  void _toggleDesktopFullscreen() {
    if (!_windowService.isFullScreen.value && _miniTopMode) {
      _setMiniTopMode(false);
    }
    _windowService.toggleFullScreen();
  }

  void _exitDesktopFullscreen() {
    _windowService.setFullScreen(false);
  }

  void _toggleMiniTopMode() {
    if (_isDesktopFullscreen) {
      _windowService.setFullScreen(false);
    }
    _setMiniTopMode(!_miniTopMode);
  }

  bool get _hasPreviousItem => _currentIndex > 0;

  bool get _hasNextItem => _currentIndex + 1 < _items.length;

  void _goToPreviousItem() {
    if (!_hasPreviousItem) return;
    final target = _currentIndex - 1;
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _activateItem(target);
    }
  }

  void _goToNextItem() {
    if (!_hasNextItem) return;
    final target = _currentIndex + 1;
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _activateItem(target);
    }
  }

  void _syncWindowTitle(MediaItem item, {String? episodeTitle}) {
    final ep = episodeTitle?.trim();
    final safeEp = (ep == null || ep.isEmpty || ep == '本地视频' || ep == '正片')
        ? null
        : ep;
    _windowService.setPlayingTitle(item.title, episodeTitle: safeEp);
  }

  void _onPlayerTick() {
    if (mounted) setState(() {});
  }

  MediaItem? get _currentItem => _items.isNotEmpty
      ? _items[_currentIndex.clamp(0, _items.length - 1)]
      : null;

  List<EpisodeItem> _episodesFor(MediaItem item) {
    final detail = _detailCache[item.id];
    if (detail == null || detail.routes.isEmpty) return const [];
    return detail.routes.first.episodes;
  }

  int _activeEpIdxFor(MediaItem item, List<EpisodeItem> eps) {
    if (eps.isEmpty) return 0;
    return (_selectedEpIndex[item.id] ?? 0).clamp(0, eps.length - 1);
  }

  void _handleEpisodeEnded() {
    final item = _currentItem;
    if (item == null) return;
    final eps = _episodesFor(item);
    final epIdx = _activeEpIdxFor(item, eps);
    // 多集短剧未到最后一集时，自动连播下一集
    if (eps.length > 1 && epIdx + 1 < eps.length) {
      _switchEpisode(item, epIdx + 1);
      return;
    }
    if (_currentIndex + 1 < _items.length) {
      _goToNextItem();
    }
  }

  PlayableStream _buildLocalCachedStream(String localPath) {
    final lower = localPath.toLowerCase();
    final isHls = lower.endsWith('.m3u8') || lower.endsWith('.m3u');
    return PlayableStream(
      url: localPath,
      format: isHls ? StreamFormat.hls : StreamFormat.auto,
    );
  }

  /// 网络离线或远端接口超时时，从本地已完成缓存记录重建离线剧集详情。
  VideoDetail? _buildOfflineDetailFallback(
    MediaItem item,
    OfflineDownloadService downloader,
  ) {
    final tasks = downloader
        .getTasksForMedia(_effectiveSource.id, item.id)
        .where(
          (t) =>
              t.status == DownloadStatus.completed &&
              t.localPath != null &&
              t.localPath!.trim().isNotEmpty &&
              File(t.localPath!).existsSync(),
        )
        .toList();
    if (tasks.isEmpty) return null;

    tasks.sort((a, b) {
      final orderA = extractEpisodeOrder(a.episodeTitle, a.episodeId);
      final orderB = extractEpisodeOrder(b.episodeTitle, b.episodeId);
      if (orderA != null && orderB != null && orderA != orderB) {
        return orderA.compareTo(orderB);
      }
      return a.createdAt.compareTo(b.createdAt);
    });

    return VideoDetail(
      id: item.id,
      sourceId: _effectiveSource.id,
      title: item.title,
      cover: item.cover,
      routes: [
        PlayRoute(
          id: 'offline_cache',
          name: '离线缓存',
          episodes: [
            for (final t in tasks)
              EpisodeItem(
                id: t.episodeId.isNotEmpty ? t.episodeId : t.videoId,
                title: t.episodeTitle.trim().isNotEmpty
                    ? t.episodeTitle.trim()
                    : '正片',
                stream: _buildLocalCachedStream(t.localPath!.trim()),
              ),
          ],
        ),
      ],
    );
  }

  String _sourceIdFor(MediaItem item) {
    return item.sourceId.isNotEmpty ? item.sourceId : _effectiveSource.id;
  }

  Future<void> _toggleFavorite(MediaItem item) async {
    final sourceId = _sourceIdFor(item);
    final key = '$sourceId::${item.id}';
    final added = await _db.toggleFavorite(
      FavoritesCompanion(
        id: drift.Value(key),
        sourceId: drift.Value(sourceId),
        videoId: drift.Value(item.id),
        title: drift.Value(item.title),
        coverUrl: drift.Value(MediaCoverImage.encodeResource(item.cover)),
        subtitle: drift.Value(item.subtitle),
        score: drift.Value(item.score),
        isShortVideo: const drift.Value(true),
        pinned: const drift.Value(false),
        extraJson: drift.Value(jsonEncode(item.toJson())),
        createdAt: drift.Value(DateTime.now()),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(added ? '已收藏《${item.title}》' : '已取消收藏《${item.title}》'),
      ),
    );
  }

  Future<(PlayableStream?, String episodeId, String episodeTitle, bool isOfflineHit, int resumeSeekMs)>
      _resolveItemStream(
    MediaItem item, {
    int? episodeIndex,
    String? preferredEpisodeId,
    int requestedSeekMs = 0,
  }) async {
    final sourceId = _sourceIdFor(item);
    WatchHistory? savedHistory;
    if (episodeIndex == null && _historyRestoredItemIds.add(item.id)) {
      try {
        savedHistory = await _db.getWatchHistory(sourceId, item.id);
      } catch (_) {}
    }

    int resolveResumeSeekMs({String? matchedEpId, String? matchedEpTitle}) {
      if (requestedSeekMs > 0) return requestedSeekMs;
      if (savedHistory == null || savedHistory.positionMs <= 0) return 0;
      if (savedHistory.durationMs > 0 &&
          savedHistory.positionMs >= savedHistory.durationMs - 3000) {
        return 0;
      }
      if (matchedEpId != null && matchedEpId.isNotEmpty) {
        final sameId = savedHistory.episodeId == matchedEpId;
        final sameTitle = matchedEpTitle != null &&
            matchedEpTitle.trim().isNotEmpty &&
            savedHistory.episodeTitle.trim() == matchedEpTitle.trim();
        if (!sameId && !sameTitle) return 0;
      }
      return savedHistory.positionMs;
    }

    if (_isLocal) {
      final localPath = (item.playStream?.url.trim().isNotEmpty ?? false)
          ? item.playStream!.url.trim()
          : ((item.cover?.url.trim().isNotEmpty ?? false)
              ? item.cover!.url.trim()
              : (item.detailTarget?.id ?? item.id));
      final localStream = item.playStream ?? PlayableStream(url: localPath);
      return (localStream, localPath, '本地视频', false, resolveResumeSeekMs());
    }

    final execService = ref.read(sourceExecutionServiceProvider);
    final downloader = ref.read(downloadServiceProvider);
    final settings =
        ref.read(appSettingsProvider).value ?? const AppSettings();
    final preferCache = settings.autoUseOfflineCache;

    // 1. 已显式携带播放流地址的直出短视频（但若有指定 episodeIndex 则先走多集详情逻辑）
    if (item.playStream != null &&
        item.playStream!.url.isNotEmpty &&
        _detailCache[item.id] == null) {
      final seekMs = resolveResumeSeekMs();
      if (preferCache) {
        final localHit = downloader.getCompletedLocalPath(
          _effectiveSource.id,
          item.id,
          episodeId: item.id,
        );
        if (localHit != null) {
          return (_buildLocalCachedStream(localHit), item.id, '正片', true, seekMs);
        }
      }
      final cacheKey = '${item.id}::0';
      if (_resolvedStreams.containsKey(cacheKey)) {
        return (_resolvedStreams[cacheKey], item.id, '正片', false, seekMs);
      }
      final resolved = await execService.resolvePlayStream(
        _effectiveSource,
        episodeId: item.id,
        existing: item.playStream,
      );
      _resolvedStreams[cacheKey] = resolved;
      return (resolved, item.id, '正片', false, seekMs);
    }

    // 2. 带有详情锚点的作品/短剧：拉取剧集列表，支持断网时回退本地已缓存剧集
    var detail = _detailCache[item.id];
    if (detail == null) {
      final target = item.detailTarget ??
          PageTarget(type: 'detail', id: item.id, title: item.title);
      try {
        detail = await execService.loadVideoDetail(_effectiveSource, target);
      } catch (e) {
        final fallback = preferCache
            ? _buildOfflineDetailFallback(item, downloader)
            : null;
        if (fallback == null) rethrow;
        detail = fallback;
      }
      _detailCache[item.id] = detail;
    }

    final eps = detail.routes.isNotEmpty
        ? detail.routes.first.episodes
        : const <EpisodeItem>[];
    if (eps.isEmpty) {
      final seekMs = resolveResumeSeekMs();
      if (preferCache) {
        final localHit = downloader.getCompletedLocalPath(
          _effectiveSource.id,
          item.id,
          episodeId: item.id,
        );
        if (localHit != null) {
          return (_buildLocalCachedStream(localHit), item.id, '正片', true, seekMs);
        }
      }
      final fallback = await execService.resolvePlayStream(
        _effectiveSource,
        episodeId: item.id,
      );
      return (fallback, item.id, '正片', false, seekMs);
    }

    int? restoredIdx;
    if (episodeIndex == null && _selectedEpIndex[item.id] == null) {
      final targetEpId =
          (preferredEpisodeId != null && preferredEpisodeId.trim().isNotEmpty)
              ? preferredEpisodeId.trim()
              : (savedHistory?.episodeId.trim() ?? '');
      if (targetEpId.isNotEmpty) {
        final matched = eps.indexWhere((e) => e.id == targetEpId);
        if (matched >= 0) {
          restoredIdx = matched;
        }
      }
      if (restoredIdx == null &&
          savedHistory != null &&
          savedHistory.episodeTitle.trim().isNotEmpty) {
        final savedTitle = savedHistory.episodeTitle.trim();
        final matchedByTitle =
            eps.indexWhere((e) => e.title.trim() == savedTitle);
        if (matchedByTitle >= 0) {
          restoredIdx = matchedByTitle;
        }
      }
    }

    final chosenIdx =
        (episodeIndex ?? _selectedEpIndex[item.id] ?? restoredIdx ?? 0)
            .clamp(0, eps.length - 1);
    _selectedEpIndex[item.id] = chosenIdx;
    final ep = eps[chosenIdx];
    final resumeSeekMs = resolveResumeSeekMs(
      matchedEpId: ep.id,
      matchedEpTitle: ep.title,
    );

    // 3. 优先检查本地离线缓存：命中时彻底跳过远端解析，零流量秒开
    if (preferCache) {
      final localHit = downloader.getCompletedLocalPath(
        _effectiveSource.id,
        item.id,
        episodeId: ep.id,
      );
      if (localHit != null) {
        return (_buildLocalCachedStream(localHit), ep.id, ep.title, true, resumeSeekMs);
      }
    }

    // 若剧集本身已携带本地文件路径（例如从下载管理离线详情进入），直接本地播放
    final existingUrl = ep.stream?.url.trim() ?? '';
    final isLocalStreamPath = existingUrl.isNotEmpty &&
        !existingUrl.toLowerCase().startsWith('http://') &&
        !existingUrl.toLowerCase().startsWith('https://');
    if (isLocalStreamPath && File(existingUrl).existsSync()) {
      return (ep.stream, ep.id, ep.title, true, resumeSeekMs);
    }

    final cacheKey = '${item.id}::${ep.id}';
    final cached = _resolvedStreams[cacheKey];
    if (cached != null && cached.url.isNotEmpty) {
      return (cached, ep.id, ep.title, false, resumeSeekMs);
    }

    final resolved = await execService.resolvePlayStream(
      _effectiveSource,
      episodeId: ep.id,
      existing: ep.stream,
    );
    _resolvedStreams[cacheKey] = resolved;
    return (resolved, ep.id, ep.title, false, resumeSeekMs);
  }

  Future<void> _activateItem(
    int index, {
    int initialSeekMs = 0,
    String? preferredEpisodeId,
  }) async {
    if (index < 0 || index >= _items.length) return;
    final item = _items[index];

    setState(() {
      _currentIndex = index;
      _resolvingCurrent = true;
    });
    _syncWindowTitle(item);

    if (index + 1 < _items.length) {
      _preResolveNext(_items[index + 1]);
    }
    if (!_isLocal &&
        index >= _items.length - 2 &&
        _hasMore &&
        !_loadingMore) {
      _loadMoreItems();
    }

    try {
      final (stream, epId, epTitle, isOfflineHit, resolvedSeekMs) =
          await _resolveItemStream(
        item,
        preferredEpisodeId: preferredEpisodeId,
        requestedSeekMs: initialSeekMs,
      );
      if (!mounted || _currentIndex != index) return;

      final eps = _episodesFor(item);
      // 多集短剧自动关闭单集循环以开启自然连播；单支短视频默认单条循环
      _playerController.setLoopPlay(eps.length <= 1);

      setState(() => _resolvingCurrent = false);

      if (stream == null || stream.url.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('暂未解析到可播放的媒体流地址')),
        );
        return;
      }

      await _playResolvedStream(
        item: item,
        stream: stream,
        episodeId: epId,
        episodeTitle: epTitle,
        initialSeekMs: resolvedSeekMs,
        isOfflineHit: isOfflineHit,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _resolvingCurrent = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is YspException ? e.userMessage : '加载视频失败：$e'),
        ),
      );
    }
  }

  Future<void> _switchEpisode(MediaItem item, int epIndex) async {
    setState(() {
      _selectedEpIndex[item.id] = epIndex;
      _resolvingCurrent = true;
    });
    try {
      final (stream, epId, epTitle, isOfflineHit, _) = await _resolveItemStream(
        item,
        episodeIndex: epIndex,
      );
      if (!mounted || _currentItem?.id != item.id) return;
      setState(() => _resolvingCurrent = false);
      if (stream == null || stream.url.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('该集暂未解析到有效播放流')),
        );
        return;
      }
      await _playResolvedStream(
        item: item,
        stream: stream,
        episodeId: epId,
        episodeTitle: epTitle,
        isOfflineHit: isOfflineHit,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _resolvingCurrent = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is YspException ? e.userMessage : '切换选集失败：$e'),
        ),
      );
    }
  }

  Future<void> _playResolvedStream({
    required MediaItem item,
    required PlayableStream stream,
    required String episodeId,
    required String episodeTitle,
    int initialSeekMs = 0,
    bool isOfflineHit = false,
  }) async {
    _syncWindowTitle(item, episodeTitle: episodeTitle);
    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    final proxy = ref.read(mediaProxyProvider);
    final downloader = ref.read(downloadServiceProvider);

    var danmaku = const <DanmakuItem>[];
    if (!_isLocal &&
        !isOfflineHit &&
        stream.danmakuUrl != null &&
        stream.danmakuUrl!.isNotEmpty) {
      try {
        danmaku = await ref
            .read(sourceExecutionServiceProvider)
            .loadDanmaku(_effectiveSource, stream.danmakuUrl!);
      } catch (_) {}
    }

    if (!mounted || _currentItem?.id != item.id) return;
    await _playerController.openStream(
      stream,
      danmaku: danmaku,
      initialPositionMs: initialSeekMs,
      sourceId: _effectiveSource.id,
      videoId: item.id,
      episodeId: episodeId,
      preferOfflineCache: !_isLocal && settings.autoUseOfflineCache,
      forceLocalCache: isOfflineHit,
      // 始终传入本地代理网关，确保离线缓存的本地 HLS 清单也能自动挂载起播
      proxyServer: proxy,
      downloadService: _isLocal ? null : downloader,
    );

    await _recordShortHistory(
      item,
      episodeId: episodeId,
      episodeTitle: episodeTitle,
      positionMs: initialSeekMs,
    );
  }

  void _preResolveNext(MediaItem nextItem) {
    if (_isLocal || nextItem.playStream == null) return;
    _resolveItemStream(nextItem).catchError((_) => (null, '', '', false, 0));
  }

  Future<void> _loadMoreItems() async {
    final target = widget.args.moreTarget;
    if (_isLocal || target == null || _loadingMore || !_hasMore) return;
    _loadingMore = true;
    try {
      final page = await ref
          .read(sourceExecutionServiceProvider)
          .loadSectionPage(_effectiveSource, target, page: _nextPage);
      if (!mounted) return;
      final incoming = page.allItems;
      if (incoming.isEmpty) {
        setState(() => _hasMore = false);
      } else {
        setState(() {
          final existingIds = _items.map((e) => e.id).toSet();
          final unique = incoming.where((e) => !existingIds.contains(e.id));
          _items.addAll(unique);
          _hasMore = page.hasMore;
          _nextPage = page.nextPage ?? (_nextPage + 1);
        });
      }
    } catch (_) {
    } finally {
      _loadingMore = false;
    }
  }

  Future<void> _recordShortHistory(
    MediaItem item, {
    required String episodeId,
    required String episodeTitle,
    int positionMs = 0,
  }) async {
    try {
      final durationMs = _playerController.duration.inMilliseconds > 0
          ? _playerController.duration.inMilliseconds
          : (item.durationSec ?? 0) * 1000;
      final sourceId = item.sourceId.isNotEmpty
          ? item.sourceId
          : _effectiveSource.id;
      await _db.upsertWatchHistory(
        WatchHistoriesCompanion(
          id: drift.Value('$sourceId::${item.id}'),
          sourceId: drift.Value(sourceId),
          videoId: drift.Value(item.id),
          title: drift.Value(item.title),
          coverUrl: drift.Value(MediaCoverImage.encodeResource(item.cover)),
          episodeId: drift.Value(episodeId),
          episodeTitle: drift.Value(episodeTitle),
          routeIndex: const drift.Value(0),
          positionMs: drift.Value(positionMs),
          durationMs: drift.Value(durationMs),
          isShortVideo: const drift.Value(true),
          extraJson: drift.Value(jsonEncode(item.toJson())),
          updatedAt: drift.Value(DateTime.now()),
        ),
      );
    } catch (_) {}
  }

  void _saveCurrentProgressSilently() {
    if (_resolvingCurrent) return;
    final item = _currentItem;
    if (item == null) return;
    final posMs = _playerController.position.inMilliseconds;
    if (posMs <= 0) return;
    final eps = _episodesFor(item);
    final epIdx = _activeEpIdxFor(item, eps);
    final epId = eps.isNotEmpty
        ? eps[epIdx].id
        : (_isLocal ? (item.cover?.url ?? item.id) : item.id);
    final epTitle = eps.isNotEmpty
        ? eps[epIdx].title
        : (_isLocal ? '本地视频' : '短视频');
    _recordShortHistory(
      item,
      episodeId: epId,
      episodeTitle: epTitle,
      positionMs: posMs,
    );
  }

  Future<void> _triggerSingleOrWholeDownload(MediaItem item) async {
    if (_isLocal) return;
    final detail = _detailCache[item.id];
    if (detail != null &&
        detail.routes.isNotEmpty &&
        detail.routes.first.episodes.length > 1) {
      await cacheWholeMedia(
        context,
        ref,
        _effectiveSource,
        item,
        existingRoutes: detail.routes,
      );
      return;
    }
    if (item.detailTarget != null && item.playStream == null) {
      await cacheWholeMedia(context, ref, _effectiveSource, item);
      return;
    }

    final downloader = ref.read(downloadServiceProvider);
    final (stream, epId, epTitle, _, _) = await _resolveItemStream(item);
    if (stream == null || stream.url.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未获取到可下载的流地址')),
        );
      }
      return;
    }
    await downloader.enqueue(
      DownloadRequest(
        sourceId: _effectiveSource.id,
        videoId: item.id,
        episodeId: epId,
        title: item.title,
        episodeTitle: epTitle,
        coverUrl: MediaCoverImage.encodeResource(item.cover),
        stream: stream,
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已添加到缓存队列：${item.title}')),
      );
    }
  }

  void _toggleCoverFit() {
    final next = _playerController.aspectMode == PlayerAspectMode.cover
        ? PlayerAspectMode.contain
        : PlayerAspectMode.cover;
    _playerController.setAspectMode(next);
  }

  void _openEpisodesDrawer(MediaItem item, List<EpisodeItem> eps) {
    final detail = _detailCache[item.id];
    final routes = detail?.routes;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final activeIdx = _activeEpIdxFor(item, eps);
          final tasks = sheetRef.watch(downloadTasksStreamProvider).value ??
              sheetRef.read(downloadServiceProvider).currentTasks;
          final taskByEpId = <String, DownloadTaskRecord>{
            for (final t in tasks)
              if (t.sourceId == _effectiveSource.id && t.videoId == item.id)
                t.episodeId: t,
          };

          final chipItems = [
            for (var i = 0; i < eps.length; i++)
              EpisodeChipData(
                episodeId: eps[i].id,
                title: eps[i].title,
                isPlaying: i == activeIdx,
                isCompleted:
                    taskByEpId[eps[i].id]?.status == DownloadStatus.completed,
                isDownloading:
                    taskByEpId[eps[i].id]?.status ==
                        DownloadStatus.downloading ||
                    taskByEpId[eps[i].id]?.status == DownloadStatus.queued,
                isPaused:
                    taskByEpId[eps[i].id]?.status == DownloadStatus.paused,
                isFailed:
                    taskByEpId[eps[i].id]?.status == DownloadStatus.failed,
                progress: taskByEpId[eps[i].id]?.progress ?? 0.0,
              ),
          ];

          return Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.68,
            ),
            decoration: const BoxDecoration(
              color: Color(0xF5131419),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '选集播放 · 共 ${eps.length} 集',
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!_isLocal && item.canDownload) ...[
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () {
                              Navigator.pop(ctx);
                              cacheWholeMedia(
                                context,
                                ref,
                                _effectiveSource,
                                item,
                                existingRoutes: routes,
                              );
                            },
                            icon: const Icon(Icons.download_rounded, size: 17),
                            label: const Text(
                              '缓存整剧',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white70,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () {
                              Navigator.pop(ctx);
                              showEpisodeCachePickerSheet(
                                context,
                                ref,
                                _effectiveSource,
                                item,
                                existingRoutes: routes,
                              );
                            },
                            child: const Text(
                              '选集缓存',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
                        IconButton(
                          color: Colors.white70,
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  const Divider(color: Colors.white12, height: 1),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: EpisodeFlowChips(
                          episodes: chipItems,
                          darkSurface: true,
                          onTap: (idx) {
                            Navigator.pop(ctx);
                            _switchEpisode(item, idx);
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openShortSettings() {
    final proxy = ref.read(mediaProxyProvider);
    showPlayerSettingsSheet(
      context,
      initial: PlayerSettingsData(
        playbackSpeed: _playerController.rate,
        aspectMode: _playerController.aspectMode,
        skipIntroSec: _playerController.skipIntroSec,
        skipOutroSec: _playerController.skipOutroSec,
        loopPlay: _playerController.loopPlay,
        autoPlayNext: _playerController.autoPlayNext,
        sleepTimer: _playerController.sleepPreset,
        sleepRemaining: _playerController.sleepRemaining,
        danmakuEnabled: _playerController.danmakuEnabled,
        danmakuOpacity: _playerController.danmakuOpacity,
        danmakuFontSize: _playerController.danmakuFontSize,
        danmakuAreaRatio: _playerController.danmakuAreaRatio,
        hasDanmaku: _playerController.danmakuItems.isNotEmpty,
        availableStreams: _playerController.availableStreams,
        selectedStreamIndex: _playerController.selectedStreamIndex,
        selectedSubtitleIndex: _playerController.selectedSubtitleIndex,
      ),
      onSpeedChanged: _playerController.setRate,
      onAspectChanged: _playerController.setAspectMode,
      onSkipTimesChanged: _playerController.setSkipTimes,
      onLoopChanged: _playerController.setLoopPlay,
      onAutoNextChanged: _playerController.setAutoPlayNext,
      onSleepTimerChanged: _playerController.setSleepTimer,
      onDanmakuChanged: ({enabled, opacity, fontSize, areaRatio}) {
        _playerController.updateDanmakuConfig(
          enabled: enabled,
          opacity: opacity,
          fontSize: fontSize,
          areaRatio: areaRatio,
        );
      },
      onStreamSelected: (idx) =>
          _playerController.switchQuality(idx, proxyServer: proxy),
      onSubtitleSelected: _playerController.selectSubtitle,
    );
  }

  DownloadTaskRecord? _matchDownloadTask(
    List<DownloadTaskRecord> tasks,
    MediaItem item,
  ) {
    for (final t in tasks) {
      if (t.sourceId == _effectiveSource.id && t.videoId == item.id) {
        return t;
      }
    }
    return null;
  }

  /// 点击右下角「⋯」弹出影院暗黑快捷操作台。
  void _openCornerConsoleSheet(MediaItem item) {
    final downloader = ref.read(downloadServiceProvider);
    final eps = _episodesFor(item);
    const speeds = [0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final isCoverMode =
              _playerController.aspectMode == PlayerAspectMode.cover;
          final currentSpeed = _playerController.rate;

          return StreamBuilder<List<DownloadTaskRecord>>(
            stream: downloader.tasksStream,
            initialData: downloader.currentTasks,
            builder: (ctx, snap) {
              final tasks = snap.data ?? const <DownloadTaskRecord>[];
              final groupMap = indexDownloadGroups(tasks);
              final group = groupMap['${_effectiveSource.id}::${item.id}'];
              final matchedTask = _matchDownloadTask(tasks, item);
              final isSeries = eps.length > 1 ||
                  (item.detailTarget != null && item.playStream == null);
              final activeDownloads = tasks
                  .where(
                    (t) =>
                        t.status == DownloadStatus.downloading ||
                        t.status == DownloadStatus.queued,
                  )
                  .length;

              final IconData dlIcon;
              final String dlLabel;
              final bool dlHighlighted;
              if (isSeries) {
                if (group != null && group.isAllCompleted && group.totalEpisodes >= eps.length) {
                  dlIcon = Icons.offline_pin_rounded;
                  dlLabel = '已缓${group.totalEpisodes}集';
                  dlHighlighted = true;
                } else if (group != null && group.isActive) {
                  dlIcon = Icons.downloading_rounded;
                  dlLabel = '缓存 ${group.completedEpisodes}/${group.totalEpisodes}';
                  dlHighlighted = false;
                } else {
                  dlIcon = Icons.download_for_offline_rounded;
                  dlLabel = '缓存整部剧';
                  dlHighlighted = group != null && group.hasCompleted;
                }
              } else {
                dlHighlighted = matchedTask?.status == DownloadStatus.completed;
                final (icon, label) = switch (matchedTask?.status) {
                  null => (Icons.download_rounded, '下载视频'),
                  DownloadStatus.completed => (
                    Icons.offline_pin_rounded,
                    '已下载',
                  ),
                  DownloadStatus.failed => (
                    Icons.refresh_rounded,
                    '重试下载',
                  ),
                  DownloadStatus.paused => (
                    Icons.play_arrow_rounded,
                    '继续 ${(matchedTask!.progress * 100).round()}%',
                  ),
                  DownloadStatus.queued || DownloadStatus.downloading => (
                    Icons.downloading_rounded,
                    '缓存 ${(matchedTask!.progress * 100).round()}%',
                  ),
                };
                dlIcon = icon;
                dlLabel = label;
              }

              return Container(
                decoration: BoxDecoration(
                  color: const Color(0xF5131419),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  border: Border(
                    top: BorderSide(
                      color: Colors.white.withValues(alpha: 0.1),
                      width: 0.75,
                    ),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Colors.white24,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        // 顶部快捷大按钮网格
                        Row(
                          children: [
                            if (!_isLocal && item.canDownload) ...[
                              Expanded(
                                child: _ConsoleActionTile(
                                  icon: dlIcon,
                                  label: dlLabel,
                                  highlighted: dlHighlighted,
                                  onTap: () async {
                                    if (isSeries) {
                                      Navigator.pop(ctx);
                                      await _triggerSingleOrWholeDownload(item);
                                      return;
                                    }
                                    if (matchedTask == null) {
                                      Navigator.pop(ctx);
                                      await _triggerSingleOrWholeDownload(item);
                                    } else if (matchedTask.status ==
                                        DownloadStatus.failed) {
                                      await downloader.retry(
                                        matchedTask.taskId,
                                      );
                                    } else if (matchedTask.status ==
                                        DownloadStatus.paused) {
                                      await downloader.resume(
                                        matchedTask.taskId,
                                      );
                                    } else if (matchedTask.status ==
                                        DownloadStatus.completed) {
                                      Navigator.pop(ctx);
                                      if (mounted) {
                                        context.push(AppRoutePaths.downloads);
                                      }
                                    } else {
                                      await downloader.pause(
                                        matchedTask.taskId,
                                      );
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: _ConsoleActionTile(
                                icon: Icons.folder_copy_outlined,
                                label: activeDownloads > 0
                                    ? '下载($activeDownloads)'
                                    : '下载管理',
                                onTap: () {
                                  Navigator.pop(ctx);
                                  context.push(AppRoutePaths.downloads);
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ConsoleActionTile(
                                icon: eps.length > 1
                                    ? Icons.format_list_numbered_rounded
                                    : Icons.grid_view_rounded,
                                label: eps.length > 1
                                    ? '选集(${eps.length})'
                                    : '列表选片',
                                onTap: () {
                                  Navigator.pop(ctx);
                                  if (eps.length > 1) {
                                    _openEpisodesDrawer(item, eps);
                                  } else {
                                    _setMiniTopMode(true);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ConsoleActionTile(
                                icon: isCoverMode
                                    ? Icons.fit_screen_rounded
                                    : Icons.aspect_ratio_rounded,
                                label: isCoverMode ? '画面:铺满' : '画面:适应',
                                onTap: () {
                                  _toggleCoverFit();
                                  setSheetState(() {});
                                },
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 14),

                        // 单行倍速选择胶囊条
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1C1E26),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                              width: 0.75,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '倍速播放',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 32,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: speeds.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (_, idx) {
                                    final s = speeds[idx];
                                    final selected =
                                        (s - currentSpeed).abs() < 0.02;
                                    return GestureDetector(
                                      onTap: () {
                                        _playerController.setRate(s);
                                        setSheetState(() {});
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? Colors.white
                                              : const Color(0xFF272A35),
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          '${s}x',
                                          style: TextStyle(
                                            color: selected
                                                ? const Color(0xFF111216)
                                                : Colors.white.withValues(
                                                    alpha: 0.85,
                                                  ),
                                            fontSize: 12.5,
                                            fontWeight: selected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 12),

                        // 底部设置与投屏列表卡
                        Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF1C1E26),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                              width: 0.75,
                            ),
                          ),
                          child: Column(
                            children: [
                              Builder(
                                builder: (ctx) {
                                  final favs =
                                      ref.watch(favoritesProvider).value ??
                                      const <Favorite>[];
                                  final favKey =
                                      '${_sourceIdFor(item)}::${item.id}';
                                  final isFav = favs.any((f) => f.id == favKey);
                                  return ListTile(
                                    leading: Icon(
                                      isFav
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded,
                                      color: isFav
                                          ? const Color(0xFFFF3B5C)
                                          : Colors.white,
                                    ),
                                    title: Text(
                                      isFav ? '已收藏（点击取消）' : '收藏剧集',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    trailing: const Icon(
                                      Icons.chevron_right_rounded,
                                      color: Colors.white54,
                                    ),
                                    onTap: () {
                                      Navigator.pop(ctx);
                                      _toggleFavorite(item);
                                    },
                                  );
                                },
                              ),
                              Divider(
                                height: 1,
                                indent: 16,
                                endIndent: 16,
                                color: Colors.white.withValues(alpha: 0.07),
                              ),
                              if (!_isLocal && isSeries && item.canDownload) ...[
                                ListTile(
                                  leading: const Icon(
                                    Icons.checklist_rounded,
                                    color: Colors.white,
                                  ),
                                  title: const Text(
                                    '选择分集缓存',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  trailing: const Icon(
                                    Icons.chevron_right_rounded,
                                    color: Colors.white54,
                                  ),
                                  onTap: () {
                                    Navigator.pop(ctx);
                                    showEpisodeCachePickerSheet(
                                      context,
                                      ref,
                                      _effectiveSource,
                                      item,
                                      existingRoutes:
                                          _detailCache[item.id]?.routes,
                                    );
                                  },
                                ),
                                Divider(
                                  height: 1,
                                  indent: 16,
                                  endIndent: 16,
                                  color: Colors.white.withValues(alpha: 0.07),
                                ),
                              ],
                              ListTile(
                                leading: const Icon(
                                  Icons.tune_rounded,
                                  color: Colors.white,
                                ),
                                title: const Text(
                                  '播放设置',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                  color: Colors.white54,
                                ),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  _openShortSettings();
                                },
                              ),
                              Divider(
                                height: 1,
                                indent: 16,
                                endIndent: 16,
                                color: Colors.white.withValues(alpha: 0.07),
                              ),
                              ListTile(
                                leading: const Icon(
                                  Icons.cast_rounded,
                                  color: Colors.white,
                                ),
                                title: const Text(
                                  '局域网投屏',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                  color: Colors.white54,
                                ),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  final st = _playerController.activeStream;
                                  if (st == null || st.url.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('当前暂无可供投屏的媒体流'),
                                      ),
                                    );
                                    return;
                                  }
                                  showModalBottomSheet<void>(
                                    context: context,
                                    isScrollControlled: true,
                                    constraints: const BoxConstraints(
                                      maxWidth: 560,
                                    ),
                                    builder: (_) => DlnaCastSheet(
                                      stream: st,
                                      title: item.title,
                                      currentPosition:
                                          _playerController.position,
                                      totalDuration:
                                          _playerController.duration,
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = totalSec ~/ 3600;
    final m = ((totalSec % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    if (h > 0) {
      return '$h:$m:$s';
    }
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(_effectiveSource.name),
        ),
        body: const Center(
          child: Text('暂无可播放视频', style: TextStyle(color: Colors.white70)),
        ),
      );
    }

    final currentItem = _currentItem!;

    return PopScope(
      canPop: !_isDesktopFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isDesktopFullscreen) {
          _exitDesktopFullscreen();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final totalH = constraints.maxHeight;
            final miniHeight = (totalH * 0.32).clamp(180.0, 320.0);

            return Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  height: _miniTopMode ? miniHeight : totalH,
                  width: double.infinity,
                  color: Colors.black,
                  child: _miniTopMode
                      ? _buildMiniTopPlayer(currentItem)
                      : _buildFullVerticalPager(),
                ),
                if (_miniTopMode)
                  Expanded(
                    child: _buildMiniBottomGrid(currentItem),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildFullVerticalPager() {
    return Stack(
      children: [
        PageView.builder(
          controller: _pageController,
          scrollDirection: Axis.vertical,
          itemCount: _items.length,
          onPageChanged: _activateItem,
          itemBuilder: (context, index) {
            final item = _items[index];
            final isCurrent = index == _currentIndex;
            final showPausedCenter = isCurrent &&
                !_resolvingCurrent &&
                _playerController.isEngineReady &&
                _playerController.activeStream != null &&
                !_playerController.playing &&
                !_playerController.buffering &&
                _playerController.errorMessage == null;

            return Stack(
              fit: StackFit.expand,
              children: [
                if (isCurrent)
                  YspPlayerSurface(
                    controller: _playerController,
                    title: item.title,
                    isFullscreen: _isDesktopFullscreen,
                    immersiveOnly: true,
                    showBackButton: false,
                    showFullscreenButton: false,
                    onToggleFullscreen: _windowService.isSupported
                        ? _toggleDesktopFullscreen
                        : null,
                    onExitFullscreen: _windowService.isSupported
                        ? _exitDesktopFullscreen
                        : null,
                    onPreviousFeedItem:
                        _items.length > 1 ? _goToPreviousItem : null,
                    onNextFeedItem:
                        _items.length > 1 ? _goToNextItem : null,
                    onToggleTheaterMode: _toggleMiniTopMode,
                    wheelControlsFeed: _items.length > 1,
                    onRequestRetry: () => _activateItem(index),
                  )
                else
                  PlayerCoverImage(
                    resource: item.cover,
                    fit: BoxFit.cover,
                  ),

                // 底部透明渐隐保护层，保证片名与右下角按钮在明暗视频上皆清晰可读
                const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.center,
                        colors: [
                          Color(0xD8000000),
                          Color(0x00000000),
                        ],
                      ),
                    ),
                  ),
                ),

                // 解析缓冲中指示器
                if (isCurrent && _resolvingCurrent)
                  const IgnorePointer(
                    child: Center(
                      child: SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ),

                // 屏幕正中央唯一一个磨砂圆形暂停三角图标（绝不重叠）
                if (isCurrent)
                  IgnorePointer(
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: showPausedCenter ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 160),
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.22),
                              width: 1,
                            ),
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            size: 38,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),

                // 左下角简介、右下角唯一菜单按钮与底部极细进度条
                _buildImmersiveOverlayUi(item),
              ],
            );
          },
        ),

        // 顶部极简透明返回、队列计数与桌面端真全屏按钮
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                IconButton(
                  tooltip: _isDesktopFullscreen ? '退出全屏' : '返回',
                  color: Colors.white,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black.withValues(alpha: 0.35),
                  ),
                  onPressed: _isDesktopFullscreen
                      ? _exitDesktopFullscreen
                      : () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                if (_items.length > 1) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(
                      '${_currentIndex + 1} / ${_items.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                if (_windowService.isSupported) ...[
                  const Spacer(),
                  IconButton(
                    tooltip: _isDesktopFullscreen ? '退出全屏 (Esc / F)' : '全屏播放 (F / F11)',
                    color: Colors.white,
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.35),
                    ),
                    onPressed: _toggleDesktopFullscreen,
                    icon: Icon(
                      _isDesktopFullscreen
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        // 桌面端多条队列时的右侧快捷上一条/下一条悬浮按钮
        if (_windowService.isSupported && _items.length > 1)
          Positioned(
            right: 14,
            top: 0,
            bottom: 0,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '上一条 (↑ / PageUp / 滚轮上)',
                    color: _hasPreviousItem ? Colors.white : Colors.white38,
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.38),
                    ),
                    onPressed: _hasPreviousItem ? _goToPreviousItem : null,
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  ),
                  const SizedBox(height: 10),
                  IconButton(
                    tooltip: '下一条 (↓ / PageDown / 滚轮下)',
                    color: _hasNextItem ? Colors.white : Colors.white38,
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.38),
                    ),
                    onPressed: _hasNextItem ? _goToNextItem : null,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildImmersiveOverlayUi(MediaItem item) {
    final downloader = ref.watch(downloadServiceProvider);
    final eps = _episodesFor(item);
    final epIdx = _activeEpIdxFor(item, eps);

    final totalDuration = _playerController.duration;
    final totalMs = totalDuration.inMilliseconds.toDouble();
    final safeMax = totalMs > 0 ? totalMs : 1.0;
    final posMs = _isDraggingProgress
        ? _draggingProgressMs
        : _playerController.position.inMilliseconds
            .toDouble()
            .clamp(0.0, safeMax);
    final currentPosText = _formatDuration(
      Duration(milliseconds: posMs.round()),
    );
    final totalDurText = totalDuration > Duration.zero
        ? _formatDuration(totalDuration)
        : ((item.durationSec ?? 0) > 0
            ? _formatDuration(Duration(seconds: item.durationSec!))
            : (item.durationText?.trim().isNotEmpty == true
                ? item.durationText!.trim()
                : '--:--'));

    return SafeArea(
      top: false,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 14, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // 左下角作品标题与多集选集胶囊
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if ((item.creatorName?.isNotEmpty ?? false) ||
                          (item.creatorId?.isNotEmpty ?? false)) ...[
                        GestureDetector(
                          onTap: () {
                            if (_isLocal ||
                                item.creatorId == null ||
                                item.creatorId!.isEmpty) {
                              return;
                            }
                            context.push(
                              AppRoutePaths.creator,
                              extra: CreatorRouteArgs(
                                source: _effectiveSource,
                                creatorId: item.creatorId!,
                                creatorName: item.creatorName,
                                creatorAvatar: item.creatorAvatar,
                              ),
                            );
                          },
                          child: Text(
                            '@${item.creatorName ?? item.creatorId}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                              shadows: [
                                Shadow(color: Colors.black54, blurRadius: 4),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                      ],
                      if (_playerController.usingLocalCache && !_isLocal) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xCC16A34A),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.offline_pin_rounded,
                                color: Colors.white,
                                size: 12,
                              ),
                              SizedBox(width: 4),
                              Text(
                                '本地缓存',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                          shadows: [
                            Shadow(color: Colors.black54, blurRadius: 4),
                          ],
                        ),
                      ),
                      if (eps.length > 1) ...[
                        const SizedBox(height: 8),
                        GestureDetector(
                          onTap: () => _openEpisodesDrawer(item, eps),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                                width: 0.7,
                              ),
                            ),
                            child: Text(
                              '${eps[epIdx].title} · 共 ${eps.length} 集  ›',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ] else if (item.subtitle != null &&
                          item.subtitle!.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          item.subtitle!.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(width: 14),

                // 收藏剧集快捷按钮（复用全局 favoritesProvider，避免逐帧重建数据库流）
                Builder(
                  builder: (ctx) {
                    final favs =
                        ref.watch(favoritesProvider).value ??
                        const <Favorite>[];
                    final favKey = '${_sourceIdFor(item)}::${item.id}';
                    final isFav = favs.any((f) => f.id == favKey);
                    return Tooltip(
                      message: isFav ? '取消收藏' : '收藏剧集',
                      child: GestureDetector(
                        key: const Key('short_feed_favorite_button'),
                        onTap: () => _toggleFavorite(item),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isFav
                                  ? const Color(0xFFFF3B5C)
                                      .withValues(alpha: 0.65)
                                  : Colors.white.withValues(alpha: 0.22),
                              width: 1,
                            ),
                          ),
                          child: Icon(
                            isFav
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            color: isFav
                                ? const Color(0xFFFF3B5C)
                                : Colors.white,
                            size: 21,
                          ),
                        ),
                      ),
                    );
                  },
                ),

                const SizedBox(width: 10),

                // 右下角菜单按钮（下载中带柔和进度指示）
                StreamBuilder<List<DownloadTaskRecord>>(
                  stream: downloader.tasksStream,
                  initialData: downloader.currentTasks,
                  builder: (ctx, snap) {
                    final tasks = snap.data ?? const <DownloadTaskRecord>[];
                    final matched = _matchDownloadTask(tasks, item);
                    final isDownloading = matched != null &&
                        (matched.status == DownloadStatus.downloading ||
                            matched.status == DownloadStatus.queued);

                    return Tooltip(
                      message: '播放菜单',
                      child: GestureDetector(
                        onTap: () => _openCornerConsoleSheet(item),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.22),
                              width: 1,
                            ),
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              if (isDownloading)
                                SizedBox(
                                  width: 42,
                                  height: 42,
                                  child: CircularProgressIndicator(
                                    value: matched.progress > 0
                                        ? matched.progress
                                        : null,
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                    backgroundColor: Colors.transparent,
                                  ),
                                ),
                              const Icon(
                                Icons.more_horiz_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                              if (matched?.status == DownloadStatus.completed)
                                Positioned(
                                  top: 8,
                                  right: 8,
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF22C55E),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),

          // 底部 2px 极细可拖动进度条与常驻时长栏
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isDraggingProgress)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        '$currentPosText / $totalDurText',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 1),
                    child: Row(
                      children: [
                        Text(
                          currentPosText,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                            shadows: [
                              Shadow(color: Colors.black54, blurRadius: 3),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Text(
                          totalDurText,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.78),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            shadows: const [
                              Shadow(color: Colors.black54, blurRadius: 3),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                SizedBox(
                  height: 20,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: _isDraggingProgress ? 4.2 : 2.0,
                      thumbShape: RoundSliderThumbShape(
                        enabledThumbRadius: _isDraggingProgress ? 6 : 2.5,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 12,
                      ),
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      value: posMs,
                      min: 0.0,
                      max: safeMax,
                      onChangeStart: (v) {
                        setState(() {
                          _isDraggingProgress = true;
                          _draggingProgressMs = v;
                        });
                      },
                      onChanged: (v) {
                        setState(() => _draggingProgressMs = v);
                      },
                      onChangeEnd: (v) {
                        setState(() => _isDraggingProgress = false);
                        _playerController
                            .seek(Duration(milliseconds: v.round()));
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniTopPlayer(MediaItem currentItem) {
    return SafeArea(
      bottom: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          YspPlayerSurface(
            controller: _playerController,
            title: currentItem.title,
            isFullscreen: _isDesktopFullscreen,
            showBackButton: true,
            showFullscreenButton: _windowService.isSupported,
            onBack: () => _setMiniTopMode(false),
            onToggleFullscreen: _windowService.isSupported
                ? _toggleDesktopFullscreen
                : null,
            onExitFullscreen: _windowService.isSupported
                ? _exitDesktopFullscreen
                : null,
            onPreviousFeedItem: _items.length > 1 ? _goToPreviousItem : null,
            onNextFeedItem: _items.length > 1 ? _goToNextItem : null,
            onToggleTheaterMode: _toggleMiniTopMode,
            onRequestRetry: () => _activateItem(_currentIndex),
          ),
          Positioned(
            right: 8,
            bottom: 40,
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                backgroundColor: Colors.black.withValues(alpha: 0.68),
                foregroundColor: Colors.white,
              ),
              onPressed: () => _setMiniTopMode(false),
              icon: const Icon(Icons.open_in_full_rounded, size: 16),
              label: const Text('展开沉浸流', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniBottomGrid(MediaItem currentItem) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 900 ? 4 : (width >= 600 ? 3 : 2);

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        currentItem.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '点击卡片无缝切播（共 ${_items.length} 条）',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _setMiniTopMode(false),
                  icon: const Icon(Icons.fullscreen_rounded, size: 18),
                  label: const Text('还原'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(12),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 12,
                crossAxisSpacing: 10,
                childAspectRatio: 0.72,
              ),
              itemCount: _items.length,
              itemBuilder: (ctx, idx) {
                final item = _items[idx];
                final isPlayingThis = idx == _currentIndex;
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    _activateItem(idx);
                    if (_pageController.hasClients) {
                      _pageController.jumpToPage(idx);
                    }
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isPlayingThis
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.35),
                        width: isPlayingThis ? 2 : 0.75,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              PlayerCoverImage(resource: item.cover),
                              if (isPlayingThis)
                                Container(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  alignment: Alignment.center,
                                  child: const Text(
                                    '播放中',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ConsoleActionTile extends StatelessWidget {
  const _ConsoleActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF1C1E26),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: highlighted
                ? const Color(0xFF22C55E).withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.08),
            width: 0.75,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: highlighted ? const Color(0xFF22C55E) : Colors.white,
              size: 22,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: highlighted
                    ? const Color(0xFF22C55E)
                    : Colors.white.withValues(alpha: 0.88),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

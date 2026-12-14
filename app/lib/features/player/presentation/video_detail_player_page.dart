import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' as drift;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/downloads/download_models.dart';
import '../../../core/downloads/media_cache_actions.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/window/desktop_window_service.dart';
import '../../../shared/widgets/episode_flow_chips.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/series_design_system.dart';
import '../../../shared/widgets/windows_series_navigation.dart';
import '../application/windows_series.dart';
import '../widgets/dlna_cast_sheet.dart';
import '../widgets/player_cover_image.dart';
import '../widgets/ysp_player_surface.dart';

typedef WindowsSeriesControllerFactory = YspPlayerController Function(
    AppSettings settings, VoidCallback onEpisodeEnd);

final windowsSeriesControllerFactoryProvider = Provider<WindowsSeriesControllerFactory>(
  (ref) => (settings, onEpisodeEnd) => YspPlayerController(
    initialSettings: settings,
    onEpisodeEndAutoNext: onEpisodeEnd,
    windowsSeriesRecovery: true,
  ),
);

/// 形态 A：长视频多线路影院详情播放页（支持响应式单/双栏布局、断点续播、多线路选集、批量缓存、追剧收藏与投屏）。
class VideoDetailPlayerPage extends ConsumerStatefulWidget {
  const VideoDetailPlayerPage({super.key, required this.args});

  /// 路由参数。
  final DetailRouteArgs args;

  @override
  ConsumerState<VideoDetailPlayerPage> createState() =>
      _VideoDetailPlayerPageState();
}

class _VideoDetailPlayerPageState extends ConsumerState<VideoDetailPlayerPage> {
  late final YspPlayerController _playerController;
  late final AppDatabase _db;
  late final DesktopWindowService _windowService;

  bool _loading = true;
  String? _loadError;
  VideoDetail? _detail;
  List<PlayRoute> _routes = const [];
  int _selectedRouteIndex = 0;
  int _selectedEpisodeIndex = 0;
  bool _reverseEpisodeOrder = false;
  bool _summaryExpanded = false;
  bool _resolvingStream = false;

  Timer? _historySaveTimer;
  int _desktopPanelTab = 0; // 0: 选集换源, 1: 详情与推荐
  bool _isDesktopFullscreen = false;
  bool _isTheaterMode = false;

  bool _windowsNeedsEpisodeSelection = false;
  bool _windowsChangingEpisode = false;
  bool _windowsStreamOpened = false;
  bool _windowsReturning = false;
  int _windowsRetryPositionMs = 0;
  bool _windowsRetryExact = false;
  int _windowsPanelRange = 0;
  bool get _windowsSeries => widget.args.windowsSeriesPlayback;

  String get _videoId =>
      _detail?.id.isNotEmpty == true
          ? _detail!.id
          : (widget.args.item?.id.isNotEmpty == true
                ? widget.args.item!.id
                : widget.args.target.id);

  String get _videoTitle =>
      _detail?.title.isNotEmpty == true
          ? _detail!.title
          : (widget.args.item?.title ?? widget.args.target.title ?? '视频详情');

  @override
  void initState() {
    super.initState();
    _db = ref.read(appDatabaseProvider);
    _windowService = ref.read(desktopWindowServiceProvider);
    _isDesktopFullscreen = _windowService.isFullScreen.value;
    _windowService.isFullScreen.addListener(_onDesktopFullScreenChanged);
    _syncWindowTitle();
    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    _playerController = _windowsSeries
        ? ref.read(windowsSeriesControllerFactoryProvider)(settings, _playNextEpisode)
        : YspPlayerController(
            initialSettings: settings,
            onEpisodeEndAutoNext: _playNextEpisode,
          );
    _loadInitialData();
    _historySaveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveWatchHistory(),
    );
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
    _historySaveTimer?.cancel();
    _saveWatchHistory();
    _playerController.dispose();
    super.dispose();
  }

  void _onDesktopFullScreenChanged() {
    final next = _windowService.isFullScreen.value;
    if (mounted && _isDesktopFullscreen != next) {
      setState(() => _isDesktopFullscreen = next);
    }
  }

  void _toggleDesktopFullscreen() {
    _windowService.toggleFullScreen();
  }

  void _exitDesktopFullscreen() {
    _windowService.setFullScreen(false);
  }

  void _toggleTheaterMode() {
    if (_isDesktopFullscreen) return;
    setState(() => _isTheaterMode = !_isTheaterMode);
    _playerController.onToast?.call(
      _isTheaterMode
          ? (_windowsSeries ? '已进入剧场模式' : '已进入剧场模式 (W 还原)')
          : '已退出剧场模式',
    );
  }

  void _syncWindowTitle() {
    _windowService.setPlayingTitle(
      _videoTitle,
      episodeTitle: _windowsNeedsEpisodeSelection ? null : _currentEpisode?.title,
    );
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });

    try {
      final execService = ref.read(sourceExecutionServiceProvider);
      final downloader = ref.read(downloadServiceProvider);
      final historyFuture =
          _db.getWatchHistory(widget.args.source.id, _videoId);

      VideoDetail detail;
      try {
        detail = widget.args.preloadedSeries ?? await execService.loadVideoDetail(
          widget.args.source,
          widget.args.target,
        );
      } catch (e) {
        final cachedTasks = downloader
            .getTasksForMedia(widget.args.source.id, _videoId)
            .where(
              (t) =>
                  t.status == DownloadStatus.completed &&
                  t.localPath != null &&
                  t.localPath!.trim().isNotEmpty &&
                  File(t.localPath!).existsSync(),
            )
            .toList();
        if (cachedTasks.isEmpty) rethrow;
        cachedTasks.sort((a, b) {
          final orderA = extractEpisodeOrder(a.episodeTitle, a.episodeId);
          final orderB = extractEpisodeOrder(b.episodeTitle, b.episodeId);
          if (orderA != null && orderB != null && orderA != orderB) {
            return orderA.compareTo(orderB);
          }
          return a.createdAt.compareTo(b.createdAt);
        });
        detail = VideoDetail(
          id: _videoId,
          sourceId: widget.args.source.id,
          title: _videoTitle,
          cover: widget.args.item?.cover,
          routes: [
            PlayRoute(
              id: 'offline_cache',
              name: '离线缓存',
              episodes: [
                for (final t in cachedTasks)
                  EpisodeItem(
                    id: t.episodeId.isNotEmpty ? t.episodeId : t.videoId,
                    title: t.episodeTitle.trim().isNotEmpty
                        ? t.episodeTitle.trim()
                        : '正片',
                    stream: PlayableStream(
                      url: t.localPath!.trim(),
                      format: t.localPath!.toLowerCase().contains('.m3u')
                          ? StreamFormat.hls
                          : StreamFormat.auto,
                    ),
                  ),
              ],
            ),
          ],
        );
      }
      var history = await historyFuture;
      if (!mounted) return;
      if (_windowsSeries && history == null && detail.id.isNotEmpty &&
          detail.id != _videoId) {
        history = await _db.getWatchHistory(widget.args.source.id, detail.id);
      }

      if (!mounted) return;

      // 构造可用线路列表；若源仅返回 item.playStream 而无 routes 则自动补一条默认线路
      var routes = detail.routes;
      if (routes.isEmpty && widget.args.item?.playStream != null) {
        routes = [
          PlayRoute(
            id: 'default',
            name: '默认线路',
            episodes: [
              EpisodeItem(
                id: detail.id.isNotEmpty ? detail.id : _videoId,
                title: '正片',
                stream: widget.args.item!.playStream,
              ),
            ],
          ),
        ];
      }

      var targetRouteIdx = widget.args.initialRouteIndex ?? history?.routeIndex ?? 0;
      if (routes.isEmpty) {
        targetRouteIdx = 0;
      } else {
        targetRouteIdx = targetRouteIdx.clamp(0, routes.length - 1);
      }

      var targetEpIdx = 0;
      final preferredEpId = widget.args.initialEpisodeId ?? history?.episodeId;
      if (routes.isNotEmpty &&
          preferredEpId != null &&
          preferredEpId.isNotEmpty) {
        final eps = routes[targetRouteIdx].episodes;
        final matched = eps.indexWhere((e) => e.id == preferredEpId);
        if (matched >= 0) targetEpIdx = matched;
      }

      var resumeMs = widget.args.initialPositionMs ??
          (history != null &&
                  routes.isNotEmpty &&
                  routes[targetRouteIdx].episodes.isNotEmpty &&
                  routes[targetRouteIdx].episodes[targetEpIdx].id ==
                      history.episodeId
              ? history.positionMs
              : 0);
      var exactResume = false;
      var needsEpisodeSelection = false;
      if (_windowsSeries) {
        final match = matchWindowsSeriesEpisode(
          routes, preferredEpId, widget.args.initialRouteIndex ?? history?.routeIndex,
        );
        if (match != null) {
          targetRouteIdx = match.routeIndex;
          targetEpIdx = match.episodeIndex;
          final savedPosition = widget.args.initialPositionMs ??
              (history?.episodeId == preferredEpId ? history?.positionMs : null);
          resumeMs = savedPosition ?? 0;
          exactResume = savedPosition != null;
        } else {
          final firstPlayable = routes.indexWhere((route) => route.episodes.isNotEmpty);
          if (firstPlayable >= 0) targetRouteIdx = firstPlayable;
          targetEpIdx = 0;
          resumeMs = 0;
          needsEpisodeSelection = preferredEpId?.isNotEmpty ?? false;
        }
      }

      setState(() {
        _detail = detail;
        _routes = routes;
        _selectedRouteIndex = targetRouteIdx;
        _selectedEpisodeIndex = targetEpIdx;
        _windowsPanelRange = targetEpIdx ~/ 50;
        _windowsNeedsEpisodeSelection = needsEpisodeSelection;
        _loading = false;
      });
      _syncWindowTitle();

      if (!needsEpisodeSelection &&
          routes.isNotEmpty && routes[targetRouteIdx].episodes.isNotEmpty) {
        await _playEpisode(
          routeIndex: targetRouteIdx,
          episodeIndex: targetEpIdx,
          initialPositionMs: resumeMs,
          exactResume: exactResume,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e is YspException ? e.userMessage : '加载详情失败：$e';
      });
    }
  }

  EpisodeItem? get _currentEpisode {
    if (_routes.isEmpty) return null;
    final route = _routes[_selectedRouteIndex.clamp(0, _routes.length - 1)];
    if (route.episodes.isEmpty) return null;
    return route.episodes[
        _selectedEpisodeIndex.clamp(0, route.episodes.length - 1)];
  }

  bool get _hasPreviousEpisode {
    if (_routes.isEmpty) return false;
    return _selectedEpisodeIndex > 0;
  }

  bool get _hasNextEpisode {
    if (_routes.isEmpty) return false;
    final eps = _routes[_selectedRouteIndex].episodes;
    return _selectedEpisodeIndex + 1 < eps.length;
  }

  void _playPreviousEpisode() {
    if (!_hasPreviousEpisode) return;
    _playEpisode(
      routeIndex: _selectedRouteIndex,
      episodeIndex: _selectedEpisodeIndex - 1,
    );
  }

  void _playNextEpisode() {
    if (!_hasNextEpisode) return;
    _playEpisode(
      routeIndex: _selectedRouteIndex,
      episodeIndex: _selectedEpisodeIndex + 1,
    );
  }

  Future<void> _playEpisode({
    required int routeIndex,
    required int episodeIndex,
    int initialPositionMs = 0,
    bool exactResume = false,
  }) async {
    if (_windowsSeries && (_windowsChangingEpisode || _windowsReturning)) return;
    if (routeIndex < 0 || routeIndex >= _routes.length) return;
    final eps = _routes[routeIndex].episodes;
    if (episodeIndex < 0 || episodeIndex >= eps.length) return;

    if (_windowsSeries) _windowsChangingEpisode = true;
    await _saveWatchHistory();
    if (!mounted || _windowsReturning) return;
    if (_windowsSeries && _windowsStreamOpened) {
      try {
        await _playerController.pause();
      } catch (_) {
        // Stream replacement still stops the previous backend.
      }
      if (!mounted || _windowsReturning) return;
    }
    _windowsStreamOpened = false;
    _windowsRetryPositionMs = initialPositionMs;
    _windowsRetryExact = exactResume;

    final episode = eps[episodeIndex];
    setState(() {
      _windowsNeedsEpisodeSelection = false;
      _selectedRouteIndex = routeIndex;
      _selectedEpisodeIndex = episodeIndex;
      _windowsPanelRange = episodeIndex ~/ 50;
      _resolvingStream = true;
    });
    _syncWindowTitle();

    try {
      final execService = ref.read(sourceExecutionServiceProvider);
      final settings =
          ref.read(appSettingsProvider).value ?? const AppSettings();
      final proxy = ref.read(mediaProxyProvider);
      final downloader = ref.read(downloadServiceProvider);

      PlayableStream stream;
      var isOfflineHit = false;
      final cachedLocalPath = settings.autoUseOfflineCache
          ? downloader.getCompletedLocalPath(
              widget.args.source.id,
              _videoId,
              episodeId: episode.id,
            )
          : null;

      if (cachedLocalPath != null && cachedLocalPath.isNotEmpty) {
        final lower = cachedLocalPath.toLowerCase();
        stream = PlayableStream(
          url: cachedLocalPath,
          format: (lower.endsWith('.m3u8') || lower.endsWith('.m3u'))
              ? StreamFormat.hls
              : StreamFormat.auto,
        );
        isOfflineHit = true;
      } else {
        stream = await execService.resolvePlayStream(
          widget.args.source,
          episodeId: episode.id,
          existing: episode.stream,
        );
      }

      // 尝试拉取配套弹幕
      final danmakuUrl = stream.danmakuUrl ?? _detail?.danmakuUrl;
      var danmaku = const <DanmakuItem>[];
      if (!isOfflineHit && danmakuUrl != null && danmakuUrl.trim().isNotEmpty) {
        try {
          danmaku = await execService.loadDanmaku(
            widget.args.source,
            danmakuUrl,
          );
        } catch (_) {
          // 弹幕接口失败不阻断正文播放
        }
      }

      if (!mounted || _windowsReturning) return;
      if (!_windowsSeries) setState(() => _resolvingStream = false);

      await _playerController.openStream(
        stream,
        danmaku: danmaku,
        initialPositionMs: initialPositionMs,
        exactInitialPosition: exactResume,
        sourceId: widget.args.source.id,
        videoId: _videoId,
        episodeId: episode.id,
        preferOfflineCache: settings.autoUseOfflineCache,
        forceLocalCache: isOfflineHit,
        proxyServer: proxy,
        downloadService: downloader,
      );
      if (_windowsSeries && mounted && !_windowsReturning) {
        _windowsStreamOpened = true;
      }
      await _saveWatchHistory();
    } catch (e) {
      if (!mounted) return;
      setState(() => _resolvingStream = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is YspException ? e.userMessage : '解析播放地址失败：$e',
          ),
        ),
      );
    } finally {
      if (_windowsSeries) {
        _windowsChangingEpisode = false;
        if (mounted && _resolvingStream) {
          setState(() => _resolvingStream = false);
        }
      }
    }
  }

  Future<void> _returnFromWindowsSeries() async {
    if (_isDesktopFullscreen) {
      _exitDesktopFullscreen();
      return;
    }
    if (_windowsReturning) return;
    _windowsReturning = true;
    await _saveWatchHistory();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _saveWatchHistory() async {
    final ep = _currentEpisode;
    if (_windowsSeries &&
        (!_windowsStreamOpened || ep == null ||
            _playerController.hasPendingStartPosition ||
            _playerController.duration <= Duration.zero ||
            !_playerController.hasConfirmedPlayback)) {
      return;
    }
    final cover = _detail?.cover ?? widget.args.item?.cover;
    final itemPayload = widget.args.item ??
        MediaItem(
          id: _videoId,
          sourceId: widget.args.source.id,
          title: _videoTitle,
          cover: cover,
          score: _detail?.score,
          subtitle: _detail?.remarks,
          detailTarget: widget.args.target,
        );

    try {
      await _db.upsertWatchHistory(
        WatchHistoriesCompanion(
          id: drift.Value('${widget.args.source.id}::$_videoId'),
          sourceId: drift.Value(widget.args.source.id),
          videoId: drift.Value(_videoId),
          title: drift.Value(_videoTitle),
          coverUrl: drift.Value(MediaCoverImage.encodeResource(cover)),
          episodeId: drift.Value(ep?.id ?? ''),
          episodeTitle: drift.Value(ep?.title ?? ''),
          routeIndex: drift.Value(_selectedRouteIndex),
          positionMs: drift.Value(_playerController.position.inMilliseconds),
          durationMs: drift.Value(_playerController.duration.inMilliseconds),
          isShortVideo: const drift.Value(false),
          extraJson: drift.Value(jsonEncode(itemPayload.toJson())),
          updatedAt: drift.Value(DateTime.now()),
        ),
      );
    } catch (_) {
      // 忽略页面销毁后数据库异步关闭引发的竞态
    }
  }

  Future<void> _toggleFavorite() async {
    final cover = _detail?.cover ?? widget.args.item?.cover;
    final itemPayload = widget.args.item ??
        MediaItem(
          id: _videoId,
          sourceId: widget.args.source.id,
          title: _videoTitle,
          cover: cover,
          score: _detail?.score,
          subtitle: _detail?.remarks,
          detailTarget: widget.args.target,
        );

    final added = await _db.toggleFavorite(
      FavoritesCompanion(
        id: drift.Value('${widget.args.source.id}::$_videoId'),
        sourceId: drift.Value(widget.args.source.id),
        videoId: drift.Value(_videoId),
        title: drift.Value(_videoTitle),
        coverUrl: drift.Value(MediaCoverImage.encodeResource(cover)),
        subtitle: drift.Value(_detail?.remarks ?? widget.args.item?.subtitle),
        score: drift.Value(_detail?.score ?? widget.args.item?.score),
        isShortVideo: const drift.Value(false),
        pinned: const drift.Value(false),
        extraJson: drift.Value(jsonEncode(itemPayload.toJson())),
        createdAt: drift.Value(DateTime.now()),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(added ? '已加入收藏书架' : '已从收藏移除')),
    );
  }

  List<EpisodeChipData> _buildEpisodeChips(
    List<EpisodeItem> eps,
    List<DownloadTaskRecord> tasks, {
    required bool reversed,
  }) {
    final taskByEpId = <String, DownloadTaskRecord>{
      for (final t in tasks)
        if (t.sourceId == widget.args.source.id && t.videoId == _videoId)
          t.episodeId: t,
    };
    return [
      for (var i = 0; i < eps.length; i++)
        () {
          final realIdx = reversed ? (eps.length - 1 - i) : i;
          final ep = eps[realIdx];
          final task = taskByEpId[ep.id];
          return EpisodeChipData(
            episodeId: ep.id,
            title: ep.title,
            isPlaying: !_windowsNeedsEpisodeSelection && realIdx == _selectedEpisodeIndex,
            isCompleted: task?.status == DownloadStatus.completed,
            isDownloading: task?.status == DownloadStatus.downloading ||
                task?.status == DownloadStatus.queued,
            isPaused: task?.status == DownloadStatus.paused,
            isFailed: task?.status == DownloadStatus.failed,
            progress: task?.progress ?? 0.0,
          );
        }(),
    ];
  }

  Future<void> _openWindowsEpisodeDialog() async {
    final routeIndex = _selectedRouteIndex;
    final episodes = _routes[routeIndex].episodes;
    const rangeSize = 50;
    var dialogRange = (_selectedEpisodeIndex.clamp(0, math.max(0, episodes.length - 1))) ~/ rangeSize;

    final selected = await showDialog<int>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (dialogContext) => Theme(
        data: AppTheme.dark(),
        child: StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final start = dialogRange * rangeSize;
            final end = math.min(start + rangeSize, episodes.length);
            final visibleChips = [
              for (var i = start; i < end; i++)
                EpisodeChipData(
                  episodeId: episodes[i].id,
                  title: episodes[i].title,
                  isPlaying: i == _selectedEpisodeIndex,
                ),
            ];
            return AlertDialog(
              backgroundColor: AppTheme.netflixSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0x28FFFFFF), width: 1),
              ),
              titlePadding: const EdgeInsets.fromLTRB(22, 18, 22, 10),
              contentPadding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              title: Row(
                children: [
                  const Text(
                    '选集 · 全部剧集',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 10),
                  AppMetaPill(label: '共 ${episodes.length} 集'),
                  if (_routes.length > 1) ...[
                    const Spacer(),
                    Text(
                      _routes[routeIndex].name,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
              content: SizedBox(
                width: 580,
                height: 410,
                child: episodes.isEmpty
                    ? const Center(child: Text('本线路没有剧集'))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (episodes.length > rangeSize) ...[
                            SeriesRangeBar(
                              total: episodes.length,
                              current: dialogRange,
                              rangeSize: rangeSize,
                              onChanged: (r) =>
                                  setDialogState(() => dialogRange = r),
                            ),
                            const SizedBox(height: 12),
                          ],
                          Expanded(
                            child: SingleChildScrollView(
                              child: EpisodeFlowChips(
                                episodes: visibleChips,
                                darkSurface: true,
                                minChipWidth: 92,
                                onTap: (localIdx) => Navigator.of(
                                  dialogContext,
                                ).pop(start + localIdx),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              actions: [
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white70),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('关闭'),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (mounted && selected != null && selected != _selectedEpisodeIndex) {
      await _playEpisode(routeIndex: routeIndex, episodeIndex: selected);
    }
  }

  void _openAllEpisodesModal() {
    if (_routes.isEmpty) return;
    if (_windowsSeries) {
      unawaited(_openWindowsEpisodeDialog());
      return;
    }
    final eps = _routes[_selectedRouteIndex].episodes;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final tasks = sheetRef.watch(downloadTasksStreamProvider).value ??
              sheetRef.read(downloadServiceProvider).currentTasks;
          final chipItems = _buildEpisodeChips(
            eps,
            tasks,
            reversed: _reverseEpisodeOrder,
          );
          return DraggableScrollableSheet(
            initialChildSize: 0.65,
            minChildSize: 0.4,
            maxChildSize: 0.92,
            expand: false,
            builder: (ctx, scrollController) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        '全部选集（${eps.length}集）',
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: _reverseEpisodeOrder ? '切换正序' : '切换倒序',
                        onPressed: () {
                          setState(
                            () => _reverseEpisodeOrder = !_reverseEpisodeOrder,
                          );
                          Navigator.of(ctx).pop();
                          _openAllEpisodesModal();
                        },
                        icon: const Icon(Icons.swap_vert_rounded),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const Divider(),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: scrollController,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: EpisodeFlowChips(
                        episodes: chipItems,
                        onTap: (idx) {
                          final realIdx = _reverseEpisodeOrder
                              ? (eps.length - 1 - idx)
                              : idx;
                          Navigator.of(ctx).pop();
                          _playEpisode(
                            routeIndex: _selectedRouteIndex,
                            episodeIndex: realIdx,
                          );
                        },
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

  MediaItem _asCacheMediaItem() {
    final cover = _detail?.cover ?? widget.args.item?.cover;
    return widget.args.item ??
        MediaItem(
          id: _videoId,
          sourceId: widget.args.source.id,
          title: _videoTitle,
          cover: cover,
          detailTarget: widget.args.target,
        );
  }

  void _openBatchDownloadSheet() {
    if (_routes.isEmpty) return;
    showEpisodeCachePickerSheet(
      context,
      ref,
      widget.args.source,
      _asCacheMediaItem(),
      existingRoutes: _routes,
      initialRouteIndex: _selectedRouteIndex,
    );
  }

  void _cacheWholeSeries() {
    if (_routes.isEmpty) return;
    cacheWholeMedia(
      context,
      ref,
      widget.args.source,
      _asCacheMediaItem(),
      existingRoutes: _routes,
      routeIndex: _selectedRouteIndex,
    );
  }

  void _openCastDialog() {
    final stream = _playerController.activeStream;
    if (stream == null || stream.url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请等待当前剧集解析完成后再投屏')),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => DlnaCastSheet(
        stream: stream,
        title: '$_videoTitle ${_currentEpisode?.title ?? ''}'.trim(),
        currentPosition: _playerController.position,
        totalDuration: _playerController.duration,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_windowsSeries) ref.watch(appSettingsProvider);
    final theme = Theme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 840;
    final useWideTree = isWide || _isDesktopFullscreen;

    final page = PopScope(
      canPop: !_isDesktopFullscreen && !_windowsSeries,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isDesktopFullscreen) {
          _exitDesktopFullscreen();
        } else if (_windowsSeries) {
          _returnFromWindowsSeries();
        }
      },
      child: Scaffold(
        appBar: _windowsNeedsEpisodeSelection
            ? AppBar(
                title: Text(_videoTitle),
                leading: BackButton(onPressed: _returnFromWindowsSeries),
              )
            : null,
        backgroundColor: (_isDesktopFullscreen || _windowsSeries)
            ? Colors.black
            : (isWide ? theme.colorScheme.surface : null),
        body: _windowsNeedsEpisodeSelection
            ? Theme(
                data: AppTheme.dark(),
                child: Container(
                  color: AppTheme.netflixSurface,
                  child: ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      const Text(
                        '上次观看的剧集已不可用，请手动选择。原进度未改动。',
                        style: TextStyle(color: Colors.white70),
                      ),
                      const SizedBox(height: 16),
                      _buildRoutesAndEpisodesSection(
                        AppTheme.dark(),
                        isCompactDrawer: false,
                      ),
                    ],
                  ),
                ),
              )
            : _windowsSeries
                ? Container(
                    color: Colors.black,
                    child: _buildPlayerBox(showBackButton: true),
                  )
                : useWideTree
                    ? _buildWideCinemaLayout(theme)
                    : _buildMobilePortraitLayout(theme),
      ),
    );
    return _windowsSeries
        ? Theme(
            data: AppTheme.dark(),
            child: WindowsSeriesNavigation(
              autofocus: _windowsNeedsEpisodeSelection,
              onBack: _returnFromWindowsSeries,
              child: page,
            ),
          )
        : page;
  }

  Widget _buildPlayerBox({required bool showBackButton}) {
    return Stack(
      children: [
        YspPlayerSurface(
          controller: _playerController,
          title: _videoTitle,
          subtitle: _currentEpisode?.title,
          isFullscreen: _isDesktopFullscreen,
          showBackButton: showBackButton,
          onBack: _windowsSeries ? _returnFromWindowsSeries : null,
          windowsSeriesPlayback: _windowsSeries,
          extraTopActions: _windowsSeries ? _buildNetflixHudActions() : const [],
          onToggleFullscreen:
              _windowService.isSupported ? _toggleDesktopFullscreen : null,
          onExitFullscreen:
              _windowService.isSupported ? _exitDesktopFullscreen : null,
          onPreviousEpisode: _hasPreviousEpisode ? _playPreviousEpisode : null,
          hasNextEpisode: _hasNextEpisode,
          onNextEpisode: _playNextEpisode,
          isTheaterMode: _isTheaterMode,
          onToggleTheaterMode: _toggleTheaterMode,
          onOpenEpisodeDrawer: _openAllEpisodesModal,
          onRequestRetry: () => _playEpisode(
            routeIndex: _selectedRouteIndex,
            episodeIndex: _selectedEpisodeIndex,
            initialPositionMs: _windowsSeries ? _windowsRetryPositionMs : 0,
            exactResume: _windowsSeries && _windowsRetryExact,
          ),
        ),
        if (_resolvingStream)
          Container(
            color: Colors.black54,
            alignment: Alignment.center,
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: Colors.white),
                SizedBox(height: 10),
                Text(
                  '正在解析高速流媒体地址...',
                  style: TextStyle(color: Colors.white, fontSize: 12),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// 窄屏（< 840dp）上下布局：16:9 影院播放器 + 可滚动详情与线路选集
  Widget _buildMobilePortraitLayout(ThemeData theme) {
    if (_windowsSeries) {
      return LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: math.min(box.maxWidth * 9 / 16, box.maxHeight * .68),
              child: _buildPlayerBox(showBackButton: true),
            ),
            Expanded(child: _buildDetailsBody(theme, isWide: false)),
          ],
        ),
      );
    }
    return Column(
      children: [
        Container(
          color: Colors.black,
          child: SafeArea(
            bottom: false,
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: _buildPlayerBox(showBackButton: true),
            ),
          ),
        ),
        Expanded(
          child: _buildDetailsBody(theme, isWide: false),
        ),
      ],
    );
  }

  /// 宽屏（>= 840dp）左 64% 影院大屏 + 右 36% 选集/详情双栏抽屉布局；桌面真全屏或剧场模式时原地铺满不断流
  Widget _buildWideCinemaLayout(ThemeData theme) {
    final hideSidePanel = _isDesktopFullscreen || _isTheaterMode;
    return SafeArea(
      top: !_isDesktopFullscreen,
      bottom: !_isDesktopFullscreen,
      left: !_isDesktopFullscreen,
      right: !_isDesktopFullscreen,
      child: Row(
        children: [
          Expanded(
            flex: hideSidePanel ? 100 : 64,
            child: Container(
              color: Colors.black,
              child: Column(
                children: [
                  Expanded(
                    child: _buildPlayerBox(showBackButton: true),
                  ),
                ],
              ),
            ),
          ),
          if (!hideSidePanel)
            Expanded(
              flex: 36,
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  border: Border(
                    left: BorderSide(
                      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(
                            value: 0,
                            icon: Icon(Icons.view_module_rounded, size: 18),
                            label: Text('选集与换源'),
                          ),
                          ButtonSegment(
                            value: 1,
                            icon: Icon(Icons.info_outline_rounded, size: 18),
                            label: Text('影片详情与推荐'),
                          ),
                        ],
                        selected: {_desktopPanelTab},
                        onSelectionChanged: (set) {
                          setState(() => _desktopPanelTab = set.first);
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: _desktopPanelTab == 0
                          ? _buildWideEpisodesPanel(theme)
                          : _buildDetailsBody(theme, isWide: true),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildWideEpisodesPanel(ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return _buildLoadErrorCard(theme);
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildActionBar(theme),
        const SizedBox(height: 16),
        _buildRoutesAndEpisodesSection(theme, isCompactDrawer: true),
      ],
    );
  }

  Widget _buildDetailsBody(ThemeData theme, {required bool isWide}) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(child: _buildLoadErrorCard(theme));
    }

    final detail = _detail;
    final cover = detail?.cover ?? widget.args.item?.cover;
    final summaryText = detail?.summary.isNotEmpty == true
        ? detail!.summary
        : (widget.args.item?.summary ?? '暂无剧情简介');

    return RefreshIndicator(
      onRefresh: _loadInitialData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
        children: [
          // 标题与封面摘要卡片
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cover != null && cover.url.isNotEmpty) ...[
                SizedBox(
                  width: 82,
                  height: 114,
                  child: PlayerCoverImage(
                    resource: cover,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _videoTitle,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (detail?.score != null && detail!.score!.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.star_rounded,
                                  size: 14,
                                  color: Colors.amber,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  detail.score!,
                                  style: const TextStyle(
                                    color: Colors.amber,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (detail?.year != null && detail!.year!.isNotEmpty)
                          _MetaBadge(label: detail.year!),
                        if (detail?.region != null &&
                            detail!.region!.isNotEmpty)
                          _MetaBadge(label: detail.region!),
                        if (detail?.remarks != null &&
                            detail!.remarks!.isNotEmpty)
                          _MetaBadge(
                            label: detail.remarks!,
                            highlight: true,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '源：${widget.args.source.name}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),
          if (!isWide) ...[
            _buildActionBar(theme),
            const SizedBox(height: 16),
            _buildRoutesAndEpisodesSection(theme, isCompactDrawer: false),
            const SizedBox(height: 16),
          ],

          // 类型标签（点击跳转二级标签列表）
          if (detail != null && detail.tags.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: detail.tags.map((tag) {
                return ActionChip(
                  label: Text(tag, style: const TextStyle(fontSize: 12)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    context.push(
                      AppRoutePaths.tag,
                      extra: TagListRouteArgs(
                        source: widget.args.source,
                        target: PageTarget(type: 'tag', id: tag, title: tag),
                      ),
                    );
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
          ],

          // 演职员信息
          if (detail != null &&
              (detail.directors.isNotEmpty || detail.actors.isNotEmpty)) ...[
            if (detail.directors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '导演：${detail.directors.join(' / ')}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (detail.actors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  '主演：${detail.actors.join(' / ')}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],

          // 剧情简介可展开卡片
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '剧情简介',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: () =>
                          setState(() => _summaryExpanded = !_summaryExpanded),
                      child: Text(
                        _summaryExpanded ? '收起' : '展开全部',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  summaryText,
                  maxLines: _summaryExpanded ? 40 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.48),
                ),
              ],
            ),
          ),

          // 相关推荐视频
          if (detail != null && detail.recommendations.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              '相关推荐',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: isWide ? 2 : 3,
                mainAxisSpacing: 12,
                crossAxisSpacing: 10,
                childAspectRatio: 0.62,
              ),
              itemCount: detail.recommendations.length,
              itemBuilder: (ctx, idx) {
                final rec = detail.recommendations[idx];
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    final target = rec.detailTarget ??
                        PageTarget(
                          type: 'detail',
                          id: rec.id,
                          title: rec.title,
                        );
                    context.push(
                      AppRoutePaths.detail,
                      extra: DetailRouteArgs(
                        source: widget.args.source,
                        target: target,
                        item: rec,
                      ),
                    );
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            PlayerCoverImage(
                              resource: rec.cover,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            if (rec.score != null && rec.score!.isNotEmpty)
                              Positioned(
                                right: 5,
                                bottom: 5,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.7),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    rec.score!,
                                    style: const TextStyle(
                                      color: Colors.amberAccent,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        rec.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildNetflixHudActions() {
    return [
      StreamBuilder<bool>(
        stream: _db.watchIsFavorite(widget.args.source.id, _videoId),
        initialData: false,
        builder: (context, snap) {
          final isFav = snap.data ?? false;
          return IconButton(
            tooltip: isFav ? '取消追剧收藏' : '追剧收藏',
            color: isFav ? AppTheme.netflixRed : Colors.white,
            onPressed: _toggleFavorite,
            icon: Icon(
              isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              size: 20,
            ),
          );
        },
      ),
      Padding(
        padding: const EdgeInsets.only(right: 4),
        child: ListenableBuilder(
          listenable: _playerController,
          builder: (context, _) {
            final enabled = _playerController.autoPlayNext;
            return FilterChip(
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: Colors.black.withValues(alpha: 0.45),
              selectedColor: Colors.white.withValues(alpha: 0.2),
              checkmarkColor: Colors.white,
              side: BorderSide(
                color: enabled ? Colors.white60 : Colors.white24,
                width: 0.85,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
              labelStyle: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
              label: const Text('自动播放下一集'),
              selected: enabled,
              onSelected: (value) {
                _playerController.setAutoPlayNext(value);
                unawaited(
                  ref
                      .read(appSettingsProvider.notifier)
                      .updateSettings(
                        (settings) => settings.copyWith(autoPlayNext: value),
                      ),
                );
              },
            );
          },
        ),
      ),
    ];
  }

  List<Widget> _windowsPlaybackActions() {
    final legacyKeys =
        ref.read(appSettingsProvider).value?.windowsSeriesLegacyKeys ?? false;
    final theme = Theme.of(context);
    final appColors = context.appColors;
    return [
      ListenableBuilder(
        listenable: _playerController,
        builder: (context, _) {
          final enabled = _playerController.autoPlayNext;
          return FilterChip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: appColors.mutedSurface,
            selectedColor: theme.colorScheme.secondaryContainer,
            checkmarkColor: theme.colorScheme.onSecondaryContainer,
            side: BorderSide(
              color: enabled ? theme.colorScheme.primary : appColors.cardBorder,
              width: enabled ? 1.0 : 0.8,
            ),
            labelStyle: TextStyle(
              color: theme.colorScheme.onSurface,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
            label: const Text('自动播放下一集'),
            selected: enabled,
            onSelected: (value) {
              _playerController.setAutoPlayNext(value);
              unawaited(
                ref
                    .read(appSettingsProvider.notifier)
                    .updateSettings(
                      (settings) => settings.copyWith(autoPlayNext: value),
                    ),
              );
            },
          );
        },
      ),
      if (!legacyKeys)
        Tooltip(
          message: '画布：空格/Enter 播放或暂停；方向键跳转十秒/调音量；M 静音；F 全屏；Esc 退出全屏。Alt+← 返回。',
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: appColors.mutedSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: appColors.cardBorder, width: 0.8),
            ),
            child: Icon(
              Icons.keyboard_outlined,
              size: 16,
              color: appColors.subtleText,
            ),
          ),
        ),
    ];
  }

  Widget _buildActionBar(ThemeData theme) {
    final originUrl = _detail?.originUrl;
    return StreamBuilder<bool>(
      stream: _db.watchIsFavorite(widget.args.source.id, _videoId),
      initialData: false,
      builder: (context, snap) {
        final isFav = snap.data ?? false;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: _toggleFavorite,
              icon: Icon(
                isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: isFav ? Colors.redAccent : null,
                size: 18,
              ),
              label: Text(isFav ? '已收藏' : '追剧收藏'),
            ),
            if (_windowsSeries) ..._windowsPlaybackActions(),
            if (widget.args.item?.canDownload ?? true) ...[
              OutlinedButton.icon(
                onPressed: _routes.isEmpty ? null : _cacheWholeSeries,
                icon: const Icon(Icons.download_for_offline_rounded, size: 18),
                label: const Text('缓存整部剧'),
              ),
              OutlinedButton.icon(
                onPressed: _routes.isEmpty ? null : _openBatchDownloadSheet,
                icon: const Icon(Icons.checklist_rounded, size: 18),
                label: const Text('选集缓存'),
              ),
            ],
            if (!_windowsSeries)
              OutlinedButton.icon(
                onPressed: _openCastDialog,
                icon: const Icon(Icons.cast_rounded, size: 18),
                label: const Text('投屏'),
              ),
            if (originUrl != null && originUrl.trim().isNotEmpty)
              PopupMenuButton<String>(
                tooltip: '来源站点操作',
                onSelected: (action) async {
                  if (action == 'copy') {
                    await Clipboard.setData(ClipboardData(text: originUrl));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制来源网页链接')),
                      );
                    }
                  } else if (action == 'open') {
                    final uri = Uri.tryParse(originUrl);
                    if (uri != null) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  }
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem(
                    value: 'copy',
                    child: Text('复制源站链接（${_detail?.originName ?? '网页'}）'),
                  ),
                  const PopupMenuItem(
                    value: 'open',
                    child: Text('浏览器打开来源页'),
                  ),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.public_rounded, size: 17),
                      SizedBox(width: 6),
                      Text('源站', style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildRoutesAndEpisodesSection(
    ThemeData theme, {
    required bool isCompactDrawer,
  }) {
    if (_routes.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Text('该影片暂未返回可用播放线路'),
      );
    }

    final currentRoute = _routes[_selectedRouteIndex.clamp(0, _routes.length - 1)];
    final eps = currentRoute.episodes;
    final tasks = ref.watch(downloadTasksStreamProvider).value ??
        ref.read(downloadServiceProvider).currentTasks;
    final chipItems = _buildEpisodeChips(
      eps,
      tasks,
      reversed: _reverseEpisodeOrder,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 线路切换 Tabs
        if (_routes.length > 1)
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _routes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, idx) {
                final r = _routes[idx];
                final selected = idx == _selectedRouteIndex;
                return ChoiceChip(
                  label: Text('${r.name} (${r.episodes.length})'),
                  selected: selected,
                  onSelected: (_) {
                    final targetEp = _selectedEpisodeIndex
                        .clamp(0, (r.episodes.length - 1).clamp(0, 9999));
                    if (_windowsNeedsEpisodeSelection) {
                      setState(() {
                        _selectedRouteIndex = idx;
                        _selectedEpisodeIndex = 0;
                      });
                    } else {
                      _playEpisode(routeIndex: idx, episodeIndex: targetEp);
                    }
                  },
                );
              },
            ),
          ),
        if (_routes.length > 1) const SizedBox(height: 12),

        Row(
          children: [
            Text(
              _windowsSeries ? '选集 · 全部剧集（${eps.length}集）' : '选集播放（${eps.length}集）',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: _reverseEpisodeOrder ? '切换正序' : '切换倒序',
              onPressed: () {
                setState(() => _reverseEpisodeOrder = !_reverseEpisodeOrder);
              },
              icon: Icon(
                _reverseEpisodeOrder
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded,
                size: 18,
              ),
            ),
            if (!isCompactDrawer && !_windowsSeries)
              TextButton.icon(
                onPressed: _openAllEpisodesModal,
                icon: const Icon(Icons.unfold_more_rounded, size: 16),
                label: const Text('全屏选集'),
              ),
          ],
        ),
        const SizedBox(height: 8),

        if (_windowsSeries && eps.length > 50) ...[
          SeriesRangeBar(
            total: eps.length,
            current: _windowsPanelRange.clamp(0, (eps.length - 1) ~/ 50),
            onChanged: (r) => setState(() => _windowsPanelRange = r),
          ),
          const SizedBox(height: 10),
        ],

        // 统一采用自适应宽度流布局标签展现剧集，避免固定宽度折叠截断
        Builder(
          builder: (context) {
            final useRange = _windowsSeries && eps.length > 50;
            final safeRange = useRange
                ? _windowsPanelRange.clamp(0, (eps.length - 1) ~/ 50)
                : 0;
            final start = useRange ? safeRange * 50 : 0;
            final end = useRange
                ? math.min(start + 50, chipItems.length)
                : chipItems.length;
            final visibleChips = useRange
                ? chipItems.sublist(start, end)
                : chipItems;
            return EpisodeFlowChips(
              episodes: visibleChips,
              onTap: (idx) {
                final listIdx = start + idx;
                final realIdx =
                    _reverseEpisodeOrder ? (eps.length - 1 - listIdx) : listIdx;
                _playEpisode(
                  routeIndex: _selectedRouteIndex,
                  episodeIndex: realIdx,
                );
              },
            );
          },
        ),
      ],
    );
  }

  Widget _buildLoadErrorCard(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 46,
            color: theme.colorScheme.error,
          ),
          const SizedBox(height: 10),
          Text(
            _loadError ?? '加载失败',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _loadInitialData,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('重试加载'),
          ),
        ],
      ),
    );
  }
}

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlight
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: highlight
              ? theme.colorScheme.onPrimaryContainer
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

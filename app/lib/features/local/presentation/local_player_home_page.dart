import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/downloads/download_models.dart';
import '../../../core/downloads/media_cache_actions.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/storage/device_storage_service.dart';
import '../../../shared/widgets/media_cache_badge.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/series_design_system.dart';
import '../../../shared/widgets/state_views.dart';
import '../../../shared/widgets/windows_series_navigation.dart';
import '../../player/application/windows_series.dart';
import '../widgets/local_scan_dirs_sheet.dart';

/// 单个远程解析源在首页中的缓存状态（切换标签或切回本地时不丢失数据）。
class _RemoteSourceFeedState {
  _RemoteSourceFeedState();

  bool loadingTabs = false;
  bool loadingPage = false;
  bool loadingMore = false;
  bool hasMore = false;
  int nextPage = 2;
  List<CategoryTab> tabs = const [];
  int selectedTabIndex = 0;
  List<MediaItem> items = const [];
  YspException? error;
  bool initialized = false;
}

/// 统一极简主屏：无底部导航栏，顶部支持「本地」与各已导入解析源一键切换，
/// 下载与设置等次级入口统一收纳在右上角菜单与二级页面中。
class LocalPlayerHomePage extends ConsumerStatefulWidget {
  const LocalPlayerHomePage({super.key});

  @override
  ConsumerState<LocalPlayerHomePage> createState() =>
      _LocalPlayerHomePageState();
}

class _LocalPlayerHomePageState extends ConsumerState<LocalPlayerHomePage>
    with WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();
  final _seriesCardAnchors = <String, GlobalKey>{};

  // 本地视频扫描与筛选状态
  bool _loadingLocal = true;
  bool _permissionDenied = false;
  bool _isGridMode = true;
  String _selectedFolder = '全部';
  List<DeviceVideoItem> _videos = const [];

  // 各远程解析源内容缓存（按 sourceId 隔离）
  final Map<String, _RemoteSourceFeedState> _sourceFeeds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    _scanLocalVideos();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统权限设置页返回时自动重扫，提升无感体验
    if (state == AppLifecycleState.resumed && _permissionDenied) {
      _scanLocalVideos();
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final activeId = ref.read(activeSourceIdProvider);
    if (activeId == null) return;

    final visibleSources =
        ref.read(installedSourcesProvider).value ?? const [];
    InstalledSourceEntry? activeEntry;
    for (final entry in visibleSources) {
      if (entry.manifest.id == activeId) {
        activeEntry = entry;
        break;
      }
    }
    if (activeEntry == null) return;

    final feedState = _sourceFeeds[activeId];
    if (feedState == null || feedState.loadingMore || !feedState.hasMore) {
      return;
    }

    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      _loadMoreSourcePage(activeEntry.manifest);
    }
  }

  Future<void> _scanLocalVideos() async {
    if (mounted) {
      setState(() => _loadingLocal = true);
    }
    final storage = ref.read(deviceStorageServiceProvider);
    final res = await storage.scanDeviceVideos();
    if (!mounted) return;
    setState(() {
      _loadingLocal = false;
      _permissionDenied = res.permissionDenied;
      _videos = res.items;
    });
  }

  Future<void> _requestPermissionAndScan() async {
    final storage = ref.read(deviceStorageServiceProvider);
    final granted = await storage.requestVideoPermission();
    if (!mounted) return;
    if (granted) {
      await _scanLocalVideos();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未授予视频读取权限，您也可以手动挑选视频文件播放')),
      );
    }
  }

  Future<void> _pickManualVideos() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: '挑选本地视频文件',
        type: FileType.video,
      );
      if (files.isEmpty) return;

      final paths = files
          .map((f) => f.path)
          .whereType<String>()
          .where((e) => e.isNotEmpty)
          .toList();
      if (paths.isEmpty) return;

      final storage = ref.read(deviceStorageServiceProvider);
      final added = await storage.addManualVideoFiles(paths);
      await _scanLocalVideos();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(added > 0 ? '已添加 $added 个本地视频' : '所选视频已在列表中'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('选择视频失败：$e')),
      );
    }
  }

  Future<void> _openScanDirsSheet() async {
    final changed = await showLocalScanDirsSheet(context);
    if (changed && mounted) {
      await _scanLocalVideos();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('扫描完成，共发现 ${_videos.length} 个本地视频')),
      );
    }
  }

  void _openVideoSourcesHub() {
    context.push(AppRoutePaths.sources);
  }

  void _selectSourceTab(
    String? sourceId, {
    SourceManifest? manifest,
  }) {
    ref.read(activeSourceIdProvider.notifier).select(sourceId);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    if (sourceId != null && manifest != null) {
      _ensureSourceLoaded(manifest);
    }
  }

  Future<void> _ensureSourceLoaded(
    SourceManifest source, {
    bool forceRefresh = false,
  }) async {
    final feed = _sourceFeeds.putIfAbsent(
      source.id,
      () => _RemoteSourceFeedState(),
    );
    if (feed.initialized && !forceRefresh) return;
    if (feed.loadingTabs) return;

    feed.initialized = true;
    feed.loadingTabs = true;
    feed.error = null;
    if (mounted) setState(() {});

    final exec = ref.read(sourceExecutionServiceProvider);
    try {
      final tabs = await exec.loadHomeTabs(source);
      if (!mounted) return;
      final effectiveTabs = tabs.isNotEmpty
          ? tabs
          : const [
              CategoryTab(
                id: 'home',
                title: '推荐',
                target: PageTarget(type: 'home', id: ''),
              ),
            ];
      feed.tabs = effectiveTabs;
      feed.selectedTabIndex =
          feed.selectedTabIndex.clamp(0, effectiveTabs.length - 1);
      feed.loadingTabs = false;
      setState(() {});
      await _loadSourceTabContent(source, feed.selectedTabIndex);
    } on YspException catch (e) {
      if (!mounted) return;
      feed.loadingTabs = false;
      feed.error = e;
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      feed.loadingTabs = false;
      feed.error = YspException(
        YspErrorCode.parseError,
        '加载分类失败：$e',
        sourceId: source.id,
        cause: e,
      );
      setState(() {});
    }
  }

  Future<void> _loadSourceTabContent(
    SourceManifest source,
    int tabIndex,
  ) async {
    final feed = _sourceFeeds.putIfAbsent(
      source.id,
      () => _RemoteSourceFeedState(),
    );
    if (feed.tabs.isEmpty) return;
    final clampedIndex = tabIndex.clamp(0, feed.tabs.length - 1);
    final tab = feed.tabs[clampedIndex];

    feed.selectedTabIndex = clampedIndex;
    feed.loadingPage = true;
    feed.error = null;
    if (mounted) setState(() {});

    final exec = ref.read(sourceExecutionServiceProvider);
    try {
      final page = await exec.loadSectionPage(
        source,
        tab.target,
        page: 1,
      );
      if (!mounted || feed.selectedTabIndex != clampedIndex) return;
      feed.loadingPage = false;
      feed.items = page.allItems;
      feed.hasMore = page.hasMore;
      feed.nextPage = page.nextPage ?? 2;
      setState(() {});
    } on YspException catch (e) {
      if (!mounted) return;
      feed.loadingPage = false;
      feed.error = e;
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      feed.loadingPage = false;
      feed.error = YspException(
        YspErrorCode.parseError,
        '加载内容失败：$e',
        sourceId: source.id,
        cause: e,
      );
      setState(() {});
    }
  }

  Future<void> _loadMoreSourcePage(SourceManifest source) async {
    final feed = _sourceFeeds[source.id];
    if (feed == null ||
        feed.tabs.isEmpty ||
        feed.loadingMore ||
        !feed.hasMore) {
      return;
    }
    final tab = feed.tabs[feed.selectedTabIndex.clamp(0, feed.tabs.length - 1)];
    feed.loadingMore = true;
    if (mounted) setState(() {});

    final exec = ref.read(sourceExecutionServiceProvider);
    try {
      final page = await exec.loadSectionPage(
        source,
        tab.target,
        page: feed.nextPage,
      );
      if (!mounted) return;
      final seen = feed.items.map((e) => e.id).toSet();
      final incoming =
          page.allItems.where((e) => !seen.contains(e.id)).toList();
      feed.items = [...feed.items, ...incoming];
      feed.hasMore = page.hasMore && incoming.isNotEmpty;
      feed.nextPage = page.nextPage ?? (feed.nextPage + 1);
      feed.loadingMore = false;
      setState(() {});
    } catch (_) {
      if (mounted) {
        feed.loadingMore = false;
        setState(() {});
      }
    }
  }

  List<String> get _folderOptions {
    final set = <String>{};
    for (final v in _videos) {
      if (v.folderName.trim().isNotEmpty) {
        set.add(v.folderName.trim());
      }
    }
    final sorted = set.toList()..sort();
    return ['全部', ...sorted];
  }

  void _openInShortPlayer(
    List<DeviceVideoItem> list,
    int index, {
    int initialPositionMs = 0,
  }) {
    if (list.isEmpty) return;
    context.push(
      AppRoutePaths.shortFeed,
      extra: ShortFeedRouteArgs(
        items: list.map((e) => e.toMediaItem()).toList(),
        initialIndex: index.clamp(0, list.length - 1),
        isLocalFeed: true,
        initialPositionMs: initialPositionMs,
      ),
    );
  }

  void _openRemoteShortFeed(
    SourceManifest source,
    _RemoteSourceFeedState feed,
    int index,
  ) {
    if (feed.items.isEmpty) return;
    final activeTab = feed.tabs.isNotEmpty
        ? feed.tabs[feed.selectedTabIndex.clamp(0, feed.tabs.length - 1)]
        : null;
    context.push(
      AppRoutePaths.shortFeed,
      extra: ShortFeedRouteArgs(
        source: source,
        items: feed.items,
        initialIndex: index.clamp(0, feed.items.length - 1),
        moreTarget: activeTab?.target,
        isLocalFeed: false,
      ),
    );
  }

  void _resumeLastLocalHistory(WatchHistory latest) {
    final idx = _videos.indexWhere(
      (v) => v.path == latest.videoId || v.id == latest.videoId,
    );
    if (idx >= 0) {
      _openInShortPlayer(
        _videos,
        idx,
        initialPositionMs: latest.positionMs,
      );
      return;
    }
    // 若列表尚未扫描到该文件，尝试直接以单条记录唤醒播放
    final directPath =
        latest.episodeId.isNotEmpty ? latest.episodeId : latest.videoId;
    if (!kIsWeb && File(directPath).existsSync()) {
      context.push(
        AppRoutePaths.shortFeed,
        extra: ShortFeedRouteArgs(
          items: [
            MediaItem(
              id: latest.videoId,
              sourceId: 'local.device',
              title: latest.title,
              cover: MediaCoverImage.decodeFlexible(latest.coverUrl) ??
                  MediaResource(url: directPath),
              playStream: PlayableStream(url: directPath),
              isShortVideo: true,
            ),
          ],
          initialIndex: 0,
          isLocalFeed: true,
          initialPositionMs: latest.positionMs,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('原视频文件已移动或删除')),
      );
    }
  }

  Future<void> _confirmRemoveManual(DeviceVideoItem item) async {
    if (!item.isUserAdded) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移出列表'),
        content: Text('仅将「${item.title}」从当前播放列表中移除，不会删除设备原始文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref
          .read(deviceStorageServiceProvider)
          .removeManualVideoFile(item.path);
      await _scanLocalVideos();
    }
  }

  void _handleMenuAction(String action) {
    switch (action) {
      case 'video_sources':
        _openVideoSourcesHub();
        break;
      case 'add_local_videos':
        _pickManualVideos();
        break;
      case 'scan_dirs':
        _openScanDirsSheet();
        break;
      case 'toggle_view':
        setState(() => _isGridMode = !_isGridMode);
        break;
      case 'rescan_local':
        _scanLocalVideos();
        break;
      case 'downloads':
        context.push(AppRoutePaths.downloads);
        break;
      case 'favorites':
        context.push('${AppRoutePaths.library}?tab=1');
        break;
      case 'history':
        context.push('${AppRoutePaths.library}?tab=0');
        break;
      case 'settings':
        context.push(AppRoutePaths.settings);
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final showHidden =
        ref.watch(appSettingsProvider).value?.showHiddenSources ?? false;
    final visibleSources =
        ref.watch(installedSourcesProvider).value ?? const [];
    final selectedSourceId = ref.watch(activeSourceIdProvider);

    InstalledSourceEntry? activeEntry;
    if (selectedSourceId != null) {
      for (final entry in visibleSources) {
        if (entry.manifest.id == selectedSourceId) {
          activeEntry = entry;
          break;
        }
      }
    }

    // 选中远程源且尚未初始化加载时，在帧后拉取该源首页数据
    if (activeEntry != null) {
      final feed = _sourceFeeds[activeEntry.manifest.id];
      if (feed == null || (!feed.initialized && !feed.loadingTabs)) {
        final targetManifest = activeEntry.manifest;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _ensureSourceLoaded(targetManifest);
        });
      }
    }

    final isLocalMode = activeEntry == null;
    final supportsSearch = activeEntry != null &&
        (activeEntry.manifest.capabilities.isEmpty ||
            activeEntry.manifest.capabilities
                .contains(SourceCapability.search));

    final downloadService = ref.watch(downloadServiceProvider);
    final downloadGroupMap = ref.watch(downloadGroupMapProvider);
    final histories = ref.watch(watchHistoriesProvider).value ?? const [];
    WatchHistory? latestLocal;
    for (final h in histories) {
      if (h.sourceId == 'local.device') {
        latestLocal = h;
        break;
      }
    }

    final folders = _folderOptions;
    final activeFolder =
        folders.contains(_selectedFolder) ? _selectedFolder : '全部';
    final displayedVideos = activeFolder == '全部'
        ? _videos
        : _videos.where((v) => v.folderName == activeFolder).toList();

    final remoteFeed =
        activeEntry != null ? _sourceFeeds[activeEntry.manifest.id] : null;

    final windowsSeries = ref.watch(windowsSeriesProvider);
    final sourceById = {
      for (final entry in visibleSources) entry.manifest.id: entry.manifest,
    };
    final page = Scaffold(
      backgroundColor: windowsSeries ? AppTheme.netflixBlack : null,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async {
            if (activeEntry == null) {
              await _scanLocalVideos();
            } else {
              await _ensureSourceLoaded(activeEntry.manifest, forceRefresh: true);
            }
          },
          child: CustomScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (windowsSeries)
                SliverToBoxAdapter(
                  child: _buildNetflixTopBar(
                    context: context,
                    visibleSources: visibleSources,
                    activeEntry: activeEntry,
                    showHidden: showHidden,
                    isLocalMode: isLocalMode,
                    downloadService: downloadService,
                  ),
                )
              else ...[
              // 顶部 1 行极简标题与动作图标
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 14, 8),
                  child: Row(
                    children: [
                      GestureDetector(
                        onLongPress: () {
                          ref
                              .read(appSettingsProvider.notifier)
                              .toggleHiddenSourcesVisible();
                          final next = !(ref
                                  .read(appSettingsProvider)
                                  .value
                                  ?.showHiddenSources ??
                              false);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                next ? '已显示全部隐藏来源' : '已隐藏私密来源',
                              ),
                            ),
                          );
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '影曜',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.6,
                              ),
                            ),
                            if (showHidden) ...[
                              const SizedBox(width: 7),
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: colors.accentRed,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const Spacer(),
                      if (supportsSearch || windowsSeries) ...[
                        _HeaderIconButton(
                          tooltip: '搜索片源',
                          icon: Icons.search_rounded,
                          onTap: () {
                            context.push(
                              AppRoutePaths.search,
                              extra: SearchRouteArgs(
                                initialSourceId: activeEntry?.manifest.id,
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 8),
                      ],
                      // 下载管理直达入口（带活跃任务角标）
                      StreamBuilder<List<DownloadTaskRecord>>(
                        stream: downloadService.tasksStream,
                        initialData: downloadService.currentTasks,
                        builder: (context, snapshot) {
                          final tasks =
                              snapshot.data ?? const <DownloadTaskRecord>[];
                          final activeCount = tasks
                              .where(
                                (t) =>
                                    t.status == DownloadStatus.downloading ||
                                    t.status == DownloadStatus.queued,
                              )
                              .length;
                          return _HeaderIconButton(
                            tooltip: '下载管理',
                            icon: Icons.download_rounded,
                            badgeCount: activeCount,
                            onTap: () => context.push(AppRoutePaths.downloads),
                          );
                        },
                      ),
                      const SizedBox(width: 8),
                      // 右上角收纳菜单（替代底部 Nav）
                      PopupMenuButton<String>(
                        tooltip: '更多菜单',
                        onSelected: _handleMenuAction,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        position: PopupMenuPosition.under,
                        itemBuilder: (ctx) => [
                          const PopupMenuItem(
                            value: 'video_sources',
                            child: _MenuEntryRow(
                              icon: Icons.dns_outlined,
                              label: '视频源',
                            ),
                          ),
                          const PopupMenuDivider(),
                          if (isLocalMode) ...[
                            const PopupMenuItem(
                              value: 'scan_dirs',
                              child: _MenuEntryRow(
                                icon: Icons.folder_copy_outlined,
                                label: '设置扫描目录',
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'add_local_videos',
                              child: _MenuEntryRow(
                                icon: Icons.video_call_outlined,
                                label: '添加单个视频文件',
                              ),
                            ),
                            PopupMenuItem(
                              value: 'toggle_view',
                              child: _MenuEntryRow(
                                icon: _isGridMode
                                    ? Icons.view_agenda_outlined
                                    : Icons.grid_view_rounded,
                                label: _isGridMode ? '切换列表视图' : '切换网格视图',
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'rescan_local',
                              child: _MenuEntryRow(
                                icon: Icons.refresh_rounded,
                                label: '重新扫描本地视频',
                              ),
                            ),
                            const PopupMenuDivider(),
                          ],
                          const PopupMenuItem(
                            value: 'downloads',
                            child: _MenuEntryRow(
                              icon: Icons.download_done_rounded,
                              label: '下载管理',
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'favorites',
                            child: _MenuEntryRow(
                              icon: Icons.favorite_border_rounded,
                              label: '我的收藏',
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'history',
                            child: _MenuEntryRow(
                              icon: Icons.history_rounded,
                              label: '观看历史',
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'settings',
                            child: _MenuEntryRow(
                              icon: Icons.settings_outlined,
                              label: '设置',
                            ),
                          ),
                        ],
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: colors.mutedSurface,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(Icons.more_horiz_rounded, size: 20),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // 顶部一排来源切换条（本地 | 各已导入源 | + 导入）
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 44,
                  child: ListView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 4,
                    ),
                    scrollDirection: Axis.horizontal,
                    children: [
                      _SourceSwitchPill(
                        label: '本地',
                        icon: Icons.smartphone_rounded,
                        selected: activeEntry == null,
                        onTap: () => _selectSourceTab(null),
                      ),
                      for (final entry in visibleSources) ...[
                        const SizedBox(width: 8),
                        _SourceSwitchPill(
                          label: entry.manifest.name,
                          selected: activeEntry?.manifest.id == entry.manifest.id,
                          onTap: () => _selectSourceTab(
                            entry.manifest.id,
                            manifest: entry.manifest,
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      _SourceImportPill(
                        onTap: _openVideoSourcesHub,
                      ),
                    ],
                  ),
                ),
              ),
              ],

              if (windowsSeries &&
                  activeEntry != null &&
                  remoteFeed != null &&
                  remoteFeed.items.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildNetflixBillboard(
                    source: activeEntry.manifest,
                    feed: remoteFeed,
                    histories: histories,
                  ),
                ),

              if (windowsSeries)
                SliverToBoxAdapter(
                  child: _buildSeriesContinueArea(histories, sourceById),
                ),

              // 主体内容：根据当前选中的来源切换本地或远程源列表
              if (activeEntry == null) ...[
                // 最近一次本地观看续播轻条
                if (latestLocal != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
                      child: _ContinueWatchingPill(
                        record: latestLocal,
                        onTap: () => _resumeLastLocalHistory(latestLocal!),
                      ),
                    ),
                  ),

                // 本地文件夹筛选胶囊条 + 快捷「扫描目录」入口
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 40,
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                      scrollDirection: Axis.horizontal,
                      children: [
                        GestureDetector(
                          onTap: _openScanDirsSheet,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colors.mutedSurface,
                              borderRadius: BorderRadius.circular(
                                theme.brightness == Brightness.dark ? 6 : 14,
                              ),
                              border: Border.all(
                                color: colors.cardBorder,
                                width: 0.75,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.create_new_folder_outlined,
                                  size: 14,
                                  color: theme.colorScheme.onSurface,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '扫描目录',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (folders.length > 2)
                          for (final folder in folders) ...[
                            const SizedBox(width: 8),
                            _SecondaryFilterPill(
                              label: folder,
                              selected: folder == activeFolder,
                              onTap: () =>
                                  setState(() => _selectedFolder = folder),
                            ),
                          ],
                      ],
                    ),
                  ),
                ),

                if (_loadingLocal && _videos.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                  )
                else if (displayedVideos.isEmpty)
                  _buildLocalEmptySliver(windowsSeries)
                else if (_isGridMode)
                  SliverLayoutBuilder(
                    builder: (ctx, constraints) {
                      final w = constraints.crossAxisExtent;
                      final cols = w >= 1000
                          ? 5
                          : (w >= 700 ? 4 : (w >= 480 ? 3 : 2));
                      return SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                        sliver: SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            mainAxisSpacing: 16,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.64,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (ctx, idx) {
                              final item = displayedVideos[idx];
                              return _LocalVideoPosterCard(
                                item: item,
                                colorIndex: idx,
                                onTap: () =>
                                    _openInShortPlayer(displayedVideos, idx),
                                onLongPress: item.isUserAdded
                                    ? () => _confirmRemoveManual(item)
                                    : null,
                              );
                            },
                            childCount: displayedVideos.length,
                          ),
                        ),
                      );
                    },
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    sliver: SliverList.separated(
                      itemCount: displayedVideos.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (ctx, idx) {
                        final item = displayedVideos[idx];
                        return _LocalVideoListTile(
                          item: item,
                          onTap: () =>
                              _openInShortPlayer(displayedVideos, idx),
                          onLongPress: item.isUserAdded
                              ? () => _confirmRemoveManual(item)
                              : null,
                        );
                      },
                    ),
                  ),
              ] else ...[
                // 选中远程源时的分类筛选胶囊条
                if (remoteFeed != null && remoteFeed.tabs.length > 1)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 40,
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 4,
                        ),
                        scrollDirection: Axis.horizontal,
                        itemCount: remoteFeed.tabs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (ctx, idx) {
                          final tab = remoteFeed.tabs[idx];
                          final selected = idx == remoteFeed.selectedTabIndex;
                          return _SecondaryFilterPill(
                            label: tab.title,
                            selected: selected,
                            onTap: () => _loadSourceTabContent(
                              activeEntry!.manifest,
                              idx,
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                if (remoteFeed == null ||
                    remoteFeed.loadingTabs ||
                    (remoteFeed.loadingPage && remoteFeed.items.isEmpty))
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                  )
                else if (remoteFeed.error != null && remoteFeed.items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: AppErrorView(
                      error: remoteFeed.error!,
                      onRetry: () => _ensureSourceLoaded(
                        activeEntry!.manifest,
                        forceRefresh: true,
                      ),
                      secondaryLabel: '查看运行日志',
                      onSecondaryAction: () =>
                          context.push(AppRoutePaths.sourceLogs),
                    ),
                  )
                else if (remoteFeed.items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: AppEmptyView(
                      icon: Icons.movie_filter_outlined,
                      title: '当前分类暂无内容',
                      subtitle: '可以切换上方分类标签，或点击右上角搜索查找作品。',
                      actionLabel: '重新加载',
                      onAction: () => _loadSourceTabContent(
                        activeEntry!.manifest,
                        remoteFeed.selectedTabIndex,
                      ),
                    ),
                  )
                else ...[
                  if (windowsSeries && remoteFeed.items.length >= 3)
                    SliverToBoxAdapter(
                      child: _buildNetflixTop10Rail(
                        source: activeEntry.manifest,
                        feed: remoteFeed,
                      ),
                    ),
                  if (windowsSeries)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 6),
                        child: Text(
                          '全部热播剧集',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                    ),
                  SliverLayoutBuilder(
                    builder: (ctx, constraints) {
                      final w = constraints.crossAxisExtent;
                      final cols = w >= 1000
                          ? 5
                          : (w >= 700 ? 4 : (w >= 480 ? 3 : 2));
                      return SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                        sliver: SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            mainAxisSpacing: 16,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.60,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (ctx, idx) {
                              final item = remoteFeed.items[idx];
                              final cacheGroup =
                                  downloadGroupMap['${activeEntry!.manifest.id}::${item.id}'] ??
                                  downloadGroupMap['${item.sourceId}::${item.id}'];
                              return _RemotePosterGridCard(
                                item: item,
                                cacheGroup: cacheGroup,
                                desktopInteraction: windowsSeries,
                                onTap: () {
                                  final source = activeEntry!.manifest;
                                  final target = windowsSeries ? windowsSeriesTarget(item) : null;
                                  if (target != null) {
                                    context.push(
                                      AppRoutePaths.windowsSeries,
                                      extra: DetailRouteArgs(source: source, target: target, item: item),
                                    );
                                  } else {
                                    _openRemoteShortFeed(source, remoteFeed, idx);
                                  }
                                },
                                onLongPress: () => showMediaLongPressActionSheet(
                                  context,
                                  ref: ref,
                                  source: activeEntry!.manifest,
                                  item: item,
                                  onPlay: () => _openRemoteShortFeed(
                                    activeEntry!.manifest,
                                    remoteFeed,
                                    idx,
                                  ),
                                ),
                              );
                            },
                            childCount: remoteFeed.items.length,
                          ),
                        ),
                      );
                    },
                  ),
                  if (remoteFeed.loadingMore)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ],
            ],
          ),
        ),
      ),
    );
    return windowsSeries
        ? Theme(
            data: AppTheme.dark(),
            child: WindowsSeriesNavigation(
              autofocus: true,
              onFind: () => context.push(
                AppRoutePaths.search,
                extra: SearchRouteArgs(initialSourceId: activeEntry?.manifest.id),
              ),
              child: page,
            ),
          )
        : page;
  }

  void _openSeriesOrShort(
    SourceManifest source,
    _RemoteSourceFeedState feed,
    int index,
  ) {
    final item = feed.items[index];
    final target = windowsSeriesTarget(item);
    if (target != null) {
      context.push(
        AppRoutePaths.windowsSeries,
        extra: DetailRouteArgs(source: source, target: target, item: item),
      );
    } else {
      _openRemoteShortFeed(source, feed, index);
    }
  }

  Widget _buildNetflixTopBar({
    required BuildContext context,
    required List<InstalledSourceEntry> visibleSources,
    required InstalledSourceEntry? activeEntry,
    required bool showHidden,
    required bool isLocalMode,
    required OfflineDownloadService downloadService,
  }) {
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xEE0B0B0B), Color(0x99141414)],
        ),
        border: Border(
          bottom: BorderSide(color: Color(0x14FFFFFF), width: 0.75),
        ),
      ),
      child: Row(
        children: [
          GestureDetector(
            onLongPress: () {
              ref
                  .read(appSettingsProvider.notifier)
                  .toggleHiddenSourcesVisible();
              final next =
                  !(ref.read(appSettingsProvider).value?.showHiddenSources ??
                      false);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(next ? '已显示全部隐藏来源' : '已隐藏私密来源')),
              );
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'KINOX',
                  style: TextStyle(
                    color: AppTheme.netflixRed,
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.6,
                  ),
                ),
                if (showHidden) ...[
                  const SizedBox(width: 6),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: AppTheme.netflixRed,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 28),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _NetflixNavTab(
                  label: '本地',
                  selected: activeEntry == null,
                  onTap: () => _selectSourceTab(null),
                ),
                for (final entry in visibleSources)
                  _NetflixNavTab(
                    label: entry.manifest.name,
                    selected: activeEntry?.manifest.id == entry.manifest.id,
                    onTap: () => _selectSourceTab(
                      entry.manifest.id,
                      manifest: entry.manifest,
                    ),
                  ),
                _NetflixNavTab(
                  label: '+ 添加片源',
                  selected: false,
                  muted: true,
                  onTap: _openVideoSourcesHub,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          IconButton(
            tooltip: '搜索片源',
            color: Colors.white,
            onPressed: () {
              context.push(
                AppRoutePaths.search,
                extra: SearchRouteArgs(initialSourceId: activeEntry?.manifest.id),
              );
            },
            icon: const Icon(Icons.search_rounded, size: 22),
          ),
          StreamBuilder<List<DownloadTaskRecord>>(
            stream: downloadService.tasksStream,
            initialData: downloadService.currentTasks,
            builder: (context, snapshot) {
              final tasks = snapshot.data ?? const <DownloadTaskRecord>[];
              final activeCount = tasks
                  .where(
                    (t) =>
                        t.status == DownloadStatus.downloading ||
                        t.status == DownloadStatus.queued,
                  )
                  .length;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  IconButton(
                    tooltip: '下载管理',
                    color: Colors.white,
                    onPressed: () => context.push(AppRoutePaths.downloads),
                    icon: const Icon(Icons.download_rounded, size: 21),
                  ),
                  if (activeCount > 0)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.netflixRed,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '$activeCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          PopupMenuButton<String>(
            tooltip: '更多菜单',
            color: AppTheme.netflixCard,
            onSelected: _handleMenuAction,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0x22FFFFFF)),
            ),
            position: PopupMenuPosition.under,
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'video_sources',
                child: _MenuEntryRow(icon: Icons.dns_outlined, label: '视频源'),
              ),
              const PopupMenuDivider(),
              if (isLocalMode) ...[
                const PopupMenuItem(
                  value: 'scan_dirs',
                  child: _MenuEntryRow(
                    icon: Icons.folder_copy_outlined,
                    label: '设置扫描目录',
                  ),
                ),
                const PopupMenuItem(
                  value: 'add_local_videos',
                  child: _MenuEntryRow(
                    icon: Icons.video_call_outlined,
                    label: '添加单个视频文件',
                  ),
                ),
                PopupMenuItem(
                  value: 'toggle_view',
                  child: _MenuEntryRow(
                    icon: _isGridMode
                        ? Icons.view_agenda_outlined
                        : Icons.grid_view_rounded,
                    label: _isGridMode ? '切换列表视图' : '切换网格视图',
                  ),
                ),
                const PopupMenuItem(
                  value: 'rescan_local',
                  child: _MenuEntryRow(
                    icon: Icons.refresh_rounded,
                    label: '重新扫描本地视频',
                  ),
                ),
                const PopupMenuDivider(),
              ],
              const PopupMenuItem(
                value: 'downloads',
                child: _MenuEntryRow(
                  icon: Icons.download_done_rounded,
                  label: '下载管理',
                ),
              ),
              const PopupMenuItem(
                value: 'favorites',
                child: _MenuEntryRow(
                  icon: Icons.favorite_border_rounded,
                  label: '我的收藏',
                ),
              ),
              const PopupMenuItem(
                value: 'history',
                child: _MenuEntryRow(
                  icon: Icons.history_rounded,
                  label: '观看历史',
                ),
              ),
              const PopupMenuItem(
                value: 'settings',
                child: _MenuEntryRow(icon: Icons.settings_outlined, label: '设置'),
              ),
            ],
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 22),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNetflixBillboard({
    required SourceManifest source,
    required _RemoteSourceFeedState feed,
    required List<WatchHistory> histories,
  }) {
    final featured = feed.items.first;
    final historyMatch = histories
        .where((h) => h.sourceId == source.id && h.videoId == featured.id)
        .firstOrNull;
    final activeTabName = feed.tabs.isNotEmpty
        ? feed.tabs[feed.selectedTabIndex.clamp(0, feed.tabs.length - 1)].title
        : source.name;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 780;
        final bannerHeight = wide ? 310.0 : 250.0;
        return SizedBox(
          height: bannerHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Full-bleed blurred artwork backdrop
              if (featured.cover != null && featured.cover!.url.isNotEmpty)
                Positioned.fill(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                    child: Opacity(
                      opacity: 0.58,
                      child: MediaCoverImage(
                        resource: featured.cover,
                        fit: BoxFit.cover,
                        borderRadius: BorderRadius.zero,
                      ),
                    ),
                  ),
                ),
              // Netflix cinema vignettes fading seamlessly into #141414
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Color(0xF2141414),
                        Color(0xC8141414),
                        Color(0x33141414),
                      ],
                    ),
                  ),
                ),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        AppTheme.netflixBlack,
                        Color(0x44141414),
                        Color(0x00141414),
                      ],
                    ),
                  ),
                ),
              ),
              // Right spotlight poster
              if (wide && featured.cover != null)
                Positioned(
                  right: 36,
                  top: 22,
                  bottom: 24,
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0xCC000000),
                            blurRadius: 34,
                            offset: Offset(0, 14),
                          ),
                        ],
                      ),
                      child: MediaCoverImage(
                        resource: featured.cover,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              // Left editorial block
              Positioned(
                left: 24,
                right: wide ? 260 : 24,
                bottom: 24,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.netflixRed,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            'TOP 1',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            [
                              activeTabName,
                              if (featured.badge != null &&
                                  featured.badge!.trim().isNotEmpty)
                                featured.badge!.trim(),
                              if (featured.subtitle != null &&
                                  featured.subtitle!.trim().isNotEmpty)
                                featured.subtitle!.trim(),
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      featured.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: wide ? 30 : 22,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                        height: 1.15,
                      ),
                    ),
                    if (featured.summary != null &&
                        featured.summary!.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 540),
                        child: Text(
                          featured.summary!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          onPressed: () {
                            final target = windowsSeriesTarget(featured);
                            if (historyMatch != null && target != null) {
                              context.push(
                                AppRoutePaths.detail,
                                extra: DetailRouteArgs(
                                  source: source,
                                  target: target,
                                  item: featured,
                                  initialEpisodeId: historyMatch.episodeId,
                                  initialRouteIndex: historyMatch.routeIndex,
                                  initialPositionMs: historyMatch.positionMs,
                                  windowsSeriesPlayback: true,
                                ),
                              );
                            } else {
                              _openSeriesOrShort(source, feed, 0);
                            }
                          },
                          icon: const Icon(Icons.play_arrow_rounded, size: 22),
                          label: Text(
                            historyMatch != null &&
                                    historyMatch.episodeTitle.isNotEmpty
                                ? '继续观看 · ${historyMatch.episodeTitle}'
                                : '立即观看',
                          ),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white.withValues(alpha: 0.2),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onPressed: () => _openSeriesOrShort(source, feed, 0),
                          icon: const Icon(Icons.info_outline_rounded, size: 19),
                          label: const Text('剧集详情'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildNetflixTop10Rail({
    required SourceManifest source,
    required _RemoteSourceFeedState feed,
  }) {
    final count = math.min(10, feed.items.length);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              '今日热播 TOP 10',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 210,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              itemCount: count,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, idx) {
                final item = feed.items[idx];
                final rank = idx + 1;
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _openSeriesOrShort(source, feed, idx),
                  child: SizedBox(
                    width: rank >= 10 ? 186 : 168,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Giant Netflix outlined rank number behind left edge
                        Positioned(
                          left: 0,
                          bottom: 22,
                          child: _NetflixRankNumber(rank: rank),
                        ),
                        // 2:3 Poster card shifted right over the number
                        Positioned(
                          right: 0,
                          top: 0,
                          bottom: 0,
                          width: 124,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Color(0x99000000),
                                            blurRadius: 14,
                                            offset: Offset(-4, 6),
                                          ),
                                        ],
                                      ),
                                      child: MediaCoverImage(
                                        resource: item.cover,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    if (item.badge != null &&
                                        item.badge!.trim().isNotEmpty)
                                      Positioned(
                                        right: 6,
                                        top: 6,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(
                                              alpha: 0.72,
                                            ),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            item.badge!.trim(),
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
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

  Widget _buildLocalEmptySliver(bool windowsSeries) {
    final content = _LocalEmptyState(
      permissionDenied: _permissionDenied,
      onRequestPermission: _requestPermissionAndScan,
      onPickFolder: _openScanDirsSheet,
      onPickFiles: _pickManualVideos,
      onGoSources: _openVideoSourcesHub,
    );
    // At the minimum Windows height, the Continue Watching row and empty
    // state should share the main scroll view instead of squeezing the latter.
    return windowsSeries
        ? SliverToBoxAdapter(child: content)
        : SliverFillRemaining(hasScrollBody: false, child: content);
  }

  Widget _buildSeriesContinueArea(
    List<WatchHistory> histories,
    Map<String, SourceManifest> sources,
  ) {
    final rows = <({WatchHistory record, MediaItem item, SourceManifest source})>[];
    final distinctShows = <(String, String)>{};
    for (final history in histories) {
      final source = sources[history.sourceId];
      final item = windowsSeriesHistoryItem(history);
      if (source == null || item == null || history.episodeId.isEmpty) continue;
      if (!distinctShows.add((source.id, item.id))) continue;
      rows.add((record: history, item: item, source: source));
      if (rows.length == 8) break;
    }
    _seriesCardAnchors.removeWhere((id, _) => !rows.any(
      (row) => '${row.source.id}::${row.item.id}' == id,
    ));
    if (rows.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              children: [
                const Text(
                  '继续观看',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(width: 8),
                AppMetaPill(label: '${rows.length}'),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              itemCount: rows.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final row = rows[index];
                final durationMs = row.record.durationMs;
                final progress = durationMs > 0
                    ? (row.record.positionMs / durationMs).clamp(0.08, 1.0)
                    : 0.32;
                final resumeLabel =
                    '继续看 ${row.record.episodeTitle.isEmpty ? '上次剧集' : row.record.episodeTitle} · ${seriesPositionLabel(row.record.positionMs)}';
                return SizedBox(
                  key: ValueKey('series-resume-${row.record.id}'),
                  width: 272,
                  child: Material(
                    color: AppTheme.netflixCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: const BorderSide(
                        color: Color(0x1FFFFFFF),
                        width: 0.8,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: _seriesCardAnchors.putIfAbsent(
                        '${row.source.id}::${row.item.id}',
                        () => GlobalKey(),
                      ),
                      onTap: () async {
                        final anchor =
                            _seriesCardAnchors['${row.source.id}::${row.item.id}'];
                        await context.push(
                          AppRoutePaths.detail,
                          extra: DetailRouteArgs(
                            source: row.source,
                            target: windowsSeriesTarget(row.item)!,
                            item: row.item,
                            initialEpisodeId: row.record.episodeId,
                            initialRouteIndex: row.record.routeIndex,
                            initialPositionMs: row.record.positionMs,
                            windowsSeriesPlayback: true,
                          ),
                        );
                        final card = anchor?.currentContext;
                        if (mounted && card != null && card.mounted) {
                          await Scrollable.ensureVisible(card);
                        }
                      },
                      child: Column(
                        children: [
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                MediaCoverImage(
                                  resource: row.item.cover ??
                                      MediaCoverImage.decodeFlexible(
                                        row.record.coverUrl,
                                      ),
                                  fit: BoxFit.cover,
                                  borderRadius: BorderRadius.zero,
                                ),
                                const DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.bottomCenter,
                                      end: Alignment.topCenter,
                                      colors: [
                                        Color(0xEB0A0A0A),
                                        Color(0x880A0A0A),
                                        Color(0x1A0A0A0A),
                                      ],
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    10,
                                    10,
                                    10,
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.end,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              row.record.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w800,
                                                height: 1.2,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              resumeLabel,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white70,
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        width: 30,
                                        height: 30,
                                        decoration: const BoxDecoration(
                                          color: Colors.white,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.play_arrow_rounded,
                                          color: Colors.black,
                                          size: 20,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            height: 3,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                const ColoredBox(color: Color(0xFF3A3A3A)),
                                FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: progress,
                                  child: const ColoredBox(
                                    color: AppTheme.netflixRed,
                                  ),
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
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuEntryRow extends StatelessWidget {
  const _MenuEntryRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 19),
        const SizedBox(width: 10),
        Text(label, style: const TextStyle(fontWeight: FontWeight.w500)),
      ],
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.badgeCount = 0,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.mutedSurface,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 20),
            ),
            if (badgeCount > 0)
              Positioned(
                top: -3,
                right: -3,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: colors.accentRed,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    badgeCount > 9 ? '9+' : '$badgeCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SourceSwitchPill extends StatelessWidget {
  const _SourceSwitchPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? theme.colorScheme.primary : colors.mutedSurface,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 14,
                color: selected
                    ? theme.colorScheme.onPrimary
                    : colors.subtleText,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                color: selected
                    ? theme.colorScheme.onPrimary
                    : theme.colorScheme.onSurface,
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceImportPill extends StatelessWidget {
  const _SourceImportPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: colors.mutedSurface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colors.cardBorder, width: 0.75),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_rounded, size: 15, color: colors.subtleText),
            const SizedBox(width: 3),
            Text(
              '添加',
              style: TextStyle(
                color: colors.subtleText,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SecondaryFilterPill extends StatelessWidget {
  const _SecondaryFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? (isDark
                  ? Colors.white
                  : theme.colorScheme.primary.withValues(alpha: 0.14))
              : colors.mutedSurface.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(isDark ? 6 : 16),
          border: Border.all(
            color: selected
                ? (isDark
                    ? Colors.white
                    : theme.colorScheme.primary.withValues(alpha: 0.45))
                : colors.cardBorder,
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected
                ? (isDark ? Colors.black : theme.colorScheme.primary)
                : colors.subtleText,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _ContinueWatchingPill extends StatelessWidget {
  const _ContinueWatchingPill({required this.record, required this.onTap});

  final WatchHistory record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;
    final posDur = Duration(milliseconds: record.positionMs);
    final min = posDur.inMinutes.toString().padLeft(2, '0');
    final sec = (posDur.inSeconds % 60).toString().padLeft(2, '0');

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(isDark ? 8 : 16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: isDark
              ? AppTheme.netflixSurface
              : theme.colorScheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(isDark ? 8 : 16),
          border: Border.all(color: colors.cardBorder, width: 0.75),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: isDark ? AppTheme.netflixRed : theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(isDark ? 6 : 10),
              ),
              child: Icon(
                Icons.play_arrow_rounded,
                color: isDark ? Colors.white : theme.colorScheme.onPrimary,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '继续观看 · ${record.positionMs > 0 ? "$min:$sec" : "上次播放"}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.subtleText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    record.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: colors.subtleText,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _RemotePosterGridCard extends StatelessWidget {
  const _RemotePosterGridCard({
    required this.item,
    required this.onTap,
    this.cacheGroup,
    this.onLongPress,
    this.desktopInteraction = false,
  });

  final MediaItem item;
  final VoidCallback onTap;
  final MediaDownloadGroup? cacheGroup;
  final VoidCallback? onLongPress;
  final bool desktopInteraction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    final content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colors.cardBorder, width: 0.75),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MediaCoverImage(
                    resource: item.cover,
                    fit: BoxFit.cover,
                    placeholderIcon: Icons.movie_creation_outlined,
                  ),
                  if (cacheGroup != null && cacheGroup!.badgeLabel.isNotEmpty)
                    Positioned(
                      top: 8,
                      left: 8,
                      right: item.badge != null && item.badge!.trim().isNotEmpty
                          ? 64
                          : 8,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: MediaCacheBadge(group: cacheGroup),
                      ),
                    ),
                  if (item.badge != null && item.badge!.trim().isNotEmpty)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: _CardGlassChip(label: item.badge!.trim()),
                    ),
                  if (item.durationText != null &&
                      item.durationText!.trim().isNotEmpty)
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: _CardGlassChip(label: item.durationText!.trim()),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
              height: 1.25,
            ),
          ),
          if (item.subtitle != null && item.subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              item.subtitle!.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.subtleText,
                fontSize: 11,
              ),
            ),
          ],
        ],
    );
    return desktopInteraction
        ? Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: onTap,
              onLongPress: onLongPress,
              child: content,
            ),
          )
        : GestureDetector(
            onTap: onTap, onLongPress: onLongPress, child: content,
          );
  }
}

class _LocalVideoPosterCard extends StatelessWidget {
  const _LocalVideoPosterCard({
    required this.item,
    required this.colorIndex,
    required this.onTap,
    this.onLongPress,
  });

  final DeviceVideoItem item;
  final int colorIndex;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  static const List<List<Color>> _cardGradients = [
    [Color(0xFF1A1D26), Color(0xFF0E1016)],
    [Color(0xFF1D1B29), Color(0xFF100F18)],
    [Color(0xFF162028), Color(0xFF0B1218)],
    [Color(0xFF231B22), Color(0xFF130E13)],
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final palette = _cardGradients[colorIndex % _cardGradients.length];
    final ext = p
        .extension(item.path)
        .replaceFirst('.', '')
        .toUpperCase();
    final quality = _qualityTag(item);

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(
                  theme.brightness == Brightness.dark ? 6 : 18,
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: palette,
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                  width: 0.75,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.thumbnailPath != null &&
                      item.thumbnailPath!.isNotEmpty &&
                      File(item.thumbnailPath!).existsSync()) ...[
                    Image.file(
                      File(item.thumbnailPath!),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                    // 上下轻柔暗角遮罩，确保角标与播放钮在明亮缩略图上同样清晰
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x52000000),
                            Color(0x00000000),
                            Color(0x88000000),
                          ],
                        ),
                      ),
                    ),
                  ],
                  // 极简居中的毛玻璃播放圆形按钮
                  Center(
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                          width: 0.75,
                        ),
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                  ),
                  // 左上角格式 / 画质角标
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Row(
                      children: [
                        if (ext.isNotEmpty) _CardGlassChip(label: ext),
                        if (quality != null) ...[
                          const SizedBox(width: 4),
                          _CardGlassChip(label: quality),
                        ],
                      ],
                    ),
                  ),
                  // 右下角时长与文件大小角标
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 10,
                    child: Row(
                      children: [
                        Text(
                          _formatBytes(item.sizeBytes),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const Spacer(),
                        if (item.durationMs > 0)
                          _CardGlassChip(
                            label: _formatDuration(item.durationMs),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _cleanTitle(item.title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            item.folderName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.subtleText,
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _LocalVideoListTile extends StatelessWidget {
  const _LocalVideoListTile({
    required this.item,
    required this.onTap,
    this.onLongPress,
  });

  final DeviceVideoItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final ext = p.extension(item.path).replaceFirst('.', '').toUpperCase();

    final isDark = theme.brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(isDark ? 8 : 16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isDark
              ? AppTheme.netflixSurface
              : theme.colorScheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(isDark ? 8 : 16),
          border: Border.all(color: colors.cardBorder, width: 0.75),
        ),
        child: Row(
          children: [
            Container(
              width: 54,
              height: 68,
              decoration: BoxDecoration(
                color: const Color(0xFF14161D),
                borderRadius: BorderRadius.circular(12),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.thumbnailPath != null &&
                      item.thumbnailPath!.isNotEmpty &&
                      File(item.thumbnailPath!).existsSync())
                    Image.file(
                      File(item.thumbnailPath!),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  Container(
                    color: Colors.black.withValues(alpha: 0.22),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _cleanTitle(item.title),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${item.folderName} · ${ext.isEmpty ? "VIDEO" : ext} · ${_formatBytes(item.sizeBytes)}${item.durationMs > 0 ? " · ${_formatDuration(item.durationMs)}" : ""}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.subtleText,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: colors.subtleText,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _CardGlassChip extends StatelessWidget {
  const _CardGlassChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _LocalEmptyState extends StatelessWidget {
  const _LocalEmptyState({
    required this.permissionDenied,
    required this.onRequestPermission,
    required this.onPickFolder,
    required this.onPickFiles,
    required this.onGoSources,
  });

  final bool permissionDenied;
  final VoidCallback onRequestPermission;
  final VoidCallback onPickFolder;
  final VoidCallback onPickFiles;
  final VoidCallback onGoSources;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            decoration: isDark
                ? BoxDecoration(
                    color: AppTheme.netflixSurface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.cardBorder, width: 0.75),
                  )
                : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppTheme.netflixRed.withValues(alpha: 0.14)
                        : colors.mutedSurface,
                    borderRadius: BorderRadius.circular(isDark ? 10 : 22),
                  ),
                  child: Icon(
                    permissionDenied
                        ? Icons.folder_open_rounded
                        : Icons.video_library_outlined,
                    size: 30,
                    color: isDark
                        ? AppTheme.netflixRed
                        : theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  permissionDenied ? '授权读取设备视频' : '设备暂无本地视频',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  permissionDenied
                      ? '开启本地媒体访问权限后，即可用短视频沉浸手势流畅刷看设备里的全部视频。'
                      : '你可以挑选本机视频文件，或前往「视频源」添加 NAS、局域网与私有云媒体库。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.subtleText,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 22),
                if (permissionDenied) ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: onRequestPermission,
                      style: isDark
                          ? FilledButton.styleFrom(
                              backgroundColor: AppTheme.netflixRed,
                              foregroundColor: Colors.white,
                            )
                          : null,
                      child: const Text('一键授权并扫描视频'),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onPickFolder,
                    style: isDark
                        ? FilledButton.styleFrom(
                            backgroundColor: AppTheme.netflixRed,
                            foregroundColor: Colors.white,
                          )
                        : null,
                    icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                    label: const Text('设置本地视频扫描目录'),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: onPickFiles,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('手动挑选单个视频文件'),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: onGoSources,
                  child: Text(
                    '前往添加视频源 →',
                    style: TextStyle(color: colors.subtleText),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _cleanTitle(String raw) {
  final dot = raw.lastIndexOf('.');
  if (dot <= 0) return raw;
  return raw.substring(0, dot);
}

String? _qualityTag(DeviceVideoItem item) {
  final maxDim = item.width > item.height ? item.width : item.height;
  if (maxDim >= 2160) return '4K';
  if (maxDim >= 1080) return '1080P';
  if (item.height > item.width && item.height > 0) return '竖屏';
  return null;
}

String _formatDuration(int ms) {
  final totalSec = (ms / 1000).round();
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '本地';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

class _NetflixNavTab extends StatelessWidget {
  const _NetflixNavTab({
    required this.label,
    required this.selected,
    required this.onTap,
    this.muted = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: selected
                    ? Colors.white
                    : (muted ? Colors.white54 : Colors.white70),
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: 2.5,
              width: selected ? 20 : 0,
              decoration: BoxDecoration(
                color: AppTheme.netflixRed,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NetflixRankNumber extends StatelessWidget {
  const _NetflixRankNumber({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    final text = '$rank';
    final fontSize = rank >= 10 ? 78.0 : 94.0;
    return Stack(
      children: [
        Text(
          text,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            height: 0.86,
            letterSpacing: -5,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.2
              ..color = const Color(0xFF666666),
          ),
        ),
        Text(
          text,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            height: 0.86,
            letterSpacing: -5,
            color: AppTheme.netflixBlack,
          ),
        ),
      ],
    );
  }
}

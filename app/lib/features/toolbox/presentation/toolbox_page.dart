import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/downloads/download_models.dart';
import '../../../core/downloads/media_cache_actions.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/episode_flow_chips.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/series_design_system.dart';

/// 离线任务过滤条件。
enum _DownloadFilter {
  all('全部'),
  active('缓存中'),
  completed('已缓存'),
  paused('已暂停');

  const _DownloadFilter(this.label);
  final String label;
}

/// 二级专注「下载管理」页面：
/// 按剧集聚合呈现 3:4 封面宫格布局，清晰展示每部剧的缓存进度条、完成/总集数，
/// 并支持点击展开流布局剧集详情与点击已缓存剧集零流量秒播连看。
class ToolboxPage extends ConsumerStatefulWidget {
  const ToolboxPage({super.key});

  @override
  ConsumerState<ToolboxPage> createState() => _ToolboxPageState();
}

class _ToolboxPageState extends ConsumerState<ToolboxPage> {
  _DownloadFilter _filter = _DownloadFilter.all;
  StorageUsageInfo? _usageInfo;

  @override
  void initState() {
    super.initState();
    _refreshStorageUsage();
  }

  Future<void> _refreshStorageUsage() async {
    try {
      final info = await ref.read(downloadServiceProvider).getStorageUsage();
      if (mounted) setState(() => _usageInfo = info);
    } catch (_) {}
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var val = bytes.toDouble();
    var idx = 0;
    while (val >= 1024 && idx < units.length - 1) {
      val /= 1024;
      idx++;
    }
    return '${val.toStringAsFixed(idx == 0 ? 0 : 1)} ${units[idx]}';
  }

  SourceManifest? _lookupSource(String sourceId) {
    final sources = ref.read(allInstalledSourcesProvider).value ?? const [];
    for (final entry in sources) {
      if (entry.manifest.id == sourceId) return entry.manifest;
    }
    return null;
  }

  /// 构造离线可播剧集详情，优先利用本地已缓存路径实现断网多集连播。
  void _playCachedEpisode(
    MediaDownloadGroup group,
    DownloadTaskRecord targetEpisode,
  ) {
    final completedEps = group.episodes
        .where(
          (e) =>
              e.status == DownloadStatus.completed &&
              e.localPath != null &&
              e.localPath!.trim().isNotEmpty,
        )
        .toList();
    if (completedEps.isEmpty) return;

    final cover = MediaCoverImage.decodeFlexible(group.coverUrl);
    final sourceManifest = _lookupSource(group.sourceId) ??
        SourceManifest(
          id: group.sourceId,
          name: '离线缓存',
          version: '1.0.0',
          engineType: SourceEngineType.catalog,
        );

    final episodeItems = completedEps.map((t) {
      final path = t.localPath!.trim();
      final isHls = path.toLowerCase().endsWith('.m3u8') ||
          path.toLowerCase().endsWith('.m3u');
      final title = t.episodeTitle.trim().isNotEmpty
          ? t.episodeTitle.trim()
          : '正片';
      return EpisodeItem(
        id: t.episodeId.isNotEmpty ? t.episodeId : t.videoId,
        title: title,
        stream: PlayableStream(
          url: path,
          format: isHls ? StreamFormat.hls : StreamFormat.auto,
        ),
      );
    }).toList();

    final firstStream = episodeItems.first.stream;
    final mediaItem = MediaItem(
      id: group.videoId,
      sourceId: group.sourceId,
      title: group.title,
      cover: cover,
      playStream: episodeItems.length == 1 ? firstStream : null,
      isShortVideo: true,
      detailTarget: episodeItems.length > 1
          ? PageTarget(type: 'detail', id: group.videoId, title: group.title)
          : null,
    );

    final preloadedDetail = VideoDetail(
      id: group.videoId,
      sourceId: group.sourceId,
      title: group.title,
      cover: cover,
      routes: [
        PlayRoute(
          id: 'offline_cache',
          name: '离线缓存',
          episodes: episodeItems,
        ),
      ],
    );

    final initialEpId = targetEpisode.episodeId.isNotEmpty
        ? targetEpisode.episodeId
        : targetEpisode.videoId;

    context.push(
      AppRoutePaths.shortFeed,
      extra: ShortFeedRouteArgs(
        source: sourceManifest,
        items: [mediaItem],
        initialIndex: 0,
        isLocalFeed: false,
        initialEpisodeId: initialEpId,
        preloadedDetail: preloadedDetail,
      ),
    );
  }

  Future<void> _confirmDeleteGroup(
    OfflineDownloadService downloader,
    MediaDownloadGroup group,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除整剧缓存'),
        content: Text(
          '确定删除《${group.title}》（共 ${group.totalEpisodes} 集）及已缓存在本地的全部视频分片吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await downloader.deleteGroup(
        group.sourceId,
        group.videoId,
        deleteFiles: true,
      );
      await _refreshStorageUsage();
    }
  }

  Future<void> _openGroupDetailSheet(MediaDownloadGroup initialGroup) async {
    final desktop = isDesktopViewport(context);
    await showAdaptiveSheetOrDialog<void>(
      context: context,
      maxWidth: 660,
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final groups = sheetRef.watch(downloadGroupsProvider);
          MediaDownloadGroup? current;
          for (final g in groups) {
            if (g.key == initialGroup.key) {
              current = g;
              break;
            }
          }
          if (current == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (ctx.mounted) Navigator.of(ctx).maybePop();
            });
            return const SizedBox.shrink();
          }

          final group = current;
          final downloader = sheetRef.read(downloadServiceProvider);
          final theme = Theme.of(ctx);
          final colors = ctx.appColors;
          final pct = (group.overallProgress * 100).round().clamp(0, 100);
          final cover = MediaCoverImage.decodeFlexible(group.coverUrl);
          final sourceManifest = _lookupSource(group.sourceId);

          final chipItems = [
            for (final ep in group.episodes)
              EpisodeChipData(
                episodeId: ep.episodeId,
                title: ep.episodeTitle.trim().isNotEmpty
                    ? ep.episodeTitle.trim()
                    : '正片',
                isCompleted: ep.status == DownloadStatus.completed,
                isDownloading: ep.status == DownloadStatus.downloading ||
                    ep.status == DownloadStatus.queued,
                isPaused: ep.status == DownloadStatus.paused,
                isFailed: ep.status == DownloadStatus.failed,
                progress: ep.progress,
              ),
          ];

          Widget buildDetailBody(ScrollController? scrollController) => Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MediaCoverImage(
                        resource: cover,
                        url: cover == null ? group.coverUrl : null,
                        width: 58,
                        height: 78,
                        borderRadius: BorderRadius.circular(
                          theme.brightness == Brightness.dark ? 6 : 12,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              group.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '${group.summaryLabel}${group.totalDownloadedBytes > 0 ? " · ${_formatBytes(group.totalDownloadedBytes)}" : ""}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: colors.subtleText,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      value: group.overallProgress,
                                      minHeight: 5,
                                      backgroundColor: colors.mutedSurface,
                                      color: group.isAllCompleted
                                          ? const Color(0xFF22C55E)
                                          : theme.colorScheme.primary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '$pct%',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: colors.subtleText,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // 整剧快捷控制按钮条
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (group.hasCompleted) ...[
                          FilledButton.icon(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              final firstCompleted = group.episodes.firstWhere(
                                (e) =>
                                    e.status == DownloadStatus.completed &&
                                    (e.localPath?.isNotEmpty ?? false),
                                orElse: () => group.episodes.first,
                              );
                              _playCachedEpisode(group, firstCompleted);
                            },
                            icon: const Icon(Icons.play_arrow_rounded, size: 18),
                            label: const Text('离线连播'),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (group.isActive) ...[
                          OutlinedButton.icon(
                            onPressed: () async {
                              await downloader.pauseGroup(
                                group.sourceId,
                                group.videoId,
                              );
                              await _refreshStorageUsage();
                            },
                            icon: const Icon(Icons.pause_rounded, size: 18),
                            label: const Text('暂停全部'),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (!group.isAllCompleted &&
                            (group.pausedEpisodes > 0 || group.hasFailed)) ...[
                          OutlinedButton.icon(
                            onPressed: () async {
                              await downloader.resumeGroup(
                                group.sourceId,
                                group.videoId,
                              );
                              await _refreshStorageUsage();
                            },
                            icon: const Icon(Icons.play_arrow_rounded, size: 18),
                            label: const Text('全部继续'),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (sourceManifest != null) ...[
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              cacheWholeMedia(
                                context,
                                ref,
                                sourceManifest,
                                MediaItem(
                                  id: group.videoId,
                                  sourceId: group.sourceId,
                                  title: group.title,
                                  cover: cover,
                                  detailTarget: PageTarget(
                                    type: 'detail',
                                    id: group.videoId,
                                    title: group.title,
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.playlist_add_rounded, size: 18),
                            label: const Text('补全整剧'),
                          ),
                          const SizedBox(width: 8),
                        ],
                        TextButton.icon(
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await _confirmDeleteGroup(downloader, group);
                          },
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: colors.accentRed,
                          ),
                          label: Text(
                            '删除本剧',
                            style: TextStyle(color: colors.accentRed),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      '全部缓存剧集（${group.completedEpisodes}/${group.totalEpisodes} 已完成 · 点击已缓存可直接播放）',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.subtleText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: scrollController,
                      child: EpisodeFlowChips(
                        episodes: chipItems,
                        onTap: (idx) async {
                          final ep = group.episodes[idx];
                          if (ep.status == DownloadStatus.completed &&
                              (ep.localPath?.isNotEmpty ?? false)) {
                            Navigator.of(ctx).pop();
                            _playCachedEpisode(group, ep);
                          } else if (ep.status == DownloadStatus.paused ||
                              ep.status == DownloadStatus.failed) {
                            await downloader.resume(ep.taskId);
                            await _refreshStorageUsage();
                          } else if (ep.status == DownloadStatus.downloading ||
                              ep.status == DownloadStatus.queued) {
                            await downloader.pause(ep.taskId);
                            await _refreshStorageUsage();
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            );
          if (desktop) {
            return SizedBox(height: 540, child: buildDetailBody(null));
          }
          return DraggableScrollableSheet(
            initialChildSize: 0.66,
            minChildSize: 0.42,
            maxChildSize: 0.92,
            expand: false,
            builder: (ctx, scrollController) =>
                buildDetailBody(scrollController),
          );
        },
      ),
    );
  }

  void _openGroupContextMenu(
    OfflineDownloadService downloader,
    MediaDownloadGroup group,
  ) {
    final desktop = isDesktopViewport(context);
    showAdaptiveSheetOrDialog<void>(
      context: context,
      maxWidth: 420,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: desktop ? 8 : 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (desktop)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          group.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded, size: 19),
                      ),
                    ],
                  ),
                ),
            ListTile(
              leading: const Icon(Icons.view_module_rounded),
              title: Text('管理《${group.title}》分集（${group.completedEpisodes}/${group.totalEpisodes} 集）'),
              onTap: () {
                Navigator.pop(ctx);
                _openGroupDetailSheet(group);
              },
            ),
            if (group.hasCompleted)
              ListTile(
                leading: const Icon(Icons.play_circle_outline_rounded),
                title: const Text('离线连播已缓存剧集'),
                onTap: () {
                  Navigator.pop(ctx);
                  final firstCompleted = group.episodes.firstWhere(
                    (e) =>
                        e.status == DownloadStatus.completed &&
                        (e.localPath?.isNotEmpty ?? false),
                    orElse: () => group.episodes.first,
                  );
                  _playCachedEpisode(group, firstCompleted);
                },
              ),
            if (group.isActive)
              ListTile(
                leading: const Icon(Icons.pause_circle_outline_rounded),
                title: const Text('暂停本剧缓存'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await downloader.pauseGroup(group.sourceId, group.videoId);
                  await _refreshStorageUsage();
                },
              ),
            if (group.pausedEpisodes > 0 || group.hasFailed)
              ListTile(
                leading: const Icon(Icons.play_arrow_rounded),
                title: const Text('继续下载剩余剧集'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await downloader.resumeGroup(group.sourceId, group.videoId);
                  await _refreshStorageUsage();
                },
              ),
            ListTile(
              leading: Icon(
                Icons.delete_outline_rounded,
                color: context.appColors.accentRed,
              ),
              title: Text(
                '删除本剧缓存',
                style: TextStyle(color: context.appColors.accentRed),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeleteGroup(downloader, group);
              },
            ),
          ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final downloader = ref.watch(downloadServiceProvider);
    final allTasks = ref.watch(downloadTasksStreamProvider).value ??
        downloader.currentTasks;
    final allGroups = ref.watch(downloadGroupsProvider);

    final filteredGroups = allGroups.where((g) {
      return switch (_filter) {
        _DownloadFilter.all => true,
        _DownloadFilter.active => g.isActive,
        _DownloadFilter.completed => g.hasCompleted && !g.isActive,
        _DownloadFilter.paused =>
          !g.isActive && (g.pausedEpisodes > 0 || g.hasFailed),
      };
    }).toList();

    final hasPausedOrFailed = allTasks.any(
      (t) =>
          t.status == DownloadStatus.paused ||
          t.status == DownloadStatus.failed,
    );
    final hasActive = allTasks.any(
      (t) =>
          t.status == DownloadStatus.downloading ||
          t.status == DownloadStatus.queued,
    );
    final activeEpCount = allTasks
        .where(
          (t) =>
              t.status == DownloadStatus.downloading ||
              t.status == DownloadStatus.queued,
        )
        .length;
    final completedEpCount = allTasks
        .where((t) => t.status == DownloadStatus.completed)
        .length;

    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('下载管理'),
        actions: [
          if (allTasks.isNotEmpty) ...[
            if (hasPausedOrFailed)
              IconButton(
                tooltip: '全部开始',
                onPressed: () async {
                  await downloader.resumeAll();
                  await _refreshStorageUsage();
                },
                icon: const Icon(Icons.play_arrow_rounded),
              ),
            if (hasActive)
              IconButton(
                tooltip: '全部暂停',
                onPressed: () async {
                  await downloader.pauseAll();
                  await _refreshStorageUsage();
                },
                icon: const Icon(Icons.pause_rounded),
              ),
            const SizedBox(width: 4),
          ],
        ],
      ),
      body: NetflixCenteredBody(
        maxWidth: YspTokens.layoutPageMaxWidth,
        child: CustomScrollView(
          slivers: [
            // 存储概览轻卡
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 15,
                  ),
                  decoration: BoxDecoration(
                    color: colors.cardSurface,
                    borderRadius: BorderRadius.circular(colors.radiusCard),
                    border: Border.all(color: colors.cardBorder, width: 0.75),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: isDark
                              ? colors.accentRed.withValues(alpha: 0.14)
                              : colors.mutedSurface,
                          borderRadius:
                              BorderRadius.circular(colors.radiusControl),
                        ),
                        child: Icon(
                          Icons.folder_zip_outlined,
                          size: 20,
                          color: isDark
                              ? AppTheme.netflixRed
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '共 ${allGroups.length} 部剧（${allTasks.length} 集） · 已占用 ${_formatBytes(_usageInfo?.usedBytes ?? 0)}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '$activeEpCount 集正在缓存 · $completedEpCount 集已缓存可离线观看',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.subtleText,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // 状态筛选胶囊条
            SliverToBoxAdapter(
              child: SizedBox(
                height: 44,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 4,
                  ),
                  scrollDirection: Axis.horizontal,
                  itemCount: _DownloadFilter.values.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final f = _DownloadFilter.values[idx];
                    final selected = _filter == f;
                    return GestureDetector(
                      onTap: () => setState(() => _filter = f),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? (isDark ? Colors.white : theme.colorScheme.primary)
                              : colors.mutedSurface,
                          borderRadius: BorderRadius.circular(isDark ? 6 : 20),
                          border: Border.all(
                            color: selected
                                ? (isDark ? Colors.white : theme.colorScheme.primary)
                                : colors.cardBorder,
                            width: 0.75,
                          ),
                        ),
                        child: Text(
                          f.label,
                          style: TextStyle(
                            color: selected
                                ? (isDark ? Colors.black : theme.colorScheme.onPrimary)
                                : colors.subtleText,
                            fontSize: 12.5,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

          if (filteredGroups.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: colors.mutedSurface,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Icon(
                          Icons.download_for_offline_outlined,
                          size: 30,
                          color: colors.subtleText,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        allGroups.isEmpty ? '暂无离线缓存剧集' : '当前筛选下没有剧集',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        allGroups.isEmpty
                            ? '长按首页任意剧集封面即可整部剧缓存，支持后台下载。'
                            : '切换上方状态胶囊可查看全部离线剧集。',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.subtleText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverLayoutBuilder(
              builder: (ctx, constraints) {
                final w = constraints.crossAxisExtent;
                final cols = w >= 1000
                    ? 5
                    : (w >= 700 ? 4 : (w >= 480 ? 3 : 2));
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 32),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.56,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (ctx, i) {
                        final group = filteredGroups[i];
                        return _DownloadGroupPosterCard(
                          group: group,
                          formatBytes: _formatBytes,
                          onTap: () {
                            if (group.isSingleEpisode && group.isAllCompleted) {
                              _playCachedEpisode(group, group.episodes.first);
                            } else {
                              _openGroupDetailSheet(group);
                            }
                          },
                          onLongPress: () =>
                              _openGroupContextMenu(downloader, group),
                        );
                      },
                      childCount: filteredGroups.length,
                    ),
                  ),
                );
              },
            ),
        ],
        ),
      ),
    );
  }
}

class _DownloadGroupPosterCard extends StatelessWidget {
  const _DownloadGroupPosterCard({
    required this.group,
    required this.formatBytes,
    required this.onTap,
    required this.onLongPress,
  });

  final MediaDownloadGroup group;
  final String Function(int) formatBytes;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final cover = MediaCoverImage.decodeFlexible(group.coverUrl);
    final pct = (group.overallProgress * 100).round().clamp(0, 100);

    final Color statusBg;
    final IconData statusIcon;
    final String statusText;
    if (group.isAllCompleted) {
      statusBg = const Color(0xE016A34A);
      statusIcon = Icons.offline_pin_rounded;
      statusText = '已缓存';
    } else if (group.isActive) {
      statusBg = const Color(0xE00284C7);
      statusIcon = Icons.downloading_rounded;
      statusText = '缓存中 $pct%';
    } else if (group.hasFailed) {
      statusBg = const Color(0xE0DC2626);
      statusIcon = Icons.error_outline_rounded;
      statusText = '部分失败';
    } else {
      statusBg = const Color(0xD9EA580C);
      statusIcon = Icons.pause_circle_outline_rounded;
      statusText = '已暂停 $pct%';
    }

    final epBadgeText = group.totalEpisodes > 1
        ? (group.isAllCompleted
            ? '全 ${group.totalEpisodes} 集'
            : '${group.completedEpisodes}/${group.totalEpisodes} 集')
        : '单集';

    final bottomMeta = group.isAllCompleted
        ? (group.totalDownloadedBytes > 0
            ? '${group.totalEpisodes > 1 ? "共 ${group.totalEpisodes} 集" : "已完成"} · ${formatBytes(group.totalDownloadedBytes)}'
            : group.summaryLabel)
        : group.summaryLabel;

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(colors.radiusControl),
                border: Border.all(color: colors.cardBorder, width: 0.75),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MediaCoverImage(
                    resource: cover,
                    url: cover == null ? group.coverUrl : null,
                    fit: BoxFit.cover,
                    placeholderIcon: Icons.movie_creation_outlined,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.5, 1.0],
                        colors: [
                          Colors.transparent,
                          Color(0xC4000000),
                        ],
                      ),
                    ),
                  ),
                  // 左上角状态角标
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(statusIcon, color: Colors.white, size: 11.5),
                          const SizedBox(width: 3),
                          Text(
                            statusText,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              height: 1.1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // 右下角集数统计角标
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.58),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        epBadgeText,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  // 底部极细总进度条（未全部完成时持续展示进度）
                  if (!group.isAllCompleted)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: group.overallProgress,
                        minHeight: 3.5,
                        backgroundColor: Colors.black.withValues(alpha: 0.45),
                        color: group.hasFailed
                            ? colors.accentRed
                            : (group.isActive
                                ? const Color(0xFF38BDF8)
                                : Colors.orangeAccent),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            group.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            bottomMeta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: group.isAllCompleted
                  ? const Color(0xFF16A34A)
                  : colors.subtleText,
              fontSize: 11.5,
              fontWeight: group.isAllCompleted ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/downloads/download_models.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/media_cache_badge.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/series_design_system.dart';
import '../../../shared/widgets/state_views.dart';
import '../../player/application/windows_series.dart';

/// 二级「观看历史与收藏」页面：支持观看历史断点续播、剧集收藏书架与置顶管理。
class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key, this.initialTabIndex = 0});

  /// 初始选中的标签索引（0 = 观看历史，1 = 我的收藏）。
  final int initialTabIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historiesAsync = ref.watch(watchHistoriesProvider);
    final favoritesAsync = ref.watch(favoritesProvider);
    final downloadGroupMap = ref.watch(downloadGroupMapProvider);
    final allSources =
        ref.watch(allInstalledSourcesProvider).value ??
        const <InstalledSourceEntry>[];
    final sourceMap = <String, InstalledSourceEntry>{
      for (final entry in allSources) entry.manifest.id: entry,
    };
    final historyByKey = <String, WatchHistory>{
      for (final h in historiesAsync.value ?? const <WatchHistory>[]) h.id: h,
    };
    final hasHistories = (historiesAsync.value?.isNotEmpty) ?? false;

    return DefaultTabController(
      length: 2,
      initialIndex: initialTabIndex.clamp(0, 1),
      child: Builder(
        builder: (tabContext) {
          final tabCtrl = DefaultTabController.of(tabContext);
          return Scaffold(
            appBar: AppBar(
              title: const Text('历史与收藏'),
              bottom: TabBar(
                isScrollable: isDesktopViewport(context),
                tabAlignment: isDesktopViewport(context)
                    ? TabAlignment.start
                    : TabAlignment.fill,
                tabs: const [
                  Tab(text: '观看历史'),
                  Tab(text: '我的收藏'),
                ],
              ),
              actions: [
                AnimatedBuilder(
                  animation: tabCtrl,
                  builder: (context, _) {
                    if (tabCtrl.index == 0 && hasHistories) {
                      return IconButton(
                        tooltip: '清空历史记录',
                        onPressed: () => _confirmClearAll(context, ref),
                        icon: const Icon(Icons.delete_sweep_outlined),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
                const SizedBox(width: 4),
              ],
            ),
            body: TabBarView(
              children: [
                _buildHistoriesTab(
                  context,
                  ref,
                  historiesAsync: historiesAsync,
                  sourceMap: sourceMap,
                  downloadGroupMap: downloadGroupMap,
                ),
                _buildFavoritesTab(
                  context,
                  ref,
                  favoritesAsync: favoritesAsync,
                  historyByKey: historyByKey,
                  sourceMap: sourceMap,
                  downloadGroupMap: downloadGroupMap,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildHistoriesTab(
    BuildContext context,
    WidgetRef ref, {
    required AsyncValue<List<WatchHistory>> historiesAsync,
    required Map<String, InstalledSourceEntry> sourceMap,
    required Map<String, MediaDownloadGroup> downloadGroupMap,
  }) {
    return historiesAsync.when(
      loading: () => const AppLoadingView(message: '正在读取观看历史...'),
      error: (err, _) => AppErrorView(error: err, title: '读取观看历史失败'),
      data: (histories) {
        if (histories.isEmpty) {
          return AppEmptyView(
            icon: Icons.history_toggle_off_rounded,
            title: '暂无观看历史',
            subtitle: '播放任意本地或网络视频后，这里会自动保存播放进度，方便下次无缝续播。',
            actionLabel: '返回首页',
            onAction: () => context.go(AppRoutePaths.home),
          );
        }

        return NetflixCenteredBody(
          maxWidth: 1200,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final columns = width >= 1080 ? 3 : (width >= 680 ? 2 : 1);
              final padding = width >= 600 ? 24.0 : 16.0;
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);

              return CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(padding, 16, padding, 10),
                      child: NetflixSectionTitle(
                        title: '继续观看',
                        subtitle: '共 ${histories.length} 条记录 · 点击从上次进度无缝续播',
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(padding, 4, padding, 28),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 14,
                        mainAxisExtent: 118.0 * textScale.clamp(1.0, 1.35),
                      ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final record = histories[index];
                        final sourceEntry = sourceMap[record.sourceId];
                        final item = _reconstructMediaItem(
                          sourceId: record.sourceId,
                          videoId: record.videoId,
                          title: record.title,
                          coverUrl: record.coverUrl,
                          extraJson: record.extraJson,
                        );
                        return Dismissible(
                          key: ValueKey('hist_${record.id}'),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 20),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.error,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.delete_outline_rounded,
                              color: Colors.white,
                            ),
                          ),
                          onDismissed: (_) => ref
                              .read(appDatabaseProvider)
                              .deleteWatchHistory(record.id),
                          child: _HistoryItemCard(
                            record: record,
                            coverResource: item.cover,
                            cacheGroup:
                                downloadGroupMap['${record.sourceId}::${record.videoId}'],
                            sourceName: record.sourceId == 'local.device'
                                ? '本地视频'
                                : (sourceEntry?.manifest.name ??
                                      record.sourceId),
                            onTap: () => _openShortFeedPlayback(
                              context,
                              sourceId: record.sourceId,
                              item: item,
                              sourceEntry: sourceEntry,
                              initialEpisodeId: record.episodeId,
                              initialPositionMs: record.positionMs,
                              initialRouteIndex: record.routeIndex,
                              desktopSeriesItem: ref.read(windowsSeriesProvider)
                                  ? windowsSeriesHistoryItem(record)
                                  : null,
                            ),
                            onDelete: () => ref
                                .read(appDatabaseProvider)
                                .deleteWatchHistory(record.id),
                          ),
                        );
                      },
                      childCount: histories.length,
                    ),
                  ),
                ),
              ],
            );
          },
          ),
        );
      },
    );
  }

  Widget _buildFavoritesTab(
    BuildContext context,
    WidgetRef ref, {
    required AsyncValue<List<Favorite>> favoritesAsync,
    required Map<String, WatchHistory> historyByKey,
    required Map<String, InstalledSourceEntry> sourceMap,
    required Map<String, MediaDownloadGroup> downloadGroupMap,
  }) {
    return favoritesAsync.when(
      loading: () => const AppLoadingView(message: '正在读取收藏剧集...'),
      error: (err, _) => AppErrorView(error: err, title: '读取收藏剧集失败'),
      data: (favorites) {
        if (favorites.isEmpty) {
          return AppEmptyView(
            icon: Icons.favorite_border_rounded,
            title: '暂无收藏剧集',
            subtitle: '在播放页点击爱心按钮即可收藏喜欢的剧集，下次可直接从这里续播上次集数。',
            actionLabel: '返回首页',
            onAction: () => context.go(AppRoutePaths.home),
          );
        }

        return NetflixCenteredBody(
          maxWidth: 1200,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final columns = width >= 1080 ? 3 : (width >= 680 ? 2 : 1);
              final padding = width >= 600 ? 24.0 : 16.0;
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);

              return CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(padding, 16, padding, 10),
                      child: NetflixSectionTitle(
                        title: '我的片单',
                        subtitle: '共收藏 ${favorites.length} 部剧集 · 点击直接续播上次观看集数',
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(padding, 4, padding, 28),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 14,
                        mainAxisExtent: 118.0 * textScale.clamp(1.0, 1.35),
                      ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final fav = favorites[index];
                        final sourceEntry = sourceMap[fav.sourceId];
                        final history = historyByKey[fav.id];
                        final item = _reconstructMediaItem(
                          sourceId: fav.sourceId,
                          videoId: fav.videoId,
                          title: fav.title,
                          coverUrl: fav.coverUrl,
                          extraJson: fav.extraJson,
                        );
                        return _FavoriteItemCard(
                          favorite: fav,
                          history: history,
                          coverResource: item.cover,
                          cacheGroup:
                              downloadGroupMap['${fav.sourceId}::${fav.videoId}'],
                          sourceName: fav.sourceId == 'local.device'
                              ? '本地视频'
                              : (sourceEntry?.manifest.name ?? fav.sourceId),
                          onTap: () => _openShortFeedPlayback(
                            context,
                            sourceId: fav.sourceId,
                            item: item,
                            sourceEntry: sourceEntry,
                            initialEpisodeId: history?.episodeId,
                            initialPositionMs: history?.positionMs ?? 0,
                            initialRouteIndex: history?.routeIndex,
                            desktopSeriesItem: ref.read(windowsSeriesProvider) &&
                                    windowsSeriesTarget(item) != null
                                ? item
                                : null,
                          ),
                          onTogglePin: () => ref
                              .read(appDatabaseProvider)
                              .setFavoritePinned(fav.id, !fav.pinned),
                          onRemove: () => ref
                              .read(appDatabaseProvider)
                              .toggleFavorite(
                                FavoritesCompanion(
                                  id: drift.Value(fav.id),
                                  sourceId: drift.Value(fav.sourceId),
                                  videoId: drift.Value(fav.videoId),
                                  title: drift.Value(fav.title),
                                  createdAt: drift.Value(fav.createdAt),
                                ),
                              ),
                        );
                      },
                      childCount: favorites.length,
                    ),
                  ),
                ),
              ],
            );
          },
          ),
        );
      },
    );
  }

  Future<void> _confirmClearAll(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空观看历史'),
        content: const Text('确定要清空所有本地观看历史与断点续播进度吗？此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(appDatabaseProvider).clearWatchHistories();
    }
  }

  static MediaItem _reconstructMediaItem({
    required String sourceId,
    required String videoId,
    required String title,
    required String? coverUrl,
    required String extraJson,
  }) {
    final decodedCover = MediaCoverImage.decodeFlexible(coverUrl);
    if (extraJson.trim().isNotEmpty && extraJson.trim() != '{}') {
      try {
        final decoded = jsonDecode(extraJson);
        if (decoded is Map<String, dynamic>) {
          final parsed = MediaItem.fromJson(
            decoded,
            fallbackSourceId: sourceId,
          );
          if (parsed.cover != null || decodedCover == null) {
            return parsed;
          }
          return MediaItem(
            id: parsed.id,
            sourceId: parsed.sourceId,
            title: parsed.title,
            subtitle: parsed.subtitle,
            summary: parsed.summary,
            cover: decodedCover,
            score: parsed.score,
            durationSec: parsed.durationSec,
            durationText: parsed.durationText,
            playStream: parsed.playStream,
            detailTarget: parsed.detailTarget,
            nextTarget: parsed.nextTarget,
            isShortVideo: parsed.isShortVideo,
            extra: parsed.extra,
          );
        }
      } catch (_) {
        // 损坏的扩展字段安全降级
      }
    }

    return MediaItem(
      id: videoId,
      sourceId: sourceId,
      title: title,
      cover: decodedCover,
      isShortVideo: true,
      detailTarget: PageTarget(
        type: 'detail',
        id: videoId,
        title: title,
      ),
    );
  }

  void _openShortFeedPlayback(
    BuildContext context, {
    required String sourceId,
    required MediaItem item,
    required InstalledSourceEntry? sourceEntry,
    String? initialEpisodeId,
    int initialPositionMs = 0,
    int? initialRouteIndex,
    MediaItem? desktopSeriesItem,
  }) {
    if (sourceId == 'local.device') {
      context.push(
        AppRoutePaths.shortFeed,
        extra: ShortFeedRouteArgs(
          items: [item],
          initialIndex: 0,
          isLocalFeed: true,
          initialEpisodeId: initialEpisodeId,
          initialPositionMs: initialPositionMs,
        ),
      );
      return;
    }

    if (sourceEntry == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('所属视频源「$sourceId」尚未添加，请先在「视频源」中配置后播放'),
        ),
      );
      return;
    }

    if (desktopSeriesItem != null) {
      final target = windowsSeriesTarget(desktopSeriesItem);
      if (target != null) {
        final hasHistory = initialEpisodeId?.isNotEmpty ?? false;
        context.push(
          hasHistory ? AppRoutePaths.detail : AppRoutePaths.windowsSeries,
          extra: DetailRouteArgs(
            source: sourceEntry.manifest,
            target: target,
            item: desktopSeriesItem,
            initialEpisodeId: initialEpisodeId,
            initialRouteIndex: initialRouteIndex,
            initialPositionMs: hasHistory ? initialPositionMs : null,
            windowsSeriesPlayback: hasHistory,
          ),
        );
        return;
      }
    }

    context.push(
      AppRoutePaths.shortFeed,
      extra: ShortFeedRouteArgs(
        source: sourceEntry.manifest,
        items: [item],
        initialIndex: 0,
        isLocalFeed: false,
        initialEpisodeId: initialEpisodeId,
        initialPositionMs: initialPositionMs,
      ),
    );
  }
}

class _FavoriteItemCard extends StatelessWidget {
  const _FavoriteItemCard({
    required this.favorite,
    required this.history,
    required this.coverResource,
    this.cacheGroup,
    required this.sourceName,
    required this.onTap,
    required this.onTogglePin,
    required this.onRemove,
  });

  final Favorite favorite;
  final WatchHistory? history;
  final MediaResource? coverResource;
  final MediaDownloadGroup? cacheGroup;
  final String sourceName;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final epLabel = (history != null && history!.episodeTitle.trim().isNotEmpty)
        ? '上次看到：${history!.episodeTitle.trim()}'
        : (favorite.subtitle?.trim().isNotEmpty == true
            ? favorite.subtitle!.trim()
            : '点击开始观看');

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                height: double.infinity,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    theme.brightness == Brightness.dark ? 6 : 10,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MediaCoverImage(
                        resource: coverResource,
                        url: coverResource == null ? favorite.coverUrl : null,
                        fit: BoxFit.cover,
                      ),
                      if (cacheGroup != null &&
                          cacheGroup!.badgeLabel.isNotEmpty)
                        Positioned(
                          top: 4,
                          left: 4,
                          right: 4,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: MediaCacheBadge(
                              group: cacheGroup,
                              compact: true,
                            ),
                          ),
                        ),
                      Center(
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            favorite.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (favorite.pinned) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: colors.accentRed.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '置顶',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: colors.accentRed,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: colors.pillBackground,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        sourceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            epLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.subtleText,
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: onTogglePin,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              favorite.pinned
                                  ? Icons.push_pin_rounded
                                  : Icons.push_pin_outlined,
                              size: 16,
                              color: favorite.pinned
                                  ? colors.accentRed
                                  : colors.subtleText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: onRemove,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.favorite_rounded,
                              size: 16,
                              color: colors.accentRed,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryItemCard extends StatelessWidget {
  const _HistoryItemCard({
    required this.record,
    required this.coverResource,
    this.cacheGroup,
    required this.sourceName,
    required this.onTap,
    required this.onDelete,
  });

  final WatchHistory record;
  final MediaResource? coverResource;
  final MediaDownloadGroup? cacheGroup;
  final String sourceName;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    final hasDuration = record.durationMs > 0;
    final ratio = hasDuration
        ? (record.positionMs / record.durationMs).clamp(0.0, 1.0)
        : 0.0;
    final percent = (ratio * 100).round();
    final progressLabel = hasDuration
        ? '$percent% · ${_formatDurationMs(record.positionMs)} / ${_formatDurationMs(record.durationMs)}'
        : (record.positionMs > 0
              ? '已播 ${_formatDurationMs(record.positionMs)}'
              : '刚刚观看');

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                height: double.infinity,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    theme.brightness == Brightness.dark ? 6 : 10,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MediaCoverImage(
                        resource: coverResource,
                        url: coverResource == null ? record.coverUrl : null,
                        fit: BoxFit.cover,
                      ),
                      if (cacheGroup != null &&
                          cacheGroup!.badgeLabel.isNotEmpty)
                        Positioned(
                          top: 4,
                          left: 4,
                          right: 4,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: MediaCacheBadge(
                              group: cacheGroup,
                              compact: true,
                            ),
                          ),
                        ),
                      Center(
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            record.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _formatRelativeTime(record.updatedAt),
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.subtleText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: colors.pillBackground,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            sourceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        if (record.episodeTitle.trim().isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              record.episodeTitle.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: colors.subtleText,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const Spacer(),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: hasDuration ? ratio : 0.0,
                        minHeight: 3.5,
                        backgroundColor: colors.mutedSurface,
                        color: theme.brightness == Brightness.dark
                            ? AppTheme.netflixRed
                            : theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            progressLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.subtleText,
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: onDelete,
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: colors.subtleText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatDurationMs(int ms) {
    final totalSec = (ms / 1000).round().clamp(0, 86400 * 10);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static String _formatRelativeTime(DateTime dateTime) {
    final diff = DateTime.now().difference(dateTime);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays == 1) return '昨天';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    final mm = dateTime.month.toString().padLeft(2, '0');
    final dd = dateTime.day.toString().padLeft(2, '0');
    return '$mm-$dd';
  }
}

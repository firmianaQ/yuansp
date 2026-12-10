import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/downloads/download_models.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/media_cache_badge.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/state_views.dart';

/// 二级「观看历史」页面：极简列表展示本地与已导入源的观看进度，支持左滑/点按清理与直接以沉浸短视频模式续播。
class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key, this.initialTabIndex = 0});

  /// 兼容路由预留参数。
  final int initialTabIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historiesAsync = ref.watch(watchHistoriesProvider);
    final downloadGroupMap = ref.watch(downloadGroupMapProvider);
    final allSources =
        ref.watch(allInstalledSourcesProvider).value ??
        const <InstalledSourceEntry>[];
    final sourceMap = <String, InstalledSourceEntry>{
      for (final entry in allSources) entry.manifest.id: entry,
    };
    final hasHistories = (historiesAsync.value?.isNotEmpty) ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('观看历史'),
        actions: [
          if (hasHistories)
            IconButton(
              tooltip: '清空历史记录',
              onPressed: () => _confirmClearAll(context, ref),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: historiesAsync.when(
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

          return LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final columns = width >= 900 ? 2 : 1;
              final padding = width >= 600 ? 24.0 : 16.0;
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);

              return CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(padding, 10, padding, 6),
                      child: Row(
                        children: [
                          Text(
                            '共 ${histories.length} 条记录 · 左滑或点删除可移除',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: context.appColors.subtleText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(padding, 6, padding, 28),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 12,
                        mainAxisExtent: 112.0 * textScale.clamp(1.0, 1.35),
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final record = histories[index];
                          final sourceEntry = sourceMap[record.sourceId];
                          final item = _reconstructHistoryItem(record);
                          return Dismissible(
                            key: ValueKey(record.id),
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
                              onTap: () =>
                                  _resumePlayback(context, record, item, sourceEntry),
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
          );
        },
      ),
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

  static MediaItem _reconstructHistoryItem(WatchHistory record) {
    final decodedCover = MediaCoverImage.decodeFlexible(record.coverUrl);
    if (record.extraJson.trim().isNotEmpty &&
        record.extraJson.trim() != '{}') {
      try {
        final decoded = jsonDecode(record.extraJson);
        if (decoded is Map<String, dynamic>) {
          final parsed = MediaItem.fromJson(
            decoded,
            fallbackSourceId: record.sourceId,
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
      id: record.videoId,
      sourceId: record.sourceId,
      title: record.title,
      cover: decodedCover,
      isShortVideo: true,
      detailTarget: PageTarget(
        type: 'detail',
        id: record.videoId,
        title: record.title,
      ),
    );
  }

  void _resumePlayback(
    BuildContext context,
    WatchHistory record,
    MediaItem item,
    InstalledSourceEntry? sourceEntry,
  ) {
    if (record.sourceId == 'local.device') {
      context.push(
        AppRoutePaths.shortFeed,
        extra: ShortFeedRouteArgs(
          items: [item],
          initialIndex: 0,
          isLocalFeed: true,
          initialPositionMs: record.positionMs,
        ),
      );
      return;
    }

    if (sourceEntry == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('所属视频源「${record.sourceId}」尚未添加，请先在「视频源」中配置后播放'),
        ),
      );
      return;
    }

    // 统一采用极简沉浸短视频播放模式恢复断点续播
    context.push(
      AppRoutePaths.shortFeed,
      extra: ShortFeedRouteArgs(
        source: sourceEntry.manifest,
        items: [item],
        initialIndex: 0,
        isLocalFeed: false,
        initialPositionMs: record.positionMs,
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
                  borderRadius: BorderRadius.circular(10),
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
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: hasDuration ? ratio : 0.0,
                        minHeight: 4,
                        backgroundColor: colors.mutedSurface,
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

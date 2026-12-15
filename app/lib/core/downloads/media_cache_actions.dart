import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../app/theme/app_theme.dart';
import '../navigation/app_routes.dart';
import '../providers/app_providers.dart';
import '../../shared/widgets/episode_flow_chips.dart';
import '../../shared/widgets/media_cover_image.dart';
import '../../shared/widgets/series_design_system.dart';

/// 拉取影片所有可缓存分集列表（支持单条直出短视频与多线路长短剧）。
Future<({String videoId, String title, MediaResource? cover, List<PlayRoute> routes})>
    _resolveMediaRoutes(
  WidgetRef ref,
  SourceManifest source,
  MediaItem item, {
  List<PlayRoute>? existingRoutes,
}) async {
  var routes = existingRoutes ?? const <PlayRoute>[];
  var videoId = item.id;
  var title = item.title;
  var cover = item.cover;

  if (routes.isEmpty && item.playStream != null && item.playStream!.url.trim().isNotEmpty) {
    routes = [
      PlayRoute(
        id: 'default',
        name: '默认线路',
        episodes: [
          EpisodeItem(
            id: item.id,
            title: '正片',
            stream: item.playStream,
          ),
        ],
      ),
    ];
  }

  if (routes.isEmpty) {
    final target = item.detailTarget ??
        PageTarget(type: 'detail', id: item.id, title: item.title);
    final detail = await ref
        .read(sourceExecutionServiceProvider)
        .loadVideoDetail(source, target);
    if (detail.id.trim().isNotEmpty) videoId = detail.id;
    if (detail.title.trim().isNotEmpty) title = detail.title;
    cover = detail.cover ?? cover;
    routes = detail.routes;
    if (routes.isEmpty && item.playStream != null) {
      routes = [
        PlayRoute(
          id: 'default',
          name: '默认线路',
          episodes: [
            EpisodeItem(
              id: videoId,
              title: '正片',
              stream: item.playStream,
            ),
          ],
        ),
      ];
    }
  }

  return (videoId: videoId, title: title, cover: cover, routes: routes);
}

/// 一键缓存整部剧（默认取最优/当前线路全部剧集，按第 1 集到第 N 集顺序入队）。
Future<void> cacheWholeMedia(
  BuildContext context,
  WidgetRef ref,
  SourceManifest source,
  MediaItem item, {
  List<PlayRoute>? existingRoutes,
  int routeIndex = 0,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final downloader = ref.read(downloadServiceProvider);

  var dialogShowing = false;
  if (existingRoutes == null && item.playStream == null) {
    dialogShowing = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(strokeWidth: 2.5),
                SizedBox(height: 12),
                Text('正在读取剧集目录...'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  try {
    final resolved = await _resolveMediaRoutes(
      ref,
      source,
      item,
      existingRoutes: existingRoutes,
    );
    if (dialogShowing && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      dialogShowing = false;
    }
    if (!context.mounted) return;

    if (resolved.routes.isEmpty ||
        resolved.routes[routeIndex.clamp(0, resolved.routes.length - 1)]
            .episodes.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('未读取到可缓存的视频分集')),
      );
      return;
    }

    final route =
        resolved.routes[routeIndex.clamp(0, resolved.routes.length - 1)];
    final encodedCover = MediaCoverImage.encodeResource(resolved.cover);
    final requests = <DownloadRequest>[];
    var alreadyDoneCount = 0;

    for (final ep in route.episodes) {
      final completedPath = downloader.getCompletedLocalPath(
        source.id,
        resolved.videoId,
        episodeId: ep.id,
      );
      if (completedPath != null) {
        alreadyDoneCount++;
        continue;
      }
      final stream = (ep.stream != null && ep.stream!.url.trim().isNotEmpty)
          ? ep.stream!
          : PlayableStream(
              url: '${OfflineDownloadServiceImpl.lazyStreamScheme}${Uri.encodeComponent(ep.id)}',
            );
      requests.add(
        DownloadRequest(
          sourceId: source.id,
          videoId: resolved.videoId,
          episodeId: ep.id,
          title: resolved.title,
          episodeTitle: ep.title,
          coverUrl: encodedCover,
          stream: stream,
        ),
      );
    }

    if (requests.isEmpty) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('《${resolved.title}》全部 $alreadyDoneCount 集已缓存完毕'),
        ),
      );
      return;
    }

    await downloader.enqueueBatch(requests);
    if (!context.mounted) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          alreadyDoneCount > 0
              ? '已将剩余 ${requests.length} 集加入缓存队列（共 ${route.episodes.length} 集）'
              : '已将《${resolved.title}》全部 ${requests.length} 集加入缓存队列',
        ),
        action: SnackBarAction(
          label: '查看进度',
          onPressed: () {
            messenger.hideCurrentSnackBar();
            if (context.mounted) {
              context.push(AppRoutePaths.downloads);
            }
          },
        ),
      ),
    );
  } catch (e) {
    if (dialogShowing && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    if (!context.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          e is YspException ? e.userMessage : '读取剧集目录失败：$e',
        ),
      ),
    );
  }
}

/// 弹出基于自适应流布局的多选分集缓存底部抽屉。
Future<void> showEpisodeCachePickerSheet(
  BuildContext context,
  WidgetRef ref,
  SourceManifest source,
  MediaItem item, {
  List<PlayRoute>? existingRoutes,
  int initialRouteIndex = 0,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  var dialogShowing = false;
  if (existingRoutes == null && item.playStream == null) {
    dialogShowing = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(strokeWidth: 2.5),
                SizedBox(height: 12),
                Text('正在加载可选剧集...'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  ({String videoId, String title, MediaResource? cover, List<PlayRoute> routes})
      resolved;
  try {
    resolved = await _resolveMediaRoutes(
      ref,
      source,
      item,
      existingRoutes: existingRoutes,
    );
  } catch (e) {
    if (dialogShowing && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    if (context.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text(e is YspException ? e.userMessage : '加载分集失败：$e')),
      );
    }
    return;
  }

  if (dialogShowing && context.mounted) {
    Navigator.of(context, rootNavigator: true).pop();
  }
  if (!context.mounted) return;
  if (resolved.routes.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('未找到可缓存剧集')));
    return;
  }

  var routeIdx = initialRouteIndex.clamp(0, resolved.routes.length - 1);
  final selectedIds = <String>{};
  var submitting = false;

  final desktop = isDesktopViewport(context);
  await showAdaptiveSheetOrDialog<void>(
    context: context,
    maxWidth: 640,
    builder: (ctx) => Consumer(
      builder: (ctx, sheetRef, _) {
        final tasks = sheetRef.watch(downloadTasksStreamProvider).value ??
            sheetRef.read(downloadServiceProvider).currentTasks;
        final taskByEpId = <String, DownloadTaskRecord>{
          for (final t in tasks)
            if (t.sourceId == source.id && t.videoId == resolved.videoId)
              t.episodeId: t,
        };

        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final eps = resolved.routes[routeIdx].episodes;
            final selectableIds = <String>[
              for (final ep in eps)
                if (taskByEpId[ep.id]?.status != DownloadStatus.completed) ep.id,
            ];
            final allSelected = selectableIds.isNotEmpty &&
                selectableIds.every(selectedIds.contains);

            final chipItems = [
              for (final ep in eps)
                EpisodeChipData(
                  episodeId: ep.id,
                  title: ep.title,
                  isSelected: selectedIds.contains(ep.id),
                  isCompleted:
                      taskByEpId[ep.id]?.status == DownloadStatus.completed,
                  isDownloading:
                      taskByEpId[ep.id]?.status == DownloadStatus.downloading ||
                      taskByEpId[ep.id]?.status == DownloadStatus.queued,
                  isPaused: taskByEpId[ep.id]?.status == DownloadStatus.paused,
                  isFailed: taskByEpId[ep.id]?.status == DownloadStatus.failed,
                  progress: taskByEpId[ep.id]?.progress ?? 0.0,
                ),
            ];

            Widget buildPickerContent(ScrollController? scrollController) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.download_for_offline_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '选择缓存剧集（共 ${eps.length} 集）',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                        TextButton(
                          onPressed: selectableIds.isEmpty
                              ? null
                              : () {
                                  setModalState(() {
                                    if (allSelected) {
                                      selectedIds.clear();
                                    } else {
                                      selectedIds.addAll(selectableIds);
                                    }
                                  });
                                },
                          child: Text(allSelected ? '取消全选' : '全选未缓存'),
                        ),
                      ],
                    ),
                    if (resolved.routes.length > 1) ...[
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: resolved.routes.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (_, idx) => ChoiceChip(
                            label: Text(resolved.routes[idx].name),
                            selected: idx == routeIdx,
                            onSelected: (_) {
                              setModalState(() {
                                routeIdx = idx;
                                selectedIds.clear();
                              });
                            },
                          ),
                        ),
                      ),
                    ],
                    const Divider(),
                    Expanded(
                      child: SingleChildScrollView(
                        controller: scrollController,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: EpisodeFlowChips(
                          episodes: chipItems,
                          selectionMode: true,
                          onTap: (idx) {
                            final ep = eps[idx];
                            if (taskByEpId[ep.id]?.status ==
                                DownloadStatus.completed) {
                              return;
                            }
                            setModalState(() {
                              if (!selectedIds.remove(ep.id)) {
                                selectedIds.add(ep.id);
                              }
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: submitting
                                ? null
                                : () async {
                                    Navigator.of(ctx).pop();
                                    await cacheWholeMedia(
                                      context,
                                      ref,
                                      source,
                                      item,
                                      existingRoutes: resolved.routes,
                                      routeIndex: routeIdx,
                                    );
                                  },
                            icon: const Icon(Icons.playlist_add_check_rounded),
                            label: const Text('缓存整部剧'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: (selectedIds.isEmpty || submitting)
                                ? null
                                : () async {
                                    setModalState(() => submitting = true);
                                    final encodedCover =
                                        MediaCoverImage.encodeResource(
                                      resolved.cover,
                                    );
                                    final requests = <DownloadRequest>[];
                                    for (final ep in eps) {
                                      if (!selectedIds.contains(ep.id)) continue;
                                      final stream = (ep.stream != null &&
                                              ep.stream!.url.trim().isNotEmpty)
                                          ? ep.stream!
                                          : PlayableStream(
                                              url:
                                                  '${OfflineDownloadServiceImpl.lazyStreamScheme}${Uri.encodeComponent(ep.id)}',
                                            );
                                      requests.add(
                                        DownloadRequest(
                                          sourceId: source.id,
                                          videoId: resolved.videoId,
                                          episodeId: ep.id,
                                          title: resolved.title,
                                          episodeTitle: ep.title,
                                          coverUrl: encodedCover,
                                          stream: stream,
                                        ),
                                      );
                                    }
                                    await sheetRef
                                        .read(downloadServiceProvider)
                                        .enqueueBatch(requests);
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                    if (context.mounted) {
                                      messenger.hideCurrentSnackBar();
                                      messenger.showSnackBar(
                                        SnackBar(
                                          duration: const Duration(seconds: 2),
                                          content: Text(
                                            '已将 ${requests.length} 个剧集加入离线缓存队列',
                                          ),
                                          action: SnackBarAction(
                                            label: '查看进度',
                                            onPressed: () {
                                              messenger.hideCurrentSnackBar();
                                              if (context.mounted) {
                                                context.push(
                                                  AppRoutePaths.downloads,
                                                );
                                              }
                                            },
                                          ),
                                        ),
                                      );
                                    }
                                  },
                            icon: const Icon(Icons.download_rounded),
                            label: Text('缓存已选 (${selectedIds.length})'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            if (desktop) {
              return SizedBox(height: 540, child: buildPickerContent(null));
            }
            return DraggableScrollableSheet(
              initialChildSize: 0.68,
              minChildSize: 0.42,
              maxChildSize: 0.92,
              expand: false,
              builder: (ctx, scrollController) =>
                  buildPickerContent(scrollController),
            );
          },
        );
      },
    ),
  );
}

/// 首页 / 发现页长按影片海报弹出的快捷操作底部抽屉（整部剧缓存、分集选择与缓存管理）。
Future<void> showMediaLongPressActionSheet(
  BuildContext context, {
  required WidgetRef ref,
  required SourceManifest source,
  required MediaItem item,
  VoidCallback? onPlay,
}) async {
  HapticFeedback.mediumImpact();
  final theme = Theme.of(context);
  final colors = context.appColors;

  final desktop = isDesktopViewport(context);
  await showAdaptiveSheetOrDialog<void>(
    context: context,
    maxWidth: 440,
    builder: (ctx) => Consumer(
      builder: (ctx, sheetRef, _) {
        final groupMap = sheetRef.watch(downloadGroupMapProvider);
        final group = groupMap['${source.id}::${item.id}'];
        final downloader = sheetRef.read(downloadServiceProvider);

        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, desktop ? 16 : 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    MediaCoverImage(
                      resource: item.cover,
                      width: 52,
                      height: 70,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            group != null
                                ? '${source.name} · ${group.summaryLabel}'
                                : source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.subtleText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.download_for_offline_rounded),
                  title: Text(
                    group != null && group.hasCompleted
                        ? '缓存整部剧（自动补全未缓存集）'
                        : '缓存整部剧',
                  ),
                  subtitle: const Text('整剧按正序排队缓存，支持后台服务持续下载'),
                  onTap: () {
                    Navigator.pop(ctx);
                    cacheWholeMedia(context, ref, source, item);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.checklist_rounded),
                  title: const Text('选择分集缓存'),
                  subtitle: const Text('打开剧集列表挑选指定集数'),
                  onTap: () {
                    Navigator.pop(ctx);
                    showEpisodeCachePickerSheet(context, ref, source, item);
                  },
                ),
                if (onPlay != null)
                  ListTile(
                    leading: const Icon(Icons.play_circle_outline_rounded),
                    title: const Text('立即播放'),
                    onTap: () {
                      Navigator.pop(ctx);
                      onPlay();
                    },
                  ),
                if (group != null && group.isActive)
                  ListTile(
                    leading: const Icon(Icons.pause_circle_outline_rounded),
                    title: const Text('暂停本剧下载'),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await downloader.pauseGroup(group.sourceId, group.videoId);
                    },
                  ),
                if (group != null && !group.isActive && (group.pausedEpisodes > 0 || group.failedEpisodes > 0))
                  ListTile(
                    leading: const Icon(Icons.play_arrow_rounded),
                    title: const Text('继续下载剩余剧集'),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await downloader.resumeGroup(group.sourceId, group.videoId);
                    },
                  ),
                if (group != null) ...[
                  ListTile(
                    leading: const Icon(Icons.folder_copy_outlined),
                    title: const Text('在下载管理中查看'),
                    onTap: () {
                      Navigator.pop(ctx);
                      context.push(AppRoutePaths.downloads);
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: colors.accentRed,
                    ),
                    title: Text(
                      '删除本剧缓存',
                      style: TextStyle(color: colors.accentRed),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await downloader.deleteGroup(
                        group.sourceId,
                        group.videoId,
                        deleteFiles: true,
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

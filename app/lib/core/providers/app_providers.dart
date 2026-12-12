import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

import '../database/app_database.dart';
import '../downloads/download_foreground_bridge.dart';
import '../downloads/download_models.dart';
import '../js/flutter_js_bridge.dart';
import '../lan/lan_web_console_handler.dart';
import '../settings/app_settings.dart';
import '../storage/device_storage_service.dart';
import '../window/desktop_window_service.dart';

/// 应用运行时持久化工作目录配置（在 main 启动时按平台支持目录注入覆盖）。
class AppRuntimeDirs {
  const AppRuntimeDirs({
    required this.proxyCacheDir,
    required this.downloadDir,
  });

  /// 本地媒体代理文件沙箱与缓存目录。
  final Directory proxyCacheDir;

  /// 离线视频缓存主目录。
  final Directory downloadDir;
}

/// 运行时目录 Provider（默认回退到系统临时目录，确保测试和无路径环境下不报错）。
final appRuntimeDirsProvider = Provider<AppRuntimeDirs>((ref) {
  final root = Directory('${Directory.systemTemp.path}/yuansp_261206');
  return AppRuntimeDirs(
    proxyCacheDir: Directory('${root.path}/proxy_cache'),
    downloadDir: Directory('${root.path}/downloads'),
  );
});

/// 从数据库恢复的初始离线下载任务列表 Provider（可在启动期覆盖）。
final initialDownloadTasksProvider = Provider<List<DownloadTaskRecord>>((ref) {
  return const [];
});

/// 全局本地 SQLite 数据库实例。
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

/// 桌面端原生窗口控制服务（默认 Noop，确保测试与移动端零原生依赖；桌面端由 main 启动时覆盖注入）。
final desktopWindowServiceProvider = Provider<DesktopWindowService>((ref) {
  final service = DesktopWindowService.noop();
  ref.onDispose(service.dispose);
  return service;
});

/// 设备本地视频扫描与下载目录源配置文件扫描服务。
final deviceStorageServiceProvider = Provider<DeviceStorageService>((ref) {
  return DeviceStorageService();
});

/// 全局偏好设置状态。
final appSettingsProvider =
    AsyncNotifierProvider<AppSettingsNotifier, AppSettings>(
      AppSettingsNotifier.new,
    );

/// 本地媒体代理服务器（支持 206 Range 断点传输与动态反向代理流转发）。
final mediaProxyProvider = Provider<LocalMediaProxyServer>((ref) {
  final dirs = ref.watch(appRuntimeDirsProvider);
  final proxy = LocalMediaProxyServerImpl(rootDir: dirs.proxyCacheDir);
  ref.onDispose(proxy.dispose);
  return proxy;
});

/// 安全构建跨平台 JS 运行时桥接器（在无原生动态库的测试环境自动回退 Noop）。
JsRuntimeBridge createSafeJsBridge() {
  try {
    return FlutterJsBridge();
  } on Object {
    return NoopJsRuntimeBridge();
  }
}

/// JavaScript 运行时桥接器实例（主要用于测试或单脚本独立执行）。
final jsRuntimeBridgeProvider = Provider<JsRuntimeBridge>((ref) {
  final bridge = createSafeJsBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});

/// 统一源执行服务门面（串联五轨执行器、Drift 源隔离 KV 持久化、本地代理及实时日志）。
final sourceExecutionServiceProvider = Provider<SourceExecutionService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final proxy = ref.watch(mediaProxyProvider);
  final service = SourceExecutionServiceImpl(
    jsBridgeFactory: createSafeJsBridge,
    proxyServer: proxy,
    readKv: db.readSourceKv,
    writeKv: db.writeSourceKv,
    clearKv: db.clearSourceKv,
  );
  ref.onDispose(service.dispose);
  return service;
});

/// 离线下载管理服务（支持 MP4 Range 续传、HLS M3U8 本地化与 Drift 状态持久化）。
final downloadServiceProvider = Provider<OfflineDownloadService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final dirs = ref.watch(appRuntimeDirsProvider);
  final initialTasks = ref.watch(initialDownloadTasksProvider);
  final initialConcurrent =
      ref.read(appSettingsProvider).value?.maxConcurrentDownloads ?? 3;

  final service = OfflineDownloadServiceImpl(
    downloadRootDir: dirs.downloadDir,
    maxConcurrent: initialConcurrent,
    initialTasks: initialTasks,
    onTaskUpdated: (task) async {
      await db.upsertDownloadRecord(
        DownloadRecordsCompanion(
          taskId: drift.Value(task.taskId),
          sourceId: drift.Value(task.sourceId),
          videoId: drift.Value(task.videoId),
          episodeId: drift.Value(task.episodeId),
          title: drift.Value(task.title),
          episodeTitle: drift.Value(task.episodeTitle),
          coverUrl: drift.Value(task.coverUrl),
          sourceUrl: drift.Value(task.sourceUrl),
          localPath: drift.Value(task.localPath),
          status: drift.Value(task.status.name),
          progress: drift.Value(task.progress),
          downloadedBytes: drift.Value(task.downloadedBytes),
          totalBytes: drift.Value(task.totalBytes),
          totalSegments: drift.Value(task.totalSegments),
          completedSegments: drift.Value(task.completedSegments),
          errorMessage: drift.Value(task.errorMessage),
          createdAt: drift.Value(task.createdAt),
          updatedAt: drift.Value(DateTime.now()),
        ),
      );
    },
    onTaskDeleted: db.deleteDownloadRecord,
    onResolveStream: (task) async {
      try {
        final sources = await db.getAllInstalledSources();
        InstalledSource? matched;
        for (final s in sources) {
          if (s.id == task.sourceId) {
            matched = s;
            break;
          }
        }
        if (matched == null) return null;
        final decoded = jsonDecode(matched.manifestJson);
        if (decoded is! Map<String, dynamic>) return null;
        final manifest = SourceManifest.fromJson(decoded);
        final execService = ref.read(sourceExecutionServiceProvider);
        return await execService.resolvePlayStream(
          manifest,
          episodeId: task.episodeId.isNotEmpty ? task.episodeId : task.videoId,
        );
      } catch (_) {
        return null;
      }
    },
  );

  ref.listen<AsyncValue<AppSettings>>(appSettingsProvider, (_, next) {
    final maxC = next.value?.maxConcurrentDownloads;
    if (maxC != null) {
      service.updateMaxConcurrent(maxC);
    }
  });

  ref.onDispose(service.dispose);
  return service;
});

/// 实时离线下载任务列表流（首帧即推送当前快照，避免界面闪烁）。
final downloadTasksStreamProvider =
    StreamProvider<List<DownloadTaskRecord>>((ref) async* {
      final service = ref.watch(downloadServiceProvider);
      yield service.currentTasks;
      yield* service.tasksStream;
    });

/// 按剧集聚合后的下载分组列表（用于下载管理宫格展示）。
final downloadGroupsProvider = Provider<List<MediaDownloadGroup>>((ref) {
  final tasks =
      ref.watch(downloadTasksStreamProvider).value ??
      ref.watch(downloadServiceProvider).currentTasks;
  return groupDownloadTasks(tasks);
});

/// 按 `sourceId::videoId` 索引的剧集缓存状态表（供全站海报/历史封面实时标示「已缓存」）。
final downloadGroupMapProvider = Provider<Map<String, MediaDownloadGroup>>((
  ref,
) {
  final groups = ref.watch(downloadGroupsProvider);
  return {for (final g in groups) g.key: g};
});

/// 全局 Android 前台下载服务保活桥接器（由根组件持续挂载保活）。
final downloadForegroundBridgeProvider = Provider<DownloadForegroundBridge>((
  ref,
) {
  final downloadService = ref.watch(downloadServiceProvider);
  final bridge = DownloadForegroundBridge(downloadService);
  ref.onDispose(bridge.dispose);
  return bridge;
});

/// 局域网 Web 控制台与 JSON API 挂载器（挂载到 LocalMediaProxyServer，供同 Wi-Fi 浏览器选源/搜索/选集/播放）。
final lanWebConsoleProvider = Provider<LanWebConsoleHandler>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final exec = ref.watch(sourceExecutionServiceProvider);
  final proxy = ref.watch(mediaProxyProvider);
  final handler = LanWebConsoleHandler(
    database: db,
    executionService: exec,
    proxyServer: proxy,
  );
  proxy.setFallbackHandler(handler.handleRequest);
  ref.onDispose(() => proxy.setFallbackHandler(null));
  return handler;
});

/// 开源 DLNA 局域网投屏控制服务。
final dlnaCastServiceProvider = Provider<DlnaCastService>((ref) {
  return DlnaCastServiceImpl();
});

/// 远程源仓库拉取与镜像容灾服务（自动读取本地配置的 GitHub 私有仓库令牌，仅直连官方 GitHub 域发送）。
final githubRepoServiceProvider = Provider<GitHubRepoService>((ref) {
  final service = GitHubRepoServiceImpl(
    authTokenProvider: () =>
        ref.read(appSettingsProvider).value?.githubToken ?? '',
  );
  ref.onDispose(service.dispose);
  return service;
});

/// 已订阅的远程源仓库实时流。
final subscribedReposProvider = StreamProvider<List<SubscribedRepo>>((ref) {
  return ref.watch(appDatabaseProvider).watchSubscribedRepos();
});

/// 将数据库中的下载记录行安全还原为服务运行时任务模型。
DownloadTaskRecord downloadRecordToTask(DownloadRecord row) {
  final parsedStatus = DownloadStatus.values.firstWhere(
    (s) => s.name == row.status,
    orElse: () => DownloadStatus.paused,
  );
  return DownloadTaskRecord(
    taskId: row.taskId,
    sourceId: row.sourceId,
    videoId: row.videoId,
    episodeId: row.episodeId,
    title: row.title,
    episodeTitle: row.episodeTitle,
    coverUrl: row.coverUrl,
    sourceUrl: row.sourceUrl,
    localPath: row.localPath,
    status: parsedStatus,
    progress: row.progress,
    downloadedBytes: row.downloadedBytes,
    totalBytes: row.totalBytes,
    totalSegments: row.totalSegments,
    completedSegments: row.completedSegments,
    errorMessage: row.errorMessage,
    createdAt: row.createdAt,
  );
}

/// 将数据库已安装源行反序列化为 SourceManifest 的组合模型。
class InstalledSourceEntry {
  const InstalledSourceEntry({
    required this.record,
    required this.manifest,
  });

  /// 数据库记录元信息（启用状态、隐藏标记等）。
  final InstalledSource record;

  /// 解析后的 YSP-v2 源清单。
  final SourceManifest manifest;
}

/// 监听全部已安装源（包含已禁用与隐藏源，供源管理中心展示）。
final allInstalledSourcesProvider =
    StreamProvider<List<InstalledSourceEntry>>((ref) {
      final db = ref.watch(appDatabaseProvider);
      return db.watchInstalledSources().map((rows) {
        final entries = <InstalledSourceEntry>[];
        for (final row in rows) {
          try {
            final jsonMap = jsonDecode(row.manifestJson);
            if (jsonMap is Map<String, dynamic>) {
              entries.add(
                InstalledSourceEntry(
                  record: row,
                  manifest: SourceManifest.fromJson(jsonMap),
                ),
              );
            }
          } catch (_) {
            // 跳过异常损坏的数据行，防止整列表崩溃
          }
        }
        return entries;
      });
    });

/// 监听对前端页面可见的启用源（自动过滤禁用源及未解锁的隐藏源）。
final installedSourcesProvider = Provider<AsyncValue<List<InstalledSourceEntry>>>((
  ref,
) {
  final allAsync = ref.watch(allInstalledSourcesProvider);
  final showHidden =
      ref.watch(appSettingsProvider).value?.showHiddenSources ?? false;
  return allAsync.whenData(
    (items) => items
        .where(
          (entry) =>
              entry.record.enabled && (showHidden || !entry.record.isHidden),
        )
        .toList(growable: false),
  );
});

/// 当前选中的源 ID 控制器。
class ActiveSourceIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  /// 切换当前激活源 ID。
  void select(String? sourceId) {
    state = sourceId;
  }
}

/// 当前选中的源 ID Provider。
final activeSourceIdProvider =
    NotifierProvider<ActiveSourceIdNotifier, String?>(
      ActiveSourceIdNotifier.new,
    );

/// 当前激活中的视频源（若未显式指定则自动选中首个可用源）。
final activeSourceProvider = Provider<InstalledSourceEntry?>((ref) {
  final visibleSources = ref.watch(installedSourcesProvider).value ?? const [];
  if (visibleSources.isEmpty) return null;
  final selectedId = ref.watch(activeSourceIdProvider);
  if (selectedId != null) {
    for (final item in visibleSources) {
      if (item.manifest.id == selectedId) return item;
    }
  }
  return visibleSources.first;
});

/// 源运行时实时日志缓存（保留最近 200 条供日志面板展示）。
final sourceLogsProvider = StreamProvider<List<SourceLogEntry>>((ref) async* {
  final service = ref.watch(sourceExecutionServiceProvider);
  final buffer = <SourceLogEntry>[];
  yield const [];
  await for (final entry in service.logsStream) {
    buffer.add(entry);
    if (buffer.length > 200) {
      buffer.removeAt(0);
    }
    yield List<SourceLogEntry>.unmodifiable(buffer);
  }
});

/// 观看历史实时流。
final watchHistoriesProvider = StreamProvider<List<WatchHistory>>((ref) {
  return ref.watch(appDatabaseProvider).watchHistoriesStream();
});

/// 收藏书架实时流。
final favoritesProvider = StreamProvider<List<Favorite>>((ref) {
  return ref.watch(appDatabaseProvider).watchFavoritesStream();
});

/// 搜索历史实时流。
final searchHistoriesProvider = StreamProvider<List<SearchHistory>>((ref) {
  return ref.watch(appDatabaseProvider).watchSearchHistories();
});

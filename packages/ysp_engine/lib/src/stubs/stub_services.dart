import 'dart:async';

import 'package:ysp_protocol/ysp_protocol.dart';

import '../contracts/dlna_cast_service.dart';
import '../contracts/github_repo_service.dart';
import '../contracts/offline_download_service.dart';
import '../contracts/source_execution_service.dart';

/// 阶段 1 最小可编译占位服务实现，供阶段 2 并发前端编译与测试使用；
/// 阶段 2 泳道 A 将在对应 impl 目录提供完整生产实现。
class StubSourceExecutionService implements SourceExecutionService {
  final _logs = StreamController<SourceLogEntry>.broadcast();

  @override
  Stream<SourceLogEntry> get logsStream => _logs.stream;

  @override
  Future<List<CategoryTab>> loadHomeTabs(SourceManifest source) async => const [];

  @override
  Future<ContentPage> loadSectionPage(
    SourceManifest source,
    PageTarget target, {
    int page = 1,
    int pageSize = 30,
    Map<String, String> filters = const {},
  }) async =>
      const ContentPage();

  @override
  Future<ContentPage> search(
    SourceManifest source,
    String keyword, {
    int page = 1,
    Map<String, String> filters = const {},
  }) async =>
      const ContentPage();

  @override
  Stream<AggregateSearchResult> aggregateSearch(
    List<SourceManifest> sources,
    String keyword, {
    int page = 1,
  }) =>
      const Stream.empty();

  @override
  Future<VideoDetail> loadVideoDetail(
    SourceManifest source,
    PageTarget target,
  ) async {
    return VideoDetail(
      id: target.id,
      sourceId: source.id,
      title: target.title ?? '',
    );
  }

  @override
  Future<PlayableStream> resolvePlayStream(
    SourceManifest source, {
    required String episodeId,
    PlayableStream? existing,
  }) async =>
      existing ?? const PlayableStream(url: '');

  @override
  Future<CreatorProfile> loadCreatorProfile(
    SourceManifest source,
    String creatorId,
  ) async =>
      CreatorProfile(id: creatorId, name: '创作者');

  @override
  Future<List<DanmakuItem>> loadDanmaku(
    SourceManifest source,
    String url,
  ) async =>
      const [];

  @override
  Future<SourceManifest> validateAndInspectSource(String rawContent) async {
    throw const YspException(
      YspErrorCode.unsupportedEngine,
      '源校验器尚未挂载',
    );
  }

  @override
  Future<void> clearSourceCache(String sourceId) async {}

  @override
  Future<void> dispose() async {
    await _logs.close();
  }
}

/// 占位 GitHub 服务。
class StubGitHubRepoService implements GitHubRepoService {
  @override
  Future<RepositoryManifest> fetchRepository(
    String url, {
    List<String> mirrors = const [],
    String? authToken,
  }) async =>
      const RepositoryManifest(id: 'stub', name: '占位仓库');

  @override
  Future<SourceManifest> fetchSourceContent(
    RepositorySourceEntry entry, {
    String? baseRepoUrl,
    List<String> mirrors = const [],
    bool verifySha256 = true,
    String? authToken,
  }) async {
    throw const YspException(
      YspErrorCode.notFound,
      'GitHub 仓库服务未初始化',
    );
  }

  @override
  Future<GitHubReleaseInfo?> checkLatestRelease(
    String ownerRepo,
    String currentVersion, {
    List<String> mirrors = const [],
    String? authToken,
  }) async =>
      null;

  @override
  Future<int?> probeMirrorLatency(String mirrorPrefix) async => null;
}

/// 占位离线下载服务。
class StubOfflineDownloadService implements OfflineDownloadService {
  final _ctrl = StreamController<List<DownloadTaskRecord>>.broadcast();

  @override
  Stream<List<DownloadTaskRecord>> get tasksStream => _ctrl.stream;

  @override
  List<DownloadTaskRecord> get currentTasks => const [];

  @override
  Future<DownloadTaskRecord> enqueue(DownloadRequest request) async {
    return DownloadTaskRecord(
      taskId: '${request.sourceId}_${request.videoId}_${request.episodeId}',
      sourceId: request.sourceId,
      videoId: request.videoId,
      episodeId: request.episodeId,
      title: request.title,
      episodeTitle: request.episodeTitle,
      coverUrl: request.coverUrl,
      sourceUrl: request.stream.url,
      status: DownloadStatus.queued,
      createdAt: DateTime.now(),
    );
  }

  @override
  Future<List<DownloadTaskRecord>> enqueueBatch(
    List<DownloadRequest> requests,
  ) async {
    final results = <DownloadTaskRecord>[];
    for (final request in requests) {
      results.add(await enqueue(request));
    }
    return results;
  }

  @override
  Future<void> pause(String taskId) async {}

  @override
  Future<void> resume(String taskId) async {}

  @override
  Future<void> retry(String taskId) async {}

  @override
  Future<void> delete(String taskId, {bool deleteFiles = true}) async {}

  @override
  Future<void> pauseGroup(String sourceId, String videoId) async {}

  @override
  Future<void> resumeGroup(String sourceId, String videoId) async {}

  @override
  Future<void> deleteGroup(
    String sourceId,
    String videoId, {
    bool deleteFiles = true,
  }) async {}

  @override
  List<DownloadTaskRecord> getTasksForMedia(String sourceId, String videoId) =>
      const [];

  @override
  Future<void> pauseAll() async {}

  @override
  Future<void> resumeAll() async {}

  @override
  Future<StorageUsageInfo> getStorageUsage() async =>
      const StorageUsageInfo(usedBytes: 0, taskCount: 0, completedCount: 0);

  @override
  String? getCompletedLocalPath(
    String sourceId,
    String videoId, {
    String? episodeId,
  }) =>
      null;

  @override
  void updateMaxConcurrent(int maxConcurrent) {}

  @override
  Future<void> dispose() async {
    await _ctrl.close();
  }
}

/// 占位 DLNA 服务。
class StubDlnaCastService implements DlnaCastService {
  @override
  Future<List<DlnaDevice>> discoverDevices({
    Duration timeout = const Duration(seconds: 4),
  }) async =>
      const [];

  @override
  Future<void> castMedia(
    DlnaDevice device,
    PlayableStream stream, {
    required String title,
  }) async {}

  @override
  Future<void> play(DlnaDevice device) async {}

  @override
  Future<void> pause(DlnaDevice device) async {}

  @override
  Future<void> seek(DlnaDevice device, Duration position) async {}

  @override
  Future<void> stop(DlnaDevice device) async {}
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

import '../contracts/offline_download_service.dart';
import '../utils/url_template.dart';

/// 离线下载管理服务纯 Dart 实现。
///
/// 支持 `maxConcurrent`（1~8）队列并发调度、MP4 HTTP `Range` 断点续传、
/// 以及 HLS `.m3u8` Master/Media Playlist 递归解析、`#EXT-X-KEY`/`#EXT-X-MAP` 本地化、
/// `.ts` 分片并发重试下载与本地 `index.m3u8` 重写。
class OfflineDownloadServiceImpl implements OfflineDownloadService {
  /// 延迟解析流协议前缀（用于整部剧批量入队时先占坑排队，下载轮到该集再实时解析播放地址）。
  static const String lazyStreamScheme = 'ysp-lazy://';

  OfflineDownloadServiceImpl({
    required Directory downloadRootDir,
    int maxConcurrent = 3,
    Dio? dio,
    List<DownloadTaskRecord> initialTasks = const [],
    Future<void> Function(DownloadTaskRecord task)? onTaskUpdated,
    Future<void> Function(String taskId)? onTaskDeleted,
    Future<PlayableStream?> Function(DownloadTaskRecord task)? onResolveStream,
    int segmentConcurrent = 4,
    int segmentMaxRetries = 3,
    String defaultUserAgent = 'YuanSP-Downloader/2.0',
  })  : _rootDir = downloadRootDir,
        _maxConcurrent = maxConcurrent.clamp(1, 8),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                followRedirects: true,
                maxRedirects: 5,
              ),
            ),
        _ownsDio = dio == null,
        _onTaskUpdated = onTaskUpdated,
        _onTaskDeleted = onTaskDeleted,
        _onResolveStream = onResolveStream,
        _segmentConcurrent = segmentConcurrent.clamp(1, 8),
        _segmentMaxRetries = segmentMaxRetries.clamp(1, 10),
        _defaultUserAgent = defaultUserAgent {
    for (final task in initialTasks) {
      // 重启恢复时将遗留运行态安全重置为 paused，避免僵尸状态
      final normalized = task.status == DownloadStatus.downloading
          ? task.copyWith(status: DownloadStatus.paused)
          : task;
      _tasks.add(normalized);
    }
  }

  static final RegExp _uriAttrPattern = RegExp(r'URI="([^"]+)"');
  static final RegExp _bandwidthPattern = RegExp(r'BANDWIDTH=(\d+)');
  static final RegExp _contentRangeTotalPattern = RegExp(r'bytes\s+\d+-\d+/(\d+)');

  final Directory _rootDir;
  int _maxConcurrent;
  final Dio _dio;
  final bool _ownsDio;
  final Future<void> Function(DownloadTaskRecord task)? _onTaskUpdated;
  final Future<void> Function(String taskId)? _onTaskDeleted;
  final Future<PlayableStream?> Function(DownloadTaskRecord task)?
      _onResolveStream;
  final int _segmentConcurrent;
  final int _segmentMaxRetries;
  final String _defaultUserAgent;

  final List<DownloadTaskRecord> _tasks = [];
  final Map<String, DownloadRequest> _requestCache = {};
  final Map<String, CancelToken> _activeCancelTokens = {};
  final Map<String, Future<void>> _activeFutures = {};
  final Set<String> _activeIds = {};
  final StreamController<List<DownloadTaskRecord>> _streamController =
      StreamController<List<DownloadTaskRecord>>.broadcast();

  bool _disposed = false;

  @override
  Stream<List<DownloadTaskRecord>> get tasksStream => _streamController.stream;

  @override
  List<DownloadTaskRecord> get currentTasks =>
      List<DownloadTaskRecord>.unmodifiable(_tasks);

  @override
  Future<DownloadTaskRecord> enqueue(DownloadRequest request) async {
    if (_disposed) {
      throw const YspException(YspErrorCode.cancelled, '下载服务已释放');
    }

    final taskId = _buildTaskId(
      request.sourceId,
      request.videoId,
      request.episodeId,
    );
    _requestCache[taskId] = request;

    final existingIdx = _tasks.indexWhere((t) => t.taskId == taskId);
    if (existingIdx >= 0) {
      final existing = _tasks[existingIdx];
      if (existing.status == DownloadStatus.completed &&
          existing.localPath != null &&
          await File(existing.localPath!).exists()) {
        return existing;
      }
      if (existing.status == DownloadStatus.queued ||
          existing.status == DownloadStatus.downloading) {
        return existing;
      }
      final reset = existing.copyWith(
        status: DownloadStatus.queued,
        errorMessage: null,
      );
      _tasks[existingIdx] = reset;
      await _persistAndNotify(reset);
      _scheduleNext();
      return reset;
    }

    final record = DownloadTaskRecord(
      taskId: taskId,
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
    _tasks.insert(0, record);
    await _persistAndNotify(record);
    _scheduleNext();
    return record;
  }

  @override
  Future<List<DownloadTaskRecord>> enqueueBatch(
    List<DownloadRequest> requests,
  ) async {
    if (_disposed) {
      throw const YspException(YspErrorCode.cancelled, '下载服务已释放');
    }
    if (requests.isEmpty) return const [];

    final baseTime = DateTime.now();
    final batchResults = <DownloadTaskRecord>[];
    final newlyCreated = <DownloadTaskRecord>[];
    final toPersist = <DownloadTaskRecord>[];

    for (var i = 0; i < requests.length; i++) {
      final request = requests[i];
      final taskId = _buildTaskId(
        request.sourceId,
        request.videoId,
        request.episodeId,
      );
      _requestCache[taskId] = request;

      final existingIdx = _tasks.indexWhere((t) => t.taskId == taskId);
      if (existingIdx >= 0) {
        final existing = _tasks[existingIdx];
        if (existing.status == DownloadStatus.completed &&
            existing.localPath != null &&
            await File(existing.localPath!).exists()) {
          batchResults.add(existing);
          continue;
        }
        if (existing.status == DownloadStatus.queued ||
            existing.status == DownloadStatus.downloading) {
          batchResults.add(existing);
          continue;
        }
        final reset = existing.copyWith(
          sourceUrl: request.stream.url.isNotEmpty ? request.stream.url : null,
          status: DownloadStatus.queued,
          errorMessage: null,
        );
        _tasks[existingIdx] = reset;
        toPersist.add(reset);
        batchResults.add(reset);
        continue;
      }

      // 保持同批任务拥有严格单调递增的时间戳，确保按第 1 集 -> 第 N 集正序缓存
      final record = DownloadTaskRecord(
        taskId: taskId,
        sourceId: request.sourceId,
        videoId: request.videoId,
        episodeId: request.episodeId,
        title: request.title,
        episodeTitle: request.episodeTitle,
        coverUrl: request.coverUrl,
        sourceUrl: request.stream.url,
        status: DownloadStatus.queued,
        createdAt: baseTime.add(Duration(milliseconds: i)),
      );
      newlyCreated.add(record);
      toPersist.add(record);
      batchResults.add(record);
    }

    if (newlyCreated.isNotEmpty) {
      _tasks.insertAll(0, newlyCreated);
    }

    _emitTasks();
    if (_onTaskUpdated != null) {
      for (final record in toPersist) {
        await _onTaskUpdated(record);
      }
    }
    _scheduleNext();
    return batchResults;
  }

  @override
  Future<void> pause(String taskId) async {
    final token = _activeCancelTokens[taskId];
    if (token != null && !token.isCancelled) {
      token.cancel('用户手动暂停下载');
    }
    final activeFuture = _activeFutures[taskId];
    if (activeFuture != null) {
      try {
        await activeFuture;
      } on Object {
        // 忽略取消过程中抛出的异常
      }
    }
    final idx = _tasks.indexWhere((t) => t.taskId == taskId);
    if (idx < 0) return;
    final current = _tasks[idx];
    if (current.status == DownloadStatus.completed) return;
    final next = current.copyWith(
      status: DownloadStatus.paused,
      errorMessage: null,
    );
    _tasks[idx] = next;
    await _persistAndNotify(next);
  }

  @override
  Future<void> resume(String taskId) async {
    final idx = _tasks.indexWhere((t) => t.taskId == taskId);
    if (idx < 0) return;
    final current = _tasks[idx];
    if (current.status == DownloadStatus.completed ||
        current.status == DownloadStatus.downloading) {
      return;
    }
    final next = current.copyWith(
      status: DownloadStatus.queued,
      errorMessage: null,
    );
    _tasks[idx] = next;
    await _persistAndNotify(next);
    _scheduleNext();
  }

  @override
  Future<void> retry(String taskId) => resume(taskId);

  @override
  Future<void> delete(String taskId, {bool deleteFiles = true}) async {
    final token = _activeCancelTokens.remove(taskId);
    if (token != null && !token.isCancelled) {
      token.cancel('任务已被删除');
    }
    final activeFuture = _activeFutures[taskId];
    if (activeFuture != null) {
      try {
        await activeFuture;
      } on Object {
        // 忽略任务退出异常
      }
    }
    _activeIds.remove(taskId);
    _requestCache.remove(taskId);
    _tasks.removeWhere((t) => t.taskId == taskId);
    _emitTasks();

    if (_onTaskDeleted != null) {
      await _onTaskDeleted(taskId);
    }

    if (deleteFiles) {
      final taskDir = Directory(_taskDirPath(taskId));
      if (await taskDir.exists()) {
        try {
          await taskDir.delete(recursive: true);
        } on FileSystemException {
          // 忽略文件占用错误
        }
      }
    }
    _scheduleNext();
  }

  @override
  Future<void> pauseAll() async {
    // 先把所有未开始下载的排队任务置为暂停，防止暂停当前下载时误触发后续任务抢跑
    for (var i = 0; i < _tasks.length; i++) {
      final t = _tasks[i];
      if (t.status == DownloadStatus.queued && !_activeIds.contains(t.taskId)) {
        final next = t.copyWith(status: DownloadStatus.paused, errorMessage: null);
        _tasks[i] = next;
        await _onTaskUpdated?.call(next);
      }
    }
    _emitTasks();
    for (final task in List<DownloadTaskRecord>.from(_tasks)) {
      if (task.status == DownloadStatus.downloading ||
          task.status == DownloadStatus.queued) {
        await pause(task.taskId);
      }
    }
  }

  @override
  Future<void> resumeAll() async {
    final candidates = _tasks
        .where(
          (t) =>
              t.status == DownloadStatus.paused ||
              t.status == DownloadStatus.failed,
        )
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    for (final task in candidates) {
      await resume(task.taskId);
    }
  }

  @override
  Future<void> pauseGroup(String sourceId, String videoId) async {
    // 先暂停同剧未抢占线程的 queued 任务，再中止正在下载的任务
    for (var i = 0; i < _tasks.length; i++) {
      final t = _tasks[i];
      if (t.sourceId == sourceId &&
          t.videoId == videoId &&
          t.status == DownloadStatus.queued &&
          !_activeIds.contains(t.taskId)) {
        final next = t.copyWith(status: DownloadStatus.paused, errorMessage: null);
        _tasks[i] = next;
        await _onTaskUpdated?.call(next);
      }
    }
    _emitTasks();
    final activeOrQueued = _tasks
        .where(
          (t) =>
              t.sourceId == sourceId &&
              t.videoId == videoId &&
              (t.status == DownloadStatus.downloading ||
                  t.status == DownloadStatus.queued),
        )
        .toList();
    for (final task in activeOrQueued) {
      await pause(task.taskId);
    }
  }

  @override
  Future<void> resumeGroup(String sourceId, String videoId) async {
    final targets = _tasks
        .where(
          (t) =>
              t.sourceId == sourceId &&
              t.videoId == videoId &&
              (t.status == DownloadStatus.paused ||
                  t.status == DownloadStatus.failed),
        )
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (targets.isEmpty) return;

    final targetIds = targets.map((e) => e.taskId).toSet();
    final toPersist = <DownloadTaskRecord>[];
    for (var i = 0; i < _tasks.length; i++) {
      final t = _tasks[i];
      if (targetIds.contains(t.taskId)) {
        final next = t.copyWith(status: DownloadStatus.queued, errorMessage: null);
        _tasks[i] = next;
        toPersist.add(next);
      }
    }
    _emitTasks();
    if (_onTaskUpdated != null) {
      for (final record in toPersist) {
        await _onTaskUpdated(record);
      }
    }
    _scheduleNext();
  }

  @override
  Future<void> deleteGroup(
    String sourceId,
    String videoId, {
    bool deleteFiles = true,
  }) async {
    final targets = _tasks
        .where((t) => t.sourceId == sourceId && t.videoId == videoId)
        .toList();
    if (targets.isEmpty) return;

    final futures = <Future<void>>[];
    for (final task in targets) {
      final token = _activeCancelTokens.remove(task.taskId);
      if (token != null && !token.isCancelled) {
        token.cancel('整剧缓存任务已被删除');
      }
      final activeFuture = _activeFutures[task.taskId];
      if (activeFuture != null) {
        futures.add(activeFuture.catchError((_) {}));
      }
    }
    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }

    final targetIds = targets.map((e) => e.taskId).toSet();
    _activeIds.removeAll(targetIds);
    for (final id in targetIds) {
      _requestCache.remove(id);
    }
    _tasks.removeWhere((t) => targetIds.contains(t.taskId));
    _emitTasks();

    for (final task in targets) {
      if (_onTaskDeleted != null) {
        await _onTaskDeleted(task.taskId);
      }
      if (deleteFiles) {
        final taskDir = Directory(_taskDirPath(task.taskId));
        if (await taskDir.exists()) {
          try {
            await taskDir.delete(recursive: true);
          } on FileSystemException {
            // 忽略文件占用错误
          }
        }
      }
    }
    _scheduleNext();
  }

  @override
  List<DownloadTaskRecord> getTasksForMedia(String sourceId, String videoId) {
    return _tasks
        .where((t) => t.sourceId == sourceId && t.videoId == videoId)
        .toList(growable: false);
  }

  @override
  Future<StorageUsageInfo> getStorageUsage() async {
    var totalBytes = 0;
    if (await _rootDir.exists()) {
      await for (final entity in _rootDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          try {
            totalBytes += await entity.length();
          } on FileSystemException {
            // 忽略读取失败的临时文件
          }
        }
      }
    }

    final completedCount = _tasks
        .where((t) => t.status == DownloadStatus.completed)
        .length;
    return StorageUsageInfo(
      usedBytes: totalBytes,
      taskCount: _tasks.length,
      completedCount: completedCount,
    );
  }

  @override
  String? getCompletedLocalPath(
    String sourceId,
    String videoId, {
    String? episodeId,
  }) {
    if (episodeId != null && episodeId.isNotEmpty) {
      final expectedId = _buildTaskId(sourceId, videoId, episodeId);
      for (final task in _tasks) {
        final exactMatched = task.taskId == expectedId ||
            (task.sourceId == sourceId &&
                task.videoId == videoId &&
                task.episodeId == episodeId);
        if (exactMatched &&
            task.status == DownloadStatus.completed &&
            task.localPath != null &&
            File(task.localPath!).existsSync()) {
          return task.localPath;
        }
      }
      // 仅当该影片只有唯一单集已完成且无特定 episodeId（兼容早期无分集视频）时回退
      final mediaTasks = _tasks
          .where((t) => t.sourceId == sourceId && t.videoId == videoId)
          .toList();
      if (mediaTasks.length == 1) {
        final single = mediaTasks.first;
        if ((single.episodeId.isEmpty || single.episodeId == videoId) &&
            single.status == DownloadStatus.completed &&
            single.localPath != null &&
            File(single.localPath!).existsSync()) {
          return single.localPath;
        }
      }
      return null;
    }

    for (final task in _tasks) {
      if (task.sourceId == sourceId &&
          task.videoId == videoId &&
          task.status == DownloadStatus.completed &&
          task.localPath != null &&
          File(task.localPath!).existsSync()) {
        return task.localPath;
      }
    }
    return null;
  }

  @override
  void updateMaxConcurrent(int maxConcurrent) {
    _maxConcurrent = maxConcurrent.clamp(1, 8);
    _scheduleNext();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final token in _activeCancelTokens.values) {
      if (!token.isCancelled) {
        token.cancel('下载器已关闭');
      }
    }
    _activeCancelTokens.clear();
    _activeIds.clear();
    if (_ownsDio) {
      _dio.close(force: true);
    }
    await _streamController.close();
  }

  void _scheduleNext() {
    if (_disposed) return;
    while (_activeIds.length < _maxConcurrent) {
      DownloadTaskRecord? nextTask;
      for (final candidate in _tasks) {
        if (candidate.status != DownloadStatus.queued ||
            _activeIds.contains(candidate.taskId)) {
          continue;
        }
        // 按创建时间升序优先调度，确保整部剧集严格从第 1 集开始依次向后缓存
        if (nextTask == null ||
            candidate.createdAt.isBefore(nextTask.createdAt)) {
          nextTask = candidate;
        }
      }
      if (nextTask == null) break;

      _activeIds.add(nextTask.taskId);
      final future = _runTask(nextTask.taskId);
      _activeFutures[nextTask.taskId] = future;
      unawaited(future);
    }
  }

  Future<void> _runTask(String taskId) async {
    final cancelToken = CancelToken();
    _activeCancelTokens[taskId] = cancelToken;

    try {
      var current = _findTask(taskId);
      if (current == null || current.status == DownloadStatus.paused) {
        return;
      }

      final hadCachedRequest = _requestCache.containsKey(taskId);
      var request = _requestCache[taskId] ??
          DownloadRequest(
            sourceId: current.sourceId,
            videoId: current.videoId,
            episodeId: current.episodeId,
            title: current.title,
            episodeTitle: current.episodeTitle,
            coverUrl: current.coverUrl,
            stream: PlayableStream(
              url: current.sourceUrl,
              format: UrlTemplate.inferStreamFormat(current.sourceUrl),
            ),
          );

      final downloading = current.copyWith(
        status: DownloadStatus.downloading,
        errorMessage: null,
      );
      await _updateTask(downloading);
      current = downloading;

      // 延迟解析占位流（ysp-lazy://）或重启恢复丢失运行时请求头时，实时调用源引擎解析播放流
      final resolver = _onResolveStream;
      final isLazy = request.stream.url.isEmpty ||
          request.stream.url.startsWith(lazyStreamScheme);
      if ((isLazy || !hadCachedRequest) && resolver != null) {
        final freshStream = await resolver(current);
        if (cancelToken.isCancelled ||
            _findTask(taskId)?.status == DownloadStatus.paused) {
          return;
        }
        if (freshStream != null && freshStream.url.trim().isNotEmpty) {
          request = DownloadRequest(
            sourceId: current.sourceId,
            videoId: current.videoId,
            episodeId: current.episodeId,
            title: current.title,
            episodeTitle: current.episodeTitle,
            coverUrl: current.coverUrl,
            stream: freshStream,
          );
          _requestCache[taskId] = request;
          final refreshedRecord = current.copyWith(
            sourceUrl: freshStream.url,
            status: DownloadStatus.downloading,
            errorMessage: null,
          );
          await _updateTask(refreshedRecord);
          current = refreshedRecord;
        } else if (isLazy) {
          throw StateError('暂未解析到有效可下载流地址');
        }
      } else if (isLazy) {
        throw StateError('未配置流解析回调，无法解析延迟下载任务');
      }

      final taskDir = Directory(_taskDirPath(taskId));
      if (!await taskDir.exists()) {
        await taskDir.create(recursive: true);
      }

      Future<String> attemptDownload(PlayableStream activeStream) async {
        final isHls = activeStream.format == StreamFormat.hls ||
            activeStream.url.toLowerCase().contains('.m3u8');
        if (isHls) {
          return _downloadHlsStream(
            taskId,
            activeStream,
            taskDir,
            cancelToken,
          );
        }
        return _downloadMp4WithResume(
          taskId,
          activeStream,
          taskDir,
          cancelToken,
        );
      }

      String finalLocalPath;
      try {
        finalLocalPath = await attemptDownload(request.stream);
      } on _HttpStatusException catch (httpErr) {
        // 遇到 401/403/410 疑似临时鉴权签名过期，尝试重新解析最新流地址再重试一次
        final shouldRefresh = (httpErr.statusCode == 401 ||
                httpErr.statusCode == 403 ||
                httpErr.statusCode == 410) &&
            resolver != null &&
            !cancelToken.isCancelled;
        if (!shouldRefresh) rethrow;

        final latestForRefresh = _findTask(taskId) ?? current;
        final renewedStream = await resolver(latestForRefresh);
        if (cancelToken.isCancelled ||
            _findTask(taskId)?.status == DownloadStatus.paused) {
          return;
        }
        if (renewedStream == null || renewedStream.url.trim().isEmpty) {
          rethrow;
        }
        request = DownloadRequest(
          sourceId: latestForRefresh.sourceId,
          videoId: latestForRefresh.videoId,
          episodeId: latestForRefresh.episodeId,
          title: latestForRefresh.title,
          episodeTitle: latestForRefresh.episodeTitle,
          coverUrl: latestForRefresh.coverUrl,
          stream: renewedStream,
        );
        _requestCache[taskId] = request;
        await _updateTask(
          latestForRefresh.copyWith(sourceUrl: renewedStream.url),
        );
        finalLocalPath = await attemptDownload(renewedStream);
      }

      final latest = _findTask(taskId);
      if (latest == null || cancelToken.isCancelled) return;

      final completed = latest.copyWith(
        status: DownloadStatus.completed,
        localPath: finalLocalPath,
        progress: 1.0,
        errorMessage: null,
      );
      await _updateTask(completed);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || cancelToken.isCancelled) {
        // 已在 pause/delete 中妥善切换状态，不再覆盖为 failed
        return;
      }
      await _markFailed(taskId, '网络异常: ${e.message ?? e.type.name}');
    } on _TaskCancelledException {
      return;
    } on Object catch (e) {
      if (cancelToken.isCancelled) return;
      await _markFailed(taskId, e.toString());
    } finally {
      _activeCancelTokens.remove(taskId);
      _activeFutures.remove(taskId);
      _activeIds.remove(taskId);
      _scheduleNext();
    }
  }

  Future<String> _downloadMp4WithResume(
    String taskId,
    PlayableStream stream,
    Directory taskDir,
    CancelToken cancelToken,
  ) async {
    final partFile = File(p.join(taskDir.path, 'video.mp4.part'));
    final finalFile = File(p.join(taskDir.path, 'video.mp4'));
    if (await finalFile.exists() && await finalFile.length() > 0) {
      return finalFile.path;
    }

    var existingBytes = await partFile.exists() ? await partFile.length() : 0;
    final headers = <String, String>{
      'User-Agent': _defaultUserAgent,
      ...stream.headers,
      if (existingBytes > 0) 'Range': 'bytes=$existingBytes-',
    };

    var resp = await _dio.get<ResponseBody>(
      stream.url,
      cancelToken: cancelToken,
      options: Options(
        headers: headers,
        responseType: ResponseType.stream,
        validateStatus: (_) => true,
      ),
    );

    var status = resp.statusCode ?? 0;
    if (status == 416 && existingBytes > 0) {
      // 断点偏移超过总长度时从头重下
      if (await partFile.exists()) {
        await partFile.delete();
      }
      existingBytes = 0;
      headers.remove('Range');
      resp = await _dio.get<ResponseBody>(
        stream.url,
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
      status = resp.statusCode ?? 0;
    }

    if (status < 200 || status >= 300 || resp.data == null) {
      throw _HttpStatusException(status, '下载失败，HTTP 状态码: $status');
    }

    final isPartial = status == 206;
    if (!isPartial && existingBytes > 0) {
      existingBytes = 0;
    }

    var totalBytes = 0;
    if (isPartial) {
      final cr = resp.headers.value(HttpHeaders.contentRangeHeader) ?? '';
      final match = _contentRangeTotalPattern.firstMatch(cr);
      if (match != null) {
        totalBytes = int.tryParse(match.group(1) ?? '') ?? 0;
      }
    }
    if (totalBytes <= 0) {
      final cl = int.tryParse(
        resp.headers.value(HttpHeaders.contentLengthHeader) ?? '',
      );
      if (cl != null && cl > 0) {
        totalBytes = existingBytes + cl;
      }
    }

    var received = existingBytes;
    final sink = partFile.openWrite(
      mode: isPartial ? FileMode.append : FileMode.write,
    );
    var lastReportAt = DateTime.fromMillisecondsSinceEpoch(0);
    var flushedFirstChunk = false;

    try {
      await for (final chunk in resp.data!.stream) {
        if (cancelToken.isCancelled) {
          throw const _TaskCancelledException();
        }
        sink.add(chunk);
        received += chunk.length;

        final now = DateTime.now();
        if (!flushedFirstChunk ||
            now.difference(lastReportAt).inMilliseconds >= 100) {
          flushedFirstChunk = true;
          lastReportAt = now;
          await sink.flush();
          final current = _findTask(taskId);
          if (current != null) {
            final progress =
                totalBytes > 0 ? (received / totalBytes).clamp(0.0, 0.99) : 0.0;
            await _updateTask(
              current.copyWith(
                downloadedBytes: received,
                totalBytes: totalBytes,
                progress: progress,
              ),
              persist: false,
            );
          }
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (cancelToken.isCancelled) {
      throw const _TaskCancelledException();
    }

    // 若流配置了额外解密且尚未由本地反代网关解密，按需执行字节解密
    final alreadyDecryptedByProxy =
        stream.url.startsWith('http://127.0.0.1:') &&
        stream.url.contains('/proxy?token=');
    if (!alreadyDecryptedByProxy &&
        stream.decrypt != null &&
        stream.decrypt!.isEnabled) {
      final encryptedBytes = await partFile.readAsBytes();
      final decrypted = MediaDecryptor.decryptBytes(
        encryptedBytes,
        stream.decrypt,
      );
      await partFile.writeAsBytes(decrypted, flush: true);
    }

    await partFile.rename(finalFile.path);
    final current = _findTask(taskId);
    if (current != null) {
      final finalLen = await finalFile.length();
      await _updateTask(
        current.copyWith(
          downloadedBytes: finalLen,
          totalBytes: finalLen,
          progress: 1.0,
        ),
        persist: false,
      );
    }
    return finalFile.path;
  }

  Future<String> _downloadHlsStream(
    String taskId,
    PlayableStream stream,
    Directory taskDir,
    CancelToken cancelToken,
  ) async {
    final resolvedPlaylist = await _resolveMediaPlaylist(
      stream.url,
      headers: stream.headers,
      cancelToken: cancelToken,
      depth: 0,
    );

    final playlistUri = Uri.parse(resolvedPlaylist.url);
    final lines = const LineSplitter().convert(resolvedPlaylist.content);

    final keyUrlToLocal = <String, String>{};
    final mapUrlToLocal = <String, String>{};
    final segments = <_HlsSegment>[];

    var keyCounter = 0;
    var mapCounter = 0;
    var segCounter = 0;

    // 预扫描所有分片、密钥与初始化分片
    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('#EXT-X-KEY') && trimmed.contains('URI="')) {
        final rawUri = _uriAttrPattern.firstMatch(trimmed)?.group(1) ?? '';
        if (rawUri.isNotEmpty) {
          final absUrl = playlistUri.resolve(rawUri).toString();
          keyUrlToLocal.putIfAbsent(absUrl, () => 'key_${keyCounter++}.key');
        }
        continue;
      }
      if (trimmed.startsWith('#EXT-X-MAP') && trimmed.contains('URI="')) {
        final rawUri = _uriAttrPattern.firstMatch(trimmed)?.group(1) ?? '';
        if (rawUri.isNotEmpty) {
          final absUrl = playlistUri.resolve(rawUri).toString();
          mapUrlToLocal.putIfAbsent(absUrl, () => 'init_${mapCounter++}.mp4');
        }
        continue;
      }
      if (trimmed.startsWith('#')) continue;

      final absSegUrl = playlistUri.resolve(trimmed).toString();
      final localName = 'seg_${segCounter.toString().padLeft(5, '0')}.ts';
      segments.add(
        _HlsSegment(
          index: segCounter,
          remoteUrl: absSegUrl,
          localFileName: localName,
        ),
      );
      segCounter++;
    }

    if (segments.isEmpty) {
      throw StateError('M3U8 清单中未找到任何分片');
    }

    // 1. 下载密钥与 init 分片
    for (final entry in keyUrlToLocal.entries) {
      if (cancelToken.isCancelled) throw const _TaskCancelledException();
      final keyFile = File(p.join(taskDir.path, entry.value));
      if (!await keyFile.exists() || await keyFile.length() == 0) {
        final keyBytes = await _downloadBytesWithRetry(
          entry.key,
          headers: stream.headers,
          cancelToken: cancelToken,
        );
        await keyFile.writeAsBytes(keyBytes, flush: true);
      }
    }
    for (final entry in mapUrlToLocal.entries) {
      if (cancelToken.isCancelled) throw const _TaskCancelledException();
      final initFile = File(p.join(taskDir.path, entry.value));
      if (!await initFile.exists() || await initFile.length() == 0) {
        final initBytes = await _downloadBytesWithRetry(
          entry.key,
          headers: stream.headers,
          cancelToken: cancelToken,
        );
        await initFile.writeAsBytes(initBytes, flush: true);
      }
    }

    // 2. 统计已存在的完整分片以支持断点恢复
    var completedSegs = 0;
    var downloadedBytes = 0;
    final pendingSegments = <_HlsSegment>[];
    for (final seg in segments) {
      final segFile = File(p.join(taskDir.path, seg.localFileName));
      if (await segFile.exists() && await segFile.length() > 0) {
        completedSegs++;
        downloadedBytes += await segFile.length();
      } else {
        pendingSegments.add(seg);
      }
    }

    final initialRecord = _findTask(taskId);
    if (initialRecord != null) {
      await _updateTask(
        initialRecord.copyWith(
          totalSegments: segments.length,
          completedSegments: completedSegs,
          downloadedBytes: downloadedBytes,
          progress: (completedSegs / segments.length).clamp(0.0, 0.99),
        ),
        persist: false,
      );
    }

    // 3. 并发下载剩余 TS 分片，支持单分片重试
    var cursor = 0;
    Future<void> worker() async {
      while (true) {
        if (cancelToken.isCancelled) throw const _TaskCancelledException();
        if (cursor >= pendingSegments.length) return;
        final seg = pendingSegments[cursor++];

        var bytes = await _downloadBytesWithRetry(
          seg.remoteUrl,
          headers: stream.headers,
          cancelToken: cancelToken,
        );
        if (stream.decrypt != null && stream.decrypt!.isEnabled) {
          bytes = MediaDecryptor.decryptBytes(bytes, stream.decrypt);
        }

        final tmpFile = File(p.join(taskDir.path, '${seg.localFileName}.tmp'));
        final dstFile = File(p.join(taskDir.path, seg.localFileName));
        await tmpFile.writeAsBytes(bytes, flush: true);
        await tmpFile.rename(dstFile.path);

        completedSegs++;
        downloadedBytes += bytes.length;

        final cur = _findTask(taskId);
        if (cur != null) {
          await _updateTask(
            cur.copyWith(
              totalSegments: segments.length,
              completedSegments: completedSegs,
              downloadedBytes: downloadedBytes,
              progress: (completedSegs / segments.length).clamp(0.0, 0.99),
            ),
            persist: false,
          );
        }
      }
    }

    final workerCount = pendingSegments.length < _segmentConcurrent
        ? pendingSegments.length
        : _segmentConcurrent;
    if (workerCount > 0) {
      await Future.wait(List.generate(workerCount, (_) => worker()));
    }

    if (cancelToken.isCancelled) throw const _TaskCancelledException();

    // 4. 改写并写入全本地相对路径的 index.m3u8 供离线直接播放
    final rewritten = StringBuffer();
    var segWriteIdx = 0;
    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) {
        rewritten.writeln();
        continue;
      }
      if (trimmed.startsWith('#EXT-X-KEY') && trimmed.contains('URI="')) {
        final nextLine = rawLine.replaceAllMapped(_uriAttrPattern, (m) {
          final rawUri = m.group(1) ?? '';
          final absUrl = playlistUri.resolve(rawUri).toString();
          final localKey = keyUrlToLocal[absUrl] ?? rawUri;
          return 'URI="$localKey"';
        });
        rewritten.writeln(nextLine);
        continue;
      }
      if (trimmed.startsWith('#EXT-X-MAP') && trimmed.contains('URI="')) {
        final nextLine = rawLine.replaceAllMapped(_uriAttrPattern, (m) {
          final rawUri = m.group(1) ?? '';
          final absUrl = playlistUri.resolve(rawUri).toString();
          final localInit = mapUrlToLocal[absUrl] ?? rawUri;
          return 'URI="$localInit"';
        });
        rewritten.writeln(nextLine);
        continue;
      }
      if (trimmed.startsWith('#')) {
        rewritten.writeln(rawLine);
        continue;
      }

      rewritten.writeln(segments[segWriteIdx++].localFileName);
    }

    final localIndexFile = File(p.join(taskDir.path, 'index.m3u8'));
    await localIndexFile.writeAsString(rewritten.toString(), flush: true);

    final latest = _findTask(taskId);
    if (latest != null) {
      await _updateTask(
        latest.copyWith(
          totalSegments: segments.length,
          completedSegments: segments.length,
          downloadedBytes: downloadedBytes,
          totalBytes: downloadedBytes,
          progress: 1.0,
        ),
        persist: false,
      );
    }

    return localIndexFile.path;
  }

  Future<_ResolvedM3u8> _resolveMediaPlaylist(
    String playlistUrl, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
    required int depth,
  }) async {
    if (depth > 5) {
      throw StateError('M3U8 嵌套层级过深，中止解析');
    }

    final bytes = await _downloadBytesWithRetry(
      playlistUrl,
      headers: headers,
      cancelToken: cancelToken,
    );
    final text = utf8.decode(bytes, allowMalformed: true);
    if (!text.contains('#EXT-X-STREAM-INF')) {
      return _ResolvedM3u8(url: playlistUrl, content: text);
    }

    // 递归从 Master Playlist 挑选最高码率子流
    final lines = const LineSplitter().convert(text);
    final baseUri = Uri.parse(playlistUrl);
    String? bestUrl;
    var bestBandwidth = -1;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      final bwMatch = _bandwidthPattern.firstMatch(line);
      final bw = bwMatch != null ? (int.tryParse(bwMatch.group(1)!) ?? 0) : 0;

      for (var j = i + 1; j < lines.length; j++) {
        final nextLine = lines[j].trim();
        if (nextLine.isEmpty || nextLine.startsWith('#')) continue;
        if (bw >= bestBandwidth) {
          bestBandwidth = bw;
          bestUrl = baseUri.resolve(nextLine).toString();
        }
        break;
      }
    }

    if (bestUrl == null) {
      return _ResolvedM3u8(url: playlistUrl, content: text);
    }

    return _resolveMediaPlaylist(
      bestUrl,
      headers: headers,
      cancelToken: cancelToken,
      depth: depth + 1,
    );
  }

  Future<Uint8List> _downloadBytesWithRetry(
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
  }) async {
    Object? lastErr;
    for (var attempt = 0; attempt < _segmentMaxRetries; attempt++) {
      if (cancelToken.isCancelled) throw const _TaskCancelledException();
      try {
        final resp = await _dio.get<List<int>>(
          url,
          cancelToken: cancelToken,
          options: Options(
            headers: {'User-Agent': _defaultUserAgent, ...headers},
            responseType: ResponseType.bytes,
          ),
        );
        final status = resp.statusCode ?? 0;
        if (status >= 200 && status < 300 && resp.data != null) {
          return Uint8List.fromList(resp.data!);
        }
        if (status == 401 || status == 403 || status == 410) {
          throw _HttpStatusException(status, '下载资源鉴权失败 ($url): HTTP $status');
        }
        lastErr = StateError('HTTP 状态码 $status');
      } on _HttpStatusException {
        rethrow;
      } on DioException catch (e) {
        if (CancelToken.isCancel(e) || cancelToken.isCancelled) {
          throw const _TaskCancelledException();
        }
        lastErr = e;
      } on Object catch (e) {
        lastErr = e;
      }

      if (attempt + 1 < _segmentMaxRetries) {
        await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
      }
    }
    throw StateError('下载资源失败 ($url): $lastErr');
  }

  DownloadTaskRecord? _findTask(String taskId) {
    for (final t in _tasks) {
      if (t.taskId == taskId) return t;
    }
    return null;
  }

  Future<void> _markFailed(String taskId, String message) async {
    final current = _findTask(taskId);
    if (current == null) return;
    final failed = current.copyWith(
      status: DownloadStatus.failed,
      errorMessage: message,
    );
    await _updateTask(failed);
  }

  Future<void> _updateTask(
    DownloadTaskRecord next, {
    bool persist = true,
  }) async {
    final idx = _tasks.indexWhere((t) => t.taskId == next.taskId);
    if (idx < 0) return;
    _tasks[idx] = next;
    if (persist) {
      await _persistAndNotify(next);
    } else {
      _emitTasks();
    }
  }

  Future<void> _persistAndNotify(DownloadTaskRecord record) async {
    _emitTasks();
    if (_onTaskUpdated != null) {
      await _onTaskUpdated(record);
    }
  }

  void _emitTasks() {
    if (!_disposed && !_streamController.isClosed) {
      _streamController.add(currentTasks);
    }
  }

  String _taskDirPath(String taskId) {
    final safeName = taskId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return p.join(_rootDir.path, safeName);
  }

  static String _buildTaskId(String sourceId, String videoId, String episodeId) {
    return '${sourceId}_${videoId}_$episodeId';
  }
}

class _HlsSegment {
  const _HlsSegment({
    required this.index,
    required this.remoteUrl,
    required this.localFileName,
  });

  final int index;
  final String remoteUrl;
  final String localFileName;
}

class _ResolvedM3u8 {
  const _ResolvedM3u8({required this.url, required this.content});
  final String url;
  final String content;
}

class _TaskCancelledException implements Exception {
  const _TaskCancelledException();
}

class _HttpStatusException implements Exception {
  const _HttpStatusException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

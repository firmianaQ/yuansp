import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

/// 本地设备视频文件条目模型。
class DeviceVideoItem {
  const DeviceVideoItem({
    required this.id,
    required this.path,
    required this.title,
    required this.folderName,
    required this.sizeBytes,
    required this.durationMs,
    this.width = 0,
    this.height = 0,
    this.modifiedMs = 0,
    this.isUserAdded = false,
    this.thumbnailPath,
  });

  /// 唯一标识（MediaStore ID 或路径哈希）。
  final String id;

  /// 文件系统路径。
  final String path;

  /// 显示标题。
  final String title;

  /// 所在文件夹名称（用于顶部分组筛选）。
  final String folderName;

  /// 文件大小（字节）。
  final int sizeBytes;

  /// 时长（毫秒，未知时为 0）。
  final int durationMs;

  /// 视频宽度像素。
  final int width;

  /// 视频高度像素。
  final int height;

  /// 修改时间戳（毫秒）。
  final int modifiedMs;

  /// 是否为用户手动挑选添加。
  final bool isUserAdded;

  /// 本地缓存的视频首帧 JPEG 缩略图绝对路径（可选）。
  final String? thumbnailPath;

  /// 转换为统一播放器队列所需的 [MediaItem]。
  MediaItem toMediaItem() {
    final hasThumb =
        thumbnailPath != null && thumbnailPath!.trim().isNotEmpty;
    return MediaItem(
      id: id,
      sourceId: 'local.device',
      title: title,
      cover: MediaResource(url: hasThumb ? thumbnailPath!.trim() : path),
      subtitle: folderName,
      durationSec: durationMs > 0 ? (durationMs / 1000).round() : null,
      playStream: PlayableStream(url: path),
      isShortVideo: true,
    );
  }
}

/// 本地视频扫描结果。
class VideoScanResult {
  const VideoScanResult({
    required this.permissionDenied,
    required this.items,
  });

  /// 是否缺少媒体库读取权限。
  final bool permissionDenied;

  /// 发现的本地视频列表。
  final List<DeviceVideoItem> items;
}

/// 下载目录扫描命中的候选源配置文件。
class ScannedSourceFile {
  const ScannedSourceFile({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.modifiedMs,
    required this.kind,
    required this.isLikelyYspSource,
    this.detectedSourceId,
    this.detectedName,
    this.detectedVersion,
    this.detectedEngine,
    this.detectedDescription,
  });

  /// 本地绝对路径。
  final String path;

  /// 文件名。
  final String name;

  /// 文件字节大小。
  final int sizeBytes;

  /// 修改时间戳（毫秒）。
  final int modifiedMs;

  /// 文件扩展分类（ysp_json / json / js）。
  final String kind;

  /// 是否通过轻量特征预判为合法源配置文件。
  final bool isLikelyYspSource;

  /// 预识别到的源 ID。
  final String? detectedSourceId;

  /// 预识别到的源名称。
  final String? detectedName;

  /// 预识别到的源版本。
  final String? detectedVersion;

  /// 预识别到的引擎类型名称。
  final String? detectedEngine;

  /// 预识别到的源简介。
  final String? detectedDescription;
}

/// 下载目录扫描响应模型。
class DownloadScanResult {
  const DownloadScanResult({
    required this.directoryPath,
    required this.hasAllFilesAccess,
    required this.files,
  });

  /// 本次实际扫描的下载目录路径。
  final String directoryPath;

  /// 是否拥有完整的下载目录文件读取权限。
  final bool hasAllFilesAccess;

  /// 发现的候选源配置文件列表。
  final List<ScannedSourceFile> files;
}

/// 源脚本预解析结果。
class ParsedLocalSourceResult {
  const ParsedLocalSourceResult({
    required this.manifest,
    required this.rawContent,
    required this.validation,
    required this.sha256,
  });

  /// 解析后的标准化源清单。
  final SourceManifest manifest;

  /// 原始文本或规范化后的源码内容。
  final String rawContent;

  /// 协议校验结果。
  final ValidationResult validation;

  /// 内容 SHA-256 摘要。
  final String sha256;
}

/// 设备本地视频扫描与系统下载目录源配置文件读取服务（纯离线实现）。
class DeviceStorageService {
  static const MethodChannel _channel = MethodChannel(
    'io.github.yuansp/device_storage',
  );

  static const String _manualVideosPrefsKey = 'yuansp_manual_local_videos_v1';
  static const String _scanDirsPrefsKey = 'yuansp_local_video_scan_dirs_v1';
  static const int _maxSourceInspectBytes = 2 * 1024 * 1024;

  static const Set<String> _videoExtensions = {
    '.mp4',
    '.mkv',
    '.mov',
    '.avi',
    '.webm',
    '.flv',
    '.m4v',
    '.ts',
    '.m3u8',
    '.wmv',
    '.rmvb',
    '.mpg',
    '.mpeg',
    '.3gp',
    '.m2ts',
    '.vob',
    '.f4v',
  };

  String _canonicalPathKey(String rawPath) {
    final normalized = p.normalize(rawPath.trim());
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// 申请系统本地视频读取权限（Android 运行时权限）。
  Future<bool> requestVideoPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final granted = await _channel.invokeMethod<bool>('requestVideoPermission');
      return granted ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return true;
    }
  }

  /// 扫描设备本地视频（Android 走 MediaStore，其他平台扫描标准视频/下载目录），并与用户手动添加列表合并。
  Future<VideoScanResult> scanDeviceVideos() async {
    if (kIsWeb) {
      return const VideoScanResult(permissionDenied: false, items: []);
    }

    var permissionDenied = false;
    final found = <DeviceVideoItem>[];
    final seenPaths = <String>{};

    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'scanLocalVideos',
        );
        if (raw != null) {
          permissionDenied = raw['permissionDenied'] == true;
          final rawItems = raw['items'];
          if (rawItems is List) {
            for (final item in rawItems) {
              if (item is! Map) continue;
              final path = item['path']?.toString() ?? '';
              if (path.isEmpty || !seenPaths.add(_canonicalPathKey(path))) {
                continue;
              }
              found.add(
                DeviceVideoItem(
                  id: item['id']?.toString() ?? _pathHash(path),
                  path: path,
                  title: item['title']?.toString() ?? p.basename(path),
                  folderName: item['folderName']?.toString() ?? '本地视频',
                  sizeBytes: (item['sizeBytes'] as num?)?.toInt() ?? 0,
                  durationMs: (item['durationMs'] as num?)?.toInt() ?? 0,
                  width: (item['width'] as num?)?.toInt() ?? 0,
                  height: (item['height'] as num?)?.toInt() ?? 0,
                  modifiedMs: (item['modifiedMs'] as num?)?.toInt() ?? 0,
                  thumbnailPath: item['thumbnailPath']?.toString(),
                ),
              );
            }
          }
        }
      } on MissingPluginException {
        // 测试或未挂载宿主通道环境下安全降级为空
      } on PlatformException {
        // 通道异常时仍保留手动添加的本地条目
      }
    } else {
      await _scanNonAndroidVideoDirs(found, seenPaths);
    }

    // 扫描用户自定义的本地视频目录（支持全平台、深层子目录递归）
    final customDirs = await getCustomScanDirectories();
    for (final dirPath in customDirs) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      await _walkVideoDir(dir, found, seenPaths, depth: 0, maxDepth: 6);
    }

    // 合并用户手动选取并保存的本地视频文件路径，并补齐首帧缩略图与媒体元信息
    final manualPaths = await _readManualVideoPaths();
    final pendingManual = <String>[];
    for (final path in manualPaths) {
      if (!seenPaths.add(_canonicalPathKey(path))) continue;
      if (await File(path).exists()) {
        pendingManual.add(path);
      }
    }

    final manualMeta = <String, Map<String, dynamic>>{};
    if (Platform.isAndroid && pendingManual.isNotEmpty) {
      try {
        final rawList = await _channel.invokeListMethod<dynamic>(
          'extractVideoMeta',
          {'paths': pendingManual},
        );
        if (rawList != null) {
          for (final entry in rawList) {
            if (entry is Map) {
              final mPath = entry['path']?.toString() ?? '';
              if (mPath.isNotEmpty) {
                manualMeta[mPath] = Map<String, dynamic>.from(entry);
              }
            }
          }
        }
      } on MissingPluginException {
        // 测试环境下跳过原生元信息提取
      } on PlatformException {
        // 原生提取异常时保留文件列表显示
      }
    }

    for (final path in pendingManual) {
      final file = File(path);
      try {
        final stat = await file.stat();
        final meta = manualMeta[path];
        found.add(
          DeviceVideoItem(
            id: _pathHash(path),
            path: path,
            title: p.basename(path),
            folderName: '手动添加',
            sizeBytes: stat.size,
            durationMs: (meta?['durationMs'] as num?)?.toInt() ?? 0,
            width: (meta?['width'] as num?)?.toInt() ?? 0,
            height: (meta?['height'] as num?)?.toInt() ?? 0,
            modifiedMs: stat.modified.millisecondsSinceEpoch,
            isUserAdded: true,
            thumbnailPath: meta?['thumbnailPath']?.toString(),
          ),
        );
      } catch (_) {}
    }

    found.sort((a, b) => b.modifiedMs.compareTo(a.modifiedMs));
    return VideoScanResult(permissionDenied: permissionDenied, items: found);
  }

  /// 记录用户手动挑选的本地视频文件路径。
  Future<int> addManualVideoFiles(List<String> paths) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList(_manualVideosPrefsKey) ?? <String>[];
    final merged = <String>{...existing};
    var added = 0;
    for (final raw in paths) {
      final path = raw.trim();
      if (path.isEmpty) continue;
      if (merged.add(path)) {
        added++;
      }
    }
    await prefs.setStringList(_manualVideosPrefsKey, merged.toList());
    return added;
  }

  /// 移除用户手动添加列表中的指定路径。
  Future<void> removeManualVideoFile(String path) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList(_manualVideosPrefsKey) ?? <String>[];
    existing.removeWhere((p) => p == path);
    await prefs.setStringList(_manualVideosPrefsKey, existing);
  }

  /// 读取用户自定义的本地视频扫描目录列表。
  Future<List<String>> getCustomScanDirectories() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_scanDirsPrefsKey) ?? const <String>[];
  }

  /// 添加自定义本地视频扫描目录（返回 true 表示新增成功，false 表示已存在或无效）。
  Future<bool> addCustomScanDirectory(String rawPath) async {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return false;
    final normalized = p.normalize(trimmed);
    final key = _canonicalPathKey(normalized);
    final prefs = await SharedPreferences.getInstance();
    final existing = List<String>.from(
      prefs.getStringList(_scanDirsPrefsKey) ?? const <String>[],
    );
    if (existing.any((e) => _canonicalPathKey(e) == key)) {
      return false;
    }
    existing.add(normalized);
    await prefs.setStringList(_scanDirsPrefsKey, existing);
    return true;
  }

  /// 移除指定的自定义本地视频扫描目录。
  Future<void> removeCustomScanDirectory(String dirPath) async {
    final key = _canonicalPathKey(dirPath);
    final prefs = await SharedPreferences.getInstance();
    final existing = List<String>.from(
      prefs.getStringList(_scanDirsPrefsKey) ?? const <String>[],
    );
    existing.removeWhere((e) => _canonicalPathKey(e) == key);
    await prefs.setStringList(_scanDirsPrefsKey, existing);
  }

  /// 获取当前平台默认自动扫描的系统视频目录列表（仅返回实际存在的目录）。
  Future<List<String>> getDefaultScanDirectories() async {
    if (kIsWeb || Platform.isAndroid) return const <String>[];
    final candidates = <String>[];
    final seen = <String>{};
    void addDir(String path) {
      final norm = p.normalize(path);
      if (norm.isNotEmpty && seen.add(_canonicalPathKey(norm))) {
        candidates.add(norm);
      }
    }

    if (Platform.isIOS) {
      try {
        final docs = await getApplicationDocumentsDirectory();
        addDir(docs.path);
        addDir(p.join(docs.path, 'Downloads'));
      } catch (_) {}
    } else {
      final home = Platform.environment['HOME'] ??
          Platform.environment['USERPROFILE'] ??
          '';
      if (home.isNotEmpty) {
        addDir(p.join(home, 'Movies'));
        addDir(p.join(home, 'Videos'));
        addDir(p.join(home, 'Downloads'));
      }
      try {
        final dl = await getDownloadsDirectory();
        if (dl != null) addDir(dl.path);
      } catch (_) {}
    }

    final existing = <String>[];
    for (final dirPath in candidates) {
      if (await Directory(dirPath).exists()) {
        existing.add(dirPath);
      }
    }
    return existing;
  }

  /// 仅扫描系统“下载（Download）”目录下的源配置文件（.ysp.json / .json / .js）。
  Future<DownloadScanResult> scanDownloadDirectorySources() async {
    if (kIsWeb) {
      return const DownloadScanResult(
        directoryPath: '',
        hasAllFilesAccess: false,
        files: [],
      );
    }

    String directoryPath = '';
    var hasAllFilesAccess = true;
    final rawEntries = <Map<String, dynamic>>[];

    if (Platform.isAndroid) {
      try {
        final res = await _channel.invokeMapMethod<String, dynamic>(
          'scanDownloadSources',
        );
        if (res != null) {
          directoryPath = res['directoryPath']?.toString() ?? '';
          hasAllFilesAccess = res['hasAllFilesAccess'] == true;
          final rawFiles = res['files'];
          if (rawFiles is List) {
            for (final item in rawFiles) {
              if (item is Map) {
                rawEntries.add(item.map((k, v) => MapEntry(k.toString(), v)));
              }
            }
          }
        }
      } on MissingPluginException {
        directoryPath = '/storage/emulated/0/Download';
      }
    } else {
      final dir = await _resolveNonAndroidDownloadDir();
      if (dir != null) {
        directoryPath = dir.path;
        if (await dir.exists()) {
          await _collectDownloadDirEntries(dir, rawEntries, depth: 0);
        }
      }
    }

    final scanned = <ScannedSourceFile>[];
    for (final entry in rawEntries) {
      final path = entry['path']?.toString() ?? '';
      final name = entry['name']?.toString() ?? p.basename(path);
      final sizeBytes = (entry['sizeBytes'] as num?)?.toInt() ?? 0;
      final modifiedMs = (entry['modifiedMs'] as num?)?.toInt() ?? 0;
      final kind = entry['kind']?.toString() ?? _inferKind(name);
      if (path.isEmpty) continue;

      final inspected = await _inspectCandidateFile(
        path: path,
        name: name,
        sizeBytes: sizeBytes,
        modifiedMs: modifiedMs,
        kind: kind,
      );
      if (inspected != null) {
        scanned.add(inspected);
      }
    }

    // 将明确识别出为 YSP 源的文件排在前面，并按修改时间倒序排列
    scanned.sort((a, b) {
      if (a.isLikelyYspSource != b.isLikelyYspSource) {
        return a.isLikelyYspSource ? -1 : 1;
      }
      return b.modifiedMs.compareTo(a.modifiedMs);
    });

    return DownloadScanResult(
      directoryPath: directoryPath,
      hasAllFilesAccess: hasAllFilesAccess,
      files: scanned,
    );
  }

  /// 打开系统“所有文件访问权限”设置页（Android 11+ 读取下载目录中第三方文件所需）。
  Future<bool> openAllFilesAccessSettings() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>(
            'openAllFilesAccessSettings',
          )) ??
          false;
    } on Object {
      return false;
    }
  }

  /// 读取并解析本地源配置文件（同时兼容 YSP-v2 JSON 清单与独立 JS 源脚本）。
  Future<ParsedLocalSourceResult> parseLocalSourceFile(
    String filePath, {
    String? overrideContent,
  }) async {
    final text = overrideContent ?? await File(filePath).readAsString();
    final trimmed = text.trim();
    final sha = ManifestValidator.computeSha256Text(text);

    if (trimmed.startsWith('{')) {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) {
        throw const FormatException('JSON 顶层结构必须为对象');
      }
      final map = decoded.map((k, v) => MapEntry(k.toString(), v));
      final manifest = SourceManifest.fromJson(map);
      final validation = ManifestValidator.validateSource(manifest);
      return ParsedLocalSourceResult(
        manifest: manifest,
        rawContent: const JsonEncoder.withIndent('  ').convert(map),
        validation: validation,
        sha256: sha,
      );
    }

    // 独立 .js 脚本文件兼容解析：支持 Legacy v1 与 YSP-v2 纯 JS 单文件
    final manifest = _buildManifestFromJsScript(
      filePath: filePath,
      scriptText: text,
    );
    final validation = ManifestValidator.validateSource(manifest);
    return ParsedLocalSourceResult(
      manifest: manifest,
      rawContent: text,
      validation: validation,
      sha256: sha,
    );
  }

  Future<ScannedSourceFile?> _inspectCandidateFile({
    required String path,
    required String name,
    required int sizeBytes,
    required int modifiedMs,
    required String kind,
  }) async {
    if (sizeBytes > _maxSourceInspectBytes) {
      return ScannedSourceFile(
        path: path,
        name: name,
        sizeBytes: sizeBytes,
        modifiedMs: modifiedMs,
        kind: kind,
        isLikelyYspSource: kind == 'ysp_json',
      );
    }

    try {
      final content = await File(path).readAsString();
      final trimmed = content.trim();
      if (trimmed.isEmpty) return null;

      if (trimmed.startsWith('{')) {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final map = decoded.map((k, v) => MapEntry(k.toString(), v));
          final hasYspMarkers = map.containsKey('engineType') ||
              map.containsKey('schemaVersion') ||
              (map.containsKey('id') && map.containsKey('name') &&
                  (map.containsKey('scriptCode') ||
                      map.containsKey('catalog') ||
                      map.containsKey('cms') ||
                      map.containsKey('rules')));
          if (!hasYspMarkers && kind != 'ysp_json') {
            return null;
          }
          final manifest = SourceManifest.fromJson(map);
          return ScannedSourceFile(
            path: path,
            name: name,
            sizeBytes: sizeBytes,
            modifiedMs: modifiedMs,
            kind: kind,
            isLikelyYspSource: true,
            detectedSourceId: manifest.id,
            detectedName: manifest.name,
            detectedVersion: manifest.version,
            detectedEngine: manifest.engineType.name,
            detectedDescription: manifest.description,
          );
        }
      }

      if (kind == 'js') {
        final hasV2 = content.contains('getHomeTabs') ||
            content.contains('getSectionPage') ||
            content.contains('resolvePlayUrl');
        final hasLegacy = content.contains('getConfigInfo') ||
            content.contains('getCommonList') ||
            content.contains('initModel');
        if (!hasV2 && !hasLegacy) {
          return null;
        }
        final manifest = _buildManifestFromJsScript(
          filePath: path,
          scriptText: content,
        );
        return ScannedSourceFile(
          path: path,
          name: name,
          sizeBytes: sizeBytes,
          modifiedMs: modifiedMs,
          kind: kind,
          isLikelyYspSource: true,
          detectedSourceId: manifest.id,
          detectedName: manifest.name,
          detectedVersion: manifest.version,
          detectedEngine: manifest.engineType.name,
          detectedDescription: manifest.description,
        );
      }
    } catch (_) {
      if (kind == 'ysp_json') {
        return ScannedSourceFile(
          path: path,
          name: name,
          sizeBytes: sizeBytes,
          modifiedMs: modifiedMs,
          kind: kind,
          isLikelyYspSource: true,
        );
      }
    }
    return null;
  }

  SourceManifest _buildManifestFromJsScript({
    required String filePath,
    required String scriptText,
  }) {
    final baseName = p.basenameWithoutExtension(filePath);
    final hasLegacy = (scriptText.contains('getConfigInfo') ||
            scriptText.contains('getCommonList')) &&
        !scriptText.contains('getSectionPage');

    final midMatch = RegExp(
      r'''(?:mid|id)\s*[:=]\s*["']([^"']+)["']''',
    ).firstMatch(scriptText);
    final nameMatch = RegExp(
      r'''(?:moduleName|name)\s*[:=]\s*["']([^"']+)["']''',
    ).firstMatch(scriptText);
    final verMatch = RegExp(
      r'''version\s*[:=]\s*["'](\d+\.\d+\.\d+)["']''',
    ).firstMatch(scriptText);
    final infoMatch = RegExp(
      r'''(?:shortInfo|info|description)\s*[:=]\s*["']([^"']+)["']''',
    ).firstMatch(scriptText);

    final rawSlug = (midMatch?.group(1) ?? baseName)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safeId = rawSlug.length >= 3 ? rawSlug : 'local_$rawSlug';

    return SourceManifest(
      id: safeId,
      name: nameMatch?.group(1) ?? baseName,
      version: verMatch?.group(1) ?? '1.0.0',
      description: infoMatch?.group(1) ?? '',
      engineType: hasLegacy ? SourceEngineType.legacyJsV1 : SourceEngineType.js,
      scriptCode: scriptText,
      capabilities: [
        SourceCapability.home,
        SourceCapability.play,
        SourceCapability.shortFeed,
        if (scriptText.contains('search')) SourceCapability.search,
      ],
    );
  }

  Future<void> _scanNonAndroidVideoDirs(
    List<DeviceVideoItem> out,
    Set<String> seenPaths,
  ) async {
    final dirs = await getDefaultScanDirectories();
    for (final dirPath in dirs) {
      await _walkVideoDir(
        Directory(dirPath),
        out,
        seenPaths,
        depth: 0,
        maxDepth: 4,
      );
    }
  }

  Future<void> _walkVideoDir(
    Directory dir,
    List<DeviceVideoItem> out,
    Set<String> seenPaths, {
    required int depth,
    int maxDepth = 4,
  }) async {
    if (depth > maxDepth) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        final base = p.basename(entity.path);
        if (base.startsWith('.')) continue;
        if (entity is Directory) {
          await _walkVideoDir(
            entity,
            out,
            seenPaths,
            depth: depth + 1,
            maxDepth: maxDepth,
          );
          continue;
        }
        if (entity is! File) continue;
        final ext = p.extension(entity.path).toLowerCase();
        if (!_videoExtensions.contains(ext)) continue;
        if (!seenPaths.add(_canonicalPathKey(entity.path))) continue;
        try {
          final stat = await entity.stat();
          final folderName = p.basename(dir.path);
          out.add(
            DeviceVideoItem(
              id: _pathHash(entity.path),
              path: entity.path,
              title: p.basename(entity.path),
              folderName: folderName.isNotEmpty ? folderName : dir.path,
              sizeBytes: stat.size,
              durationMs: 0,
              modifiedMs: stat.modified.millisecondsSinceEpoch,
            ),
          );
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<Directory?> _resolveNonAndroidDownloadDir() async {
    if (Platform.isIOS) {
      try {
        final docs = await getApplicationDocumentsDirectory();
        final sub = Directory(p.join(docs.path, 'Downloads'));
        if (await sub.exists()) return sub;
        return docs;
      } catch (_) {
        return null;
      }
    }
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) return dl;
    } catch (_) {}
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
    if (home.isEmpty) return null;
    return Directory(p.join(home, 'Downloads'));
  }

  Future<void> _collectDownloadDirEntries(
    Directory dir,
    List<Map<String, dynamic>> out, {
    required int depth,
  }) async {
    try {
      await for (final entity in dir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        if (entity is Directory) {
          if (depth < 1) {
            await _collectDownloadDirEntries(entity, out, depth: depth + 1);
          }
          continue;
        }
        if (entity is! File) continue;
        final lower = name.toLowerCase();
        if (!lower.endsWith('.ysp.json') &&
            !lower.endsWith('.json') &&
            !lower.endsWith('.js')) {
          continue;
        }
        try {
          final stat = await entity.stat();
          if (stat.size <= 0 || stat.size > 5 * 1024 * 1024) continue;
          out.add({
            'path': entity.path,
            'name': name,
            'sizeBytes': stat.size,
            'modifiedMs': stat.modified.millisecondsSinceEpoch,
            'kind': _inferKind(name),
          });
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<List<String>> _readManualVideoPaths() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(_manualVideosPrefsKey) ?? const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }

  String _inferKind(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.ysp.json')) return 'ysp_json';
    if (lower.endsWith('.json')) return 'json';
    return 'js';
  }

  String _pathHash(String path) {
    return sha256.convert(utf8.encode(path)).toString().substring(0, 16);
  }
}

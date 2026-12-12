import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../database/app_database.dart';
import '../settings/app_settings.dart';

/// 备份恢复导入模式。
enum BackupRestoreMode {
  /// 合并模式：保留本地已有条目，仅新增或更新冲突主键数据。
  merge,

  /// 覆盖模式：先清空现有仓库、源、收藏与观看历史，再全量还原备份内容。
  overwrite,
}

/// 标准化、版本化的 `.ysp-backup.json` 备份快照模型。
class BackupSnapshot {
  const BackupSnapshot({
    this.format = currentFormat,
    this.schemaVersion = currentSchemaVersion,
    required this.exportedAt,
    this.appVersion = '2.0.0',
    this.settings,
    this.repos = const [],
    this.sources = const [],
    this.favorites = const [],
    this.histories = const [],
  });

  /// 标准备份格式标识。
  static const String currentFormat = 'ysp-backup';

  /// 当前备份数据结构版本号。
  static const int currentSchemaVersion = 1;

  /// 文件格式标识。
  final String format;

  /// 备份结构版本。
  final int schemaVersion;

  /// 导出时间（UTC ISO8601）。
  final DateTime exportedAt;

  /// 导出时客户端版本号。
  final String appVersion;

  /// 全局偏好设置。
  final AppSettings? settings;

  /// 已订阅仓库列表。
  final List<SubscribedRepo> repos;

  /// 已安装视频源列表。
  final List<InstalledSource> sources;

  /// 收藏书架列表。
  final List<Favorite> favorites;

  /// 观看历史与断点记录列表。
  final List<WatchHistory> histories;

  /// 序列化为标准 JSON 字典。
  Map<String, dynamic> toJson() {
    return {
      'format': format,
      'schemaVersion': schemaVersion,
      'exportedAt': exportedAt.toUtc().toIso8601String(),
      'appVersion': appVersion,
      if (settings != null)
        'settings': (Map<String, dynamic>.from(settings!.toJson())
          ..remove('githubToken')),
      'repos': repos.map(_repoToJson).toList(growable: false),
      'sources': sources.map(_sourceToJson).toList(growable: false),
      'favorites': favorites.map(_favoriteToJson).toList(growable: false),
      'histories': histories.map(_historyToJson).toList(growable: false),
    };
  }

  /// 从反序列化 JSON 解析备份快照。
  factory BackupSnapshot.fromJson(Map<String, dynamic> json) {
    final format = JsonHelpers.asString(json['format']);
    if (format != currentFormat) {
      throw YspException(
        YspErrorCode.schemaInvalid,
        '备份文件格式标识无效: ${format.isEmpty ? '空' : format}',
      );
    }

    final schemaVersion = JsonHelpers.asInt(json['schemaVersion']);
    if (schemaVersion <= 0 || schemaVersion > currentSchemaVersion) {
      throw YspException(
        YspErrorCode.schemaInvalid,
        '不支持的备份结构版本: $schemaVersion（当前最高支持 $currentSchemaVersion）',
      );
    }

    final exportedAtRaw = JsonHelpers.asString(json['exportedAt']);
    final exportedAt =
        DateTime.tryParse(exportedAtRaw) ?? DateTime.fromMillisecondsSinceEpoch(0);

    final settingsRaw = json['settings'];
    final settings = settingsRaw is Map
        ? AppSettings.fromJson(JsonHelpers.asMap(settingsRaw))
        : null;

    final repos = _parseList(json['repos'], _repoFromJson);
    final sources = _parseList(json['sources'], _sourceFromJson);
    final favorites = _parseList(json['favorites'], _favoriteFromJson);
    final histories = _parseList(json['histories'], _historyFromJson);

    return BackupSnapshot(
      format: format,
      schemaVersion: schemaVersion,
      exportedAt: exportedAt,
      appVersion: JsonHelpers.asString(json['appVersion'], fallback: '2.0.0'),
      settings: settings,
      repos: repos,
      sources: sources,
      favorites: favorites,
      histories: histories,
    );
  }

  static List<T> _parseList<T>(
    Object? raw,
    T Function(Map<String, dynamic>) mapper,
  ) {
    if (raw is! List) return const [];
    final out = <T>[];
    for (final item in raw) {
      if (item is Map) {
        out.add(mapper(JsonHelpers.asMap(item)));
      }
    }
    return out;
  }

  static Map<String, dynamic> _repoToJson(SubscribedRepo repo) {
    return {
      'url': repo.url,
      'repoId': repo.repoId,
      'name': repo.name,
      'description': repo.description,
      'mirrorsJson': repo.mirrorsJson,
      'sourceCount': repo.sourceCount,
      'enabled': repo.enabled,
      'lastSyncedAt': repo.lastSyncedAt.toUtc().toIso8601String(),
    };
  }

  static SubscribedRepo _repoFromJson(Map<String, dynamic> json) {
    return SubscribedRepo(
      url: JsonHelpers.asString(json['url']),
      repoId: JsonHelpers.asString(json['repoId']),
      name: JsonHelpers.asString(json['name']),
      description: JsonHelpers.asString(json['description']),
      mirrorsJson: JsonHelpers.asString(json['mirrorsJson'], fallback: '[]'),
      sourceCount: JsonHelpers.asInt(json['sourceCount']),
      enabled: JsonHelpers.asBool(json['enabled'], fallback: true),
      lastSyncedAt: _parseDateTime(json['lastSyncedAt']),
    );
  }

  static Map<String, dynamic> _sourceToJson(InstalledSource source) {
    return {
      'id': source.id,
      'name': source.name,
      'version': source.version,
      'engineType': source.engineType,
      'manifestJson': source.manifestJson,
      if (source.repoUrl != null) 'repoUrl': source.repoUrl,
      if (source.sha256 != null) 'sha256': source.sha256,
      'enabled': source.enabled,
      'isHidden': source.isHidden,
      'sortOrder': source.sortOrder,
      'installedAt': source.installedAt.toUtc().toIso8601String(),
      'updatedAt': source.updatedAt.toUtc().toIso8601String(),
    };
  }

  static InstalledSource _sourceFromJson(Map<String, dynamic> json) {
    return InstalledSource(
      id: JsonHelpers.asString(json['id']),
      name: JsonHelpers.asString(json['name']),
      version: JsonHelpers.asString(json['version'], fallback: '1.0.0'),
      engineType: JsonHelpers.asString(
        json['engineType'],
        fallback: 'catalog',
      ),
      manifestJson: JsonHelpers.asString(json['manifestJson'], fallback: '{}'),
      repoUrl: JsonHelpers.asNullableString(json['repoUrl']),
      sha256: JsonHelpers.asNullableString(json['sha256']),
      enabled: JsonHelpers.asBool(json['enabled'], fallback: true),
      isHidden: JsonHelpers.asBool(json['isHidden']),
      sortOrder: JsonHelpers.asInt(json['sortOrder']),
      installedAt: _parseDateTime(json['installedAt']),
      updatedAt: _parseDateTime(json['updatedAt']),
    );
  }

  static Map<String, dynamic> _favoriteToJson(Favorite fav) {
    return {
      'id': fav.id,
      'sourceId': fav.sourceId,
      'videoId': fav.videoId,
      'title': fav.title,
      if (fav.coverUrl != null) 'coverUrl': fav.coverUrl,
      if (fav.subtitle != null) 'subtitle': fav.subtitle,
      if (fav.score != null) 'score': fav.score,
      'isShortVideo': fav.isShortVideo,
      'pinned': fav.pinned,
      'extraJson': fav.extraJson,
      'createdAt': fav.createdAt.toUtc().toIso8601String(),
    };
  }

  static Favorite _favoriteFromJson(Map<String, dynamic> json) {
    return Favorite(
      id: JsonHelpers.asString(json['id']),
      sourceId: JsonHelpers.asString(json['sourceId']),
      videoId: JsonHelpers.asString(json['videoId']),
      title: JsonHelpers.asString(json['title']),
      coverUrl: JsonHelpers.asNullableString(json['coverUrl']),
      subtitle: JsonHelpers.asNullableString(json['subtitle']),
      score: JsonHelpers.asNullableString(json['score']),
      isShortVideo: JsonHelpers.asBool(json['isShortVideo']),
      pinned: JsonHelpers.asBool(json['pinned']),
      extraJson: JsonHelpers.asString(json['extraJson'], fallback: '{}'),
      createdAt: _parseDateTime(json['createdAt']),
    );
  }

  static Map<String, dynamic> _historyToJson(WatchHistory hist) {
    return {
      'id': hist.id,
      'sourceId': hist.sourceId,
      'videoId': hist.videoId,
      'title': hist.title,
      if (hist.coverUrl != null) 'coverUrl': hist.coverUrl,
      'episodeId': hist.episodeId,
      'episodeTitle': hist.episodeTitle,
      'routeIndex': hist.routeIndex,
      'positionMs': hist.positionMs,
      'durationMs': hist.durationMs,
      'isShortVideo': hist.isShortVideo,
      'extraJson': hist.extraJson,
      'updatedAt': hist.updatedAt.toUtc().toIso8601String(),
    };
  }

  static WatchHistory _historyFromJson(Map<String, dynamic> json) {
    return WatchHistory(
      id: JsonHelpers.asString(json['id']),
      sourceId: JsonHelpers.asString(json['sourceId']),
      videoId: JsonHelpers.asString(json['videoId']),
      title: JsonHelpers.asString(json['title']),
      coverUrl: JsonHelpers.asNullableString(json['coverUrl']),
      episodeId: JsonHelpers.asString(json['episodeId']),
      episodeTitle: JsonHelpers.asString(json['episodeTitle']),
      routeIndex: JsonHelpers.asInt(json['routeIndex']),
      positionMs: JsonHelpers.asInt(json['positionMs']),
      durationMs: JsonHelpers.asInt(json['durationMs']),
      isShortVideo: JsonHelpers.asBool(json['isShortVideo']),
      extraJson: JsonHelpers.asString(json['extraJson'], fallback: '{}'),
      updatedAt: _parseDateTime(json['updatedAt']),
    );
  }

  static DateTime _parseDateTime(Object? raw) {
    if (raw is int) {
      return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim()) ?? DateTime.now().toUtc();
    }
    return DateTime.now().toUtc();
  }
}

/// 备份恢复操作汇总统计结果。
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.reposCount,
    required this.sourcesCount,
    required this.favoritesCount,
    required this.historiesCount,
    required this.settingsRestored,
  });

  /// 恢复的订阅仓库数。
  final int reposCount;

  /// 恢复的已安装源数。
  final int sourcesCount;

  /// 恢复的收藏数。
  final int favoritesCount;

  /// 恢复的观看历史数。
  final int historiesCount;

  /// 是否同步恢复了偏好设置。
  final bool settingsRestored;
}

/// 猿视频全量配置与本地数据导入/导出服务（`.ysp-backup.json`）。
class BackupRestoreService {
  const BackupRestoreService({
    required this.database,
    this.settingsNotifier,
    this.readSettings,
    this.writeSettings,
    this.appVersion = '2.0.0',
  });

  final AppDatabase database;
  final AppSettingsNotifier? settingsNotifier;
  final AppSettings? Function()? readSettings;
  final Future<void> Function(AppSettings settings)? writeSettings;
  final String appVersion;

  /// 将快照编码为 `.ysp-backup.json` 文本（纯函数，可用于离线校验与测试）。
  static String encodeSnapshot(
    BackupSnapshot snapshot, {
    bool pretty = true,
  }) {
    final jsonMap = snapshot.toJson();
    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(jsonMap);
    }
    return jsonEncode(jsonMap);
  }

  /// 解析并校验 `.ysp-backup.json` 文本内容。
  static BackupSnapshot parseBackupJson(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const YspException(
        YspErrorCode.schemaInvalid,
        '备份文件内容为空',
      );
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException catch (e) {
      throw YspException(
        YspErrorCode.schemaInvalid,
        '备份文件不是有效的 JSON 格式: ${e.message}',
        cause: e,
      );
    }
    if (decoded is! Map) {
      throw const YspException(
        YspErrorCode.schemaInvalid,
        '备份文件根节点必须是 JSON 对象',
      );
    }
    return BackupSnapshot.fromJson(JsonHelpers.asMap(decoded));
  }

  /// 从本地数据库与偏好设置采集全量数据并生成 [BackupSnapshot]。
  Future<BackupSnapshot> createSnapshot({AppSettings? settings}) async {
    final repos = await (database.select(
      database.subscribedRepos,
    )..orderBy([(t) => OrderingTerm.desc(t.lastSyncedAt)]))
        .get();
    final sources = await database.getAllInstalledSources();
    final favorites = await (database.select(
      database.favorites,
    )..orderBy([
          (t) => OrderingTerm.desc(t.pinned),
          (t) => OrderingTerm.desc(t.createdAt),
        ]))
        .get();
    final histories = await (database.select(
      database.watchHistories,
    )..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .get();

    final effectiveSettings = settings ?? readSettings?.call();

    return BackupSnapshot(
      exportedAt: DateTime.now().toUtc(),
      appVersion: appVersion,
      settings: effectiveSettings,
      repos: repos,
      sources: sources,
      favorites: favorites,
      histories: histories,
    );
  }

  /// 导出全量备份为格式化 JSON 字符串。
  Future<String> exportToJsonString({
    AppSettings? settings,
    bool pretty = true,
  }) async {
    final snapshot = await createSnapshot(settings: settings);
    return encodeSnapshot(snapshot, pretty: pretty);
  }

  /// 导出全量备份并写入指定文件。
  Future<File> exportToFile(
    File targetFile, {
    AppSettings? settings,
    bool pretty = true,
  }) async {
    final content = await exportToJsonString(
      settings: settings,
      pretty: pretty,
    );
    if (!await targetFile.parent.exists()) {
      await targetFile.parent.create(recursive: true);
    }
    return targetFile.writeAsString(content, flush: true);
  }

  /// 从备份文件读取并恢复本地数据。
  Future<BackupRestoreResult> restoreFromFile(
    File sourceFile, {
    BackupRestoreMode mode = BackupRestoreMode.merge,
    Future<void> Function(AppSettings settings)? onApplySettings,
  }) async {
    final raw = await sourceFile.readAsString();
    return restoreFromJsonString(
      raw,
      mode: mode,
      onApplySettings: onApplySettings,
    );
  }

  /// 从 `.ysp-backup.json` 文本解析并恢复本地数据。
  Future<BackupRestoreResult> restoreFromJsonString(
    String rawJson, {
    BackupRestoreMode mode = BackupRestoreMode.merge,
    Future<void> Function(AppSettings settings)? onApplySettings,
  }) async {
    final snapshot = parseBackupJson(rawJson);
    return restoreSnapshot(
      snapshot,
      mode: mode,
      onApplySettings: onApplySettings,
    );
  }

  /// 将已解析的 [BackupSnapshot] 原子写入本地数据库并按需还原偏好设置。
  Future<BackupRestoreResult> restoreSnapshot(
    BackupSnapshot snapshot, {
    BackupRestoreMode mode = BackupRestoreMode.merge,
    Future<void> Function(AppSettings settings)? onApplySettings,
  }) async {
    await database.transaction(() async {
      if (mode == BackupRestoreMode.overwrite) {
        await database.delete(database.subscribedRepos).go();
        await database.delete(database.installedSources).go();
        await database.delete(database.favorites).go();
        await database.delete(database.watchHistories).go();
      }

      for (final repo in snapshot.repos) {
        if (repo.url.trim().isEmpty) continue;
        await database.upsertSubscribedRepo(repo.toCompanion(false));
      }

      for (final source in snapshot.sources) {
        if (source.id.trim().isEmpty) continue;
        await database.upsertInstalledSource(source.toCompanion(false));
      }

      for (final fav in snapshot.favorites) {
        if (fav.id.trim().isEmpty) continue;
        await database.into(database.favorites).insertOnConflictUpdate(
              fav.toCompanion(false),
            );
      }

      for (final hist in snapshot.histories) {
        if (hist.id.trim().isEmpty) continue;
        await database.upsertWatchHistory(hist.toCompanion(false));
      }
    });

    var settingsRestored = false;
    if (snapshot.settings != null) {
      if (onApplySettings != null) {
        await onApplySettings(snapshot.settings!);
        settingsRestored = true;
      } else if (writeSettings != null) {
        await writeSettings!(snapshot.settings!);
        settingsRestored = true;
      } else if (settingsNotifier != null) {
        await settingsNotifier!.updateSettings(
          (current) => snapshot.settings!.copyWith(
            githubToken: snapshot.settings!.githubToken.isNotEmpty
                ? snapshot.settings!.githubToken
                : current.githubToken,
          ),
        );
        settingsRestored = true;
      }
    }

    return BackupRestoreResult(
      reposCount: snapshot.repos.length,
      sourcesCount: snapshot.sources.length,
      favoritesCount: snapshot.favorites.length,
      historiesCount: snapshot.histories.length,
      settingsRestored: settingsRestored,
    );
  }
}

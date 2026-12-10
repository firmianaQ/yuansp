import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import 'package:yuansp_app/core/backup/backup_restore_service.dart';
import 'package:yuansp_app/core/database/app_database.dart';
import 'package:yuansp_app/core/settings/app_settings.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('BackupRestoreService 备份导出与恢复测试', () {
    test('支持全量无损导出为 .ysp-backup.json，并支持合并与覆盖双模式恢复', () async {
      final sourceDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(sourceDb.close);

      final now = DateTime.utc(2026, 12, 6, 12, 0, 0);

      // 1. 写入原始订阅仓库、已安装源、收藏与观看历史
      await sourceDb.upsertSubscribedRepo(
        SubscribedReposCompanion(
          url: const Value('https://raw.githubusercontent.com/org/repo/main/index.json'),
          repoId: const Value('org.repo'),
          name: const Value('开源示例仓库'),
          description: const Value('包含 CC0 视频源'),
          mirrorsJson: const Value('["https://mirror.ghproxy.com/"]'),
          sourceCount: const Value(2),
          enabled: const Value(true),
          lastSyncedAt: Value(now),
        ),
      );

      await sourceDb.upsertInstalledSource(
        InstalledSourcesCompanion(
          id: const Value('demo.blender'),
          name: const Value('Blender 开源电影'),
          version: const Value('2.0.0'),
          engineType: const Value('catalog'),
          manifestJson: const Value('{"id":"demo.blender","name":"Blender"}'),
          repoUrl: const Value('https://raw.githubusercontent.com/org/repo/main/index.json'),
          sha256: const Value('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),
          enabled: const Value(true),
          isHidden: const Value(false),
          sortOrder: const Value(1),
          installedAt: Value(now),
          updatedAt: Value(now),
        ),
      );

      await sourceDb.toggleFavorite(
        FavoritesCompanion(
          id: const Value('demo.blender::sintel'),
          sourceId: const Value('demo.blender'),
          videoId: const Value('sintel'),
          title: const Value('Sintel 4K'),
          coverUrl: const Value('https://cdn.example/sintel.jpg'),
          subtitle: const Value('开源奇幻短片'),
          score: const Value('9.5'),
          isShortVideo: const Value(false),
          pinned: const Value(true),
          extraJson: const Value('{"id":"sintel"}'),
          createdAt: Value(now),
        ),
      );

      await sourceDb.upsertWatchHistory(
        WatchHistoriesCompanion(
          id: const Value('demo.blender::sintel'),
          sourceId: const Value('demo.blender'),
          videoId: const Value('sintel'),
          title: const Value('Sintel 4K'),
          coverUrl: const Value('https://cdn.example/sintel.jpg'),
          episodeId: const Value('ep_1'),
          episodeTitle: const Value('正片'),
          routeIndex: const Value(0),
          positionMs: const Value(125000),
          durationMs: const Value(888000),
          isShortVideo: const Value(false),
          extraJson: const Value('{"id":"sintel"}'),
          updatedAt: Value(now),
        ),
      );

      const originalSettings = AppSettings(
        themeMode: ThemeMode.dark,
        longPressSpeed: 3.5,
        swipeSeekSensitivitySec: 180,
        enablePortraitSwipeSeek: false,
        maxConcurrentDownloads: 6,
        githubMirrorPrefix: 'https://ghfast.top/',
        githubReleaseRepo: 'org/yuansp',
      );

      final exporter = BackupRestoreService(
        database: sourceDb,
        readSettings: () => originalSettings,
      );

      final backupJson = await exporter.exportToJsonString();
      expect(backupJson, contains('"format": "ysp-backup"'));
      expect(backupJson, contains('"schemaVersion": 1'));

      // 2. 在带有已有不同数据的目标库中测试合并（merge）恢复
      final targetDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(targetDb.close);

      await targetDb.upsertInstalledSource(
        InstalledSourcesCompanion(
          id: const Value('existing.local'),
          name: const Value('本地已存在源'),
          version: const Value('1.0.0'),
          engineType: const Value('catalog'),
          manifestJson: const Value('{}'),
          enabled: const Value(true),
          isHidden: const Value(false),
          sortOrder: const Value(0),
          installedAt: Value(now),
          updatedAt: Value(now),
        ),
      );

      AppSettings? restoredSettings;
      final restorer = BackupRestoreService(
        database: targetDb,
        writeSettings: (s) async => restoredSettings = s,
      );

      final mergeResult = await restorer.restoreFromJsonString(
        backupJson,
        mode: BackupRestoreMode.merge,
      );
      expect(mergeResult.reposCount, equals(1));
      expect(mergeResult.sourcesCount, equals(1));
      expect(mergeResult.favoritesCount, equals(1));
      expect(mergeResult.historiesCount, equals(1));
      expect(mergeResult.settingsRestored, isTrue);

      // 合并模式应同时保留原本地源与备份源
      final sourcesAfterMerge = await targetDb.getAllInstalledSources();
      expect(
        sourcesAfterMerge.map((s) => s.id),
        containsAll(['existing.local', 'demo.blender']),
      );

      // 校验观看进度与收藏无损
      final restoredHistory =
          await targetDb.getWatchHistory('demo.blender', 'sintel');
      expect(restoredHistory, isNotNull);
      expect(restoredHistory!.positionMs, equals(125000));
      expect(restoredHistory.durationMs, equals(888000));

      final restoredFavs = await targetDb.watchFavoritesStream().first;
      expect(restoredFavs.first.pinned, isTrue);
      expect(restoredFavs.first.score, equals('9.5'));

      expect(restoredSettings?.themeMode, equals(ThemeMode.dark));
      expect(restoredSettings?.maxConcurrentDownloads, equals(6));
      expect(restoredSettings?.githubMirrorPrefix, equals('https://ghfast.top/'));

      // 3. 测试覆盖（overwrite）模式清空非备份数据
      final overwriteResult = await restorer.restoreFromJsonString(
        backupJson,
        mode: BackupRestoreMode.overwrite,
      );
      expect(overwriteResult.sourcesCount, equals(1));
      final sourcesAfterOverwrite = await targetDb.getAllInstalledSources();
      expect(sourcesAfterOverwrite, hasLength(1));
      expect(sourcesAfterOverwrite.first.id, equals('demo.blender'));
    });

    test('非法格式或不支持版本的备份 JSON 抛出结构化 schemaInvalid 异常', () {
      expect(
        () => BackupRestoreService.parseBackupJson('{"format":"unknown"}'),
        throwsA(
          isA<YspException>().having(
            (e) => e.code,
            'code',
            YspErrorCode.schemaInvalid,
          ),
        ),
      );
      expect(
        () => BackupRestoreService.parseBackupJson(
          '{"format":"ysp-backup","schemaVersion":99}',
        ),
        throwsA(
          isA<YspException>().having(
            (e) => e.code,
            'code',
            YspErrorCode.schemaInvalid,
          ),
        ),
      );
    });
  });
}

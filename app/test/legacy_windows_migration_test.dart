import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yuansp_app/core/storage/legacy_windows_migration.dart';

void main() {
  group('migrateWindowsLegacyPreferences', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('kinox_migration_test_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('copies legacy YuanSP shared_preferences.json when target is missing',
        () async {
      final sep = Platform.pathSeparator;
      final legacyDir =
          Directory('${tempRoot.path}${sep}io.github.yuansp${sep}yuansp_app');
      await legacyDir.create(recursive: true);
      final legacyFile =
          File('${legacyDir.path}${sep}shared_preferences.json');
      await legacyFile.writeAsString('{"flutter.yuansp_app_settings_v2":"ok"}');

      final migrated = await migrateWindowsLegacyPreferences(
        isWindowsOverride: true,
        appDataRootOverride: tempRoot.path,
      );

      expect(migrated, isTrue);
      final targetFile = File(
        '${tempRoot.path}${sep}KINOX${sep}KINOX${sep}shared_preferences.json',
      );
      expect(await targetFile.exists(), isTrue);
      expect(
        await targetFile.readAsString(),
        '{"flutter.yuansp_app_settings_v2":"ok"}',
      );
    });

    test('does not overwrite existing KINOX shared_preferences.json', () async {
      final sep = Platform.pathSeparator;
      final legacyDir =
          Directory('${tempRoot.path}${sep}io.github.yuansp${sep}yuansp_app');
      await legacyDir.create(recursive: true);
      await File('${legacyDir.path}${sep}shared_preferences.json')
          .writeAsString('{"old":true}');

      final targetDir = Directory('${tempRoot.path}${sep}KINOX${sep}KINOX');
      await targetDir.create(recursive: true);
      final targetFile =
          File('${targetDir.path}${sep}shared_preferences.json');
      await targetFile.writeAsString('{"new":true}');

      final migrated = await migrateWindowsLegacyPreferences(
        isWindowsOverride: true,
        appDataRootOverride: tempRoot.path,
      );

      expect(migrated, isFalse);
      expect(await targetFile.readAsString(), '{"new":true}');
    });

    test('skips migration on non-Windows platforms', () async {
      final migrated = await migrateWindowsLegacyPreferences(
        isWindowsOverride: false,
        appDataRootOverride: tempRoot.path,
      );
      expect(migrated, isFalse);
    });
  });
}

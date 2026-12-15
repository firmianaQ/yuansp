import 'dart:io';

/// Windows 端从旧品牌目录（`io.github.yuansp\yuansp_app`）向新目录（`KINOX\KINOX`）
/// 自动迁移 `shared_preferences.json` 的首启兼容助手。
///
/// Drift SQLite 数据库位于用户 `Documents` 目录，不受 `Runner.rc` 的 `CompanyName` /
/// `ProductName` 变更影响；而 `shared_preferences_windows` 存储在
/// `%APPDATA%\<CompanyName>\<ProductName>\shared_preferences.json`。
/// 本函数仅在目标文件尚不存在时执行一次性复制，绝不覆盖用户在新版本中的配置。
Future<bool> migrateWindowsLegacyPreferences({
  bool? isWindowsOverride,
  String? appDataRootOverride,
}) async {
  final isWindows = isWindowsOverride ?? Platform.isWindows;
  if (!isWindows) return false;

  try {
    final appDataRoot = appDataRootOverride ?? Platform.environment['APPDATA'];
    if (appDataRoot == null || appDataRoot.trim().isEmpty) {
      return false;
    }

    final sep = Platform.pathSeparator;
    final targetDir = Directory('$appDataRoot${sep}KINOX${sep}KINOX');
    final targetFile = File('${targetDir.path}${sep}shared_preferences.json');
    if (await targetFile.exists()) {
      return false;
    }

    final legacyCandidates = <String>[
      '$appDataRoot${sep}io.github.yuansp${sep}yuansp_app${sep}shared_preferences.json',
      '$appDataRoot${sep}KINOX Open Source${sep}KINOX${sep}shared_preferences.json',
    ];

    for (final candidatePath in legacyCandidates) {
      final legacyFile = File(candidatePath);
      if (!await legacyFile.exists()) continue;
      final length = await legacyFile.length();
      if (length <= 0) continue;

      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      await legacyFile.copy(targetFile.path);
      return true;
    }
  } catch (_) {
    // 迁移失败不应阻塞应用启动
  }
  return false;
}

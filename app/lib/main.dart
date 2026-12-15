import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

import 'app/app.dart';
import 'core/database/app_database.dart';
import 'core/providers/app_providers.dart';
import 'core/settings/app_settings.dart';
import 'core/storage/legacy_windows_migration.dart';
import 'core/window/desktop_window_service.dart';

/// KINOX（影曜）应用主入口：完成媒体内核、桌面窗口、本地代理网关与持久化存储初始化。
///
/// 应用启动后默认保持纯净的本地视频播放器状态，不预装或请求任何线上远端视频源。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Windows 端从旧版 YuanSP 目录无感迁移偏好设置与窗口状态（必须在首次读取 SharedPreferences 前执行）
  await migrateWindowsLegacyPreferences();

  // 初始化 libmpv 媒体播放内核
  try {
    MediaKit.ensureInitialized();
  } catch (_) {
    // 若在受限测试环境下缺少原生库，播放器控制器内部会优雅降级
  }

  // 桌面端（macOS / Windows / Linux）初始化原生窗口服务与窗口几何记忆
  final windowService = DesktopWindowService();
  await windowService.initialize();

  // 初始化应用持久目录与本地媒体代理服务（用于加密流透明解密、防盗链反代及局域网/DLNA 共享）
  final runtimeDirs = await _prepareRuntimeDirs();
  final allowLanProxy = await _readInitialAllowLanProxy();
  final proxyServer = LocalMediaProxyServerImpl(
    rootDir: runtimeDirs.proxyCacheDir,
  );
  try {
    await proxyServer.start(preferredPort: 8801, allowLan: allowLanProxy);
  } catch (_) {
    // 代理绑定失败时降级直连
  }

  // 初始化 Drift 本地数据库并恢复历史离线下载任务
  final database = AppDatabase();
  List<DownloadTaskRecord> initialDownloads = const [];
  try {
    final records = await database.getAllDownloadRecords();
    initialDownloads = records.map(downloadRecordToTask).toList();
  } catch (_) {
    // 忽略首次建库或损坏记录读取异常
  }

  runApp(
    ProviderScope(
      overrides: [
        desktopWindowServiceProvider.overrideWithValue(windowService),
        appRuntimeDirsProvider.overrideWithValue(runtimeDirs),
        appDatabaseProvider.overrideWithValue(database),
        mediaProxyProvider.overrideWithValue(proxyServer),
        initialDownloadTasksProvider.overrideWithValue(initialDownloads),
      ],
      child: const YuanspApp(),
    ),
  );
}

Future<AppRuntimeDirs> _prepareRuntimeDirs() async {
  Directory baseDir;
  try {
    baseDir = await getApplicationSupportDirectory();
  } catch (_) {
    baseDir = Directory('${Directory.systemTemp.path}/yuansp_261206');
  }
  final proxyDir = Directory('${baseDir.path}/proxy_cache');
  final downloadDir = Directory('${baseDir.path}/downloads');
  if (!await proxyDir.exists()) {
    await proxyDir.create(recursive: true);
  }
  if (!await downloadDir.exists()) {
    await downloadDir.create(recursive: true);
  }
  return AppRuntimeDirs(
    proxyCacheDir: proxyDir,
    downloadDir: downloadDir,
  );
}

Future<bool> _readInitialAllowLanProxy() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('yuansp_app_settings_v2');
    if (raw == null || raw.isEmpty) return true;
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      return AppSettings.fromJson(decoded).allowLanProxy;
    }
  } catch (_) {}
  return true;
}

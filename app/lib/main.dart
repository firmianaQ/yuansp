import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/legacy.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

import 'app/app.dart';
import 'core/database/app_database.dart';
import 'core/providers/app_providers.dart';

/// 猿视频应用主入口：完成媒体内核、桌面窗口、本地代理网关与持久化存储初始化。
///
/// 应用启动后默认保持纯净的本地视频播放器状态，不预装或请求任何线上远端视频源。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 初始化 libmpv 媒体播放内核
  try {
    MediaKit.ensureInitialized();
  } catch (_) {
    // 若在受限测试环境下缺少原生库，播放器控制器内部会优雅降级
  }

  // 桌面端（macOS / Windows / Linux）初始化窗口属性
  if (!kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
    try {
      // ignore: deprecated_member_use
      await windowManager.ensureInitialized();
      // ignore: deprecated_member_use
      const windowOptions = WindowOptions(
        size: Size(1180, 760),
        minimumSize: Size(800, 560),
        center: true,
        title: '猿视频 · YuanSP',
      );
      // ignore: deprecated_member_use
      await windowManager.waitUntilReadyToShow(windowOptions, () async {
        // ignore: deprecated_member_use
        await windowManager.show();
        // ignore: deprecated_member_use
        await windowManager.focus();
      });
    } catch (_) {
      // 忽略桌面窗口插件在特定环境中的异常
    }
  }

  // 初始化应用持久目录与本地媒体代理服务（用于加密封面与自定义流媒体本地透明解密）
  final runtimeDirs = await _prepareRuntimeDirs();
  final proxyServer = LocalMediaProxyServerImpl(
    rootDir: runtimeDirs.proxyCacheDir,
  );
  try {
    await proxyServer.start(preferredPort: 8801);
  } catch (_) {
    // 代理绑定失败时降级直连
  }

  // 初始化 Drift 本地数据库并恢复历史离线下载任务
  final database = AppDatabase();
  List<DownloadTaskRecord> initialDownloads = const [];
  try {
    final records = await database.getAllDownloadRecords();
    initialDownloads = records.map(downloadRecordToTask).toList();
  } catch (_) {}

  runApp(
    ProviderScope(
      overrides: [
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

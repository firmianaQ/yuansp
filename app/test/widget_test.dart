import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

import 'package:yuansp_app/app/app.dart';
import 'package:yuansp_app/core/database/app_database.dart';
import 'package:yuansp_app/core/downloads/download_models.dart';
import 'package:yuansp_app/core/network/ysp_network_image.dart';
import 'package:yuansp_app/core/providers/app_providers.dart';
import 'package:yuansp_app/core/storage/device_storage_service.dart';
import 'package:yuansp_app/features/toolbox/presentation/toolbox_page.dart';
import 'package:yuansp_app/shared/widgets/episode_flow_chips.dart';
import 'package:yuansp_app/shared/widgets/media_cover_image.dart';

/// 用于 Widget 测试的隔离本地存储服务桩实现（避免触碰宿主机文件系统）。
class _MockDeviceStorageService extends DeviceStorageService {
  @override
  Future<VideoScanResult> scanDeviceVideos() async {
    return const VideoScanResult(
      permissionDenied: false,
      items: [
        DeviceVideoItem(
          id: 'vid_1',
          path: '/storage/emulated/0/Movies/sample_clip.mp4',
          title: 'sample_clip.mp4',
          folderName: 'Movies',
          sizeBytes: 4200000,
          durationMs: 32000,
          width: 1080,
          height: 1920,
          modifiedMs: 1733500000000,
        ),
      ],
    );
  }

  @override
  Future<DownloadScanResult> scanDownloadDirectorySources() async {
    return const DownloadScanResult(
      directoryPath: '/storage/emulated/0/Download',
      hasAllFilesAccess: true,
      files: [],
    );
  }
}

void main() {
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('YuanspApp v3.0 极简无底栏与正规视频源中心测试', () {
    Widget buildTestHost({
      required AppDatabase db,
      required Size viewportSize,
      required Directory tempRoot,
    }) {
      return MediaQuery(
        data: MediaQueryData(size: viewportSize),
        child: ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appRuntimeDirsProvider.overrideWithValue(
              AppRuntimeDirs(
                proxyCacheDir: tempRoot,
                downloadDir: tempRoot,
              ),
            ),
            jsRuntimeBridgeProvider.overrideWithValue(NoopJsRuntimeBridge()),
            deviceStorageServiceProvider.overrideWithValue(
              _MockDeviceStorageService(),
            ),
          ],
          child: const YuanspApp(),
        ),
      );
    }

    Future<void> cleanupTreeAndDb(
      WidgetTester tester,
      AppDatabase db,
      Directory tempRoot,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() async {
        await db.close();
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });
    }

    testWidgets('首页菜单合并为视频源，支持正规协议列表、设置精简排版与运行日志高对比度显示', (
      tester,
    ) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = Directory.systemTemp.createTempSync('ysp_wt_phone_');

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildTestHost(
          db: db,
          viewportSize: const Size(390, 844),
          tempRoot: tempRoot,
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      // 验证无底部与侧边导航栏
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);

      // 验证顶部标题、来源切换胶囊（含「添加」）与本地视频
      expect(find.text('猿视频'), findsOneWidget);
      expect(find.text('本地'), findsOneWidget);
      expect(find.text('添加'), findsOneWidget);
      expect(find.text('导入'), findsNothing);
      expect(find.text('sample_clip'), findsOneWidget);

      // 1. 点击右上角「更多菜单」，确认已合并为「视频源」，无直白导入词
      await tester.tap(find.byTooltip('更多菜单'));
      await tester.pumpAndSettle();
      expect(find.text('视频源'), findsOneWidget);
      expect(find.text('扫描下载目录导入源'), findsNothing);
      expect(find.text('从本地文件选择导入源'), findsNothing);
      expect(find.text('管理解析源'), findsNothing);
      expect(find.text('下载管理'), findsOneWidget);
      expect(find.text('观看历史'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);

      // 2. 进入「设置」页验证新精简文案、切换深色主题及进入「运行日志」
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('默认铺满画面'), findsOneWidget);
      expect(find.text('自动连播下一集'), findsOneWidget);
      expect(find.text('长按快进倍速'), findsOneWidget);
      expect(find.text('运行日志'), findsOneWidget);
      expect(find.text('源运行调试日志'), findsNothing);

      await tester.tap(find.text('运行日志'));
      await tester.pumpAndSettle();
      expect(find.text('运行日志'), findsOneWidget);
      expect(find.text('全部来源'), findsOneWidget);
      expect(find.text('全部 (0)'), findsOneWidget);
      expect(find.text('源调试日志台'), findsNothing);
      expect(find.text('全部源'), findsNothing);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.themeMode, equals(ThemeMode.dark));

      // 返回首页后点击顶部「添加」进入正规多协议「视频源」中心
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();

      expect(find.text('视频源'), findsOneWidget);
      expect(find.text('WebDAV'), findsOneWidget);
      expect(find.text('SMB / NAS'), findsOneWidget);
      expect(find.text('FTP / FTPS'), findsOneWidget);
      expect(find.text('Emby'), findsOneWidget);
      expect(find.text('Jellyfin'), findsOneWidget);
      expect(find.text('Plex'), findsOneWidget);
      expect(find.text('M3U 播放列表'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('JS 脚本'), findsOneWidget);
      expect(find.text('JSON 解析'), findsOneWidget);

      // 点开「JSON 解析」调起扫描面板，核验无直白路径和 YSP 块
      await tester.tap(find.text('JSON 解析'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫描视频源'));
      await tester.pumpAndSettle();
      expect(find.text('扫描视频源'), findsOneWidget);
      expect(find.textContaining('/storage/emulated'), findsNothing);

      await cleanupTreeAndDb(tester, db, tempRoot);
    });

    testWidgets('平板宽屏同样保持无底部/侧边导航的极简顶部切换设计', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = Directory.systemTemp.createTempSync('ysp_wt_tablet_');

      await tester.binding.setSurfaceSize(const Size(1024, 768));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildTestHost(
          db: db,
          viewportSize: const Size(1024, 768),
          tempRoot: tempRoot,
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('猿视频'), findsOneWidget);
      expect(find.text('sample_clip'), findsOneWidget);

      await cleanupTreeAndDb(tester, db, tempRoot);
    });

    test('MediaCoverImage.encodeResource 与 decodeFlexible 支持普通地址及加密配置双向编解码', () {
      const plainUrl = 'https://cdn.example.com/poster.jpg';
      final encodedPlain = MediaCoverImage.encodeResource(
        const MediaResource(url: plainUrl),
      );
      expect(encodedPlain, equals(plainUrl));
      expect(MediaCoverImage.decodeFlexible(encodedPlain)?.url, equals(plainUrl));

      const localPath = '/storage/emulated/0/Movies/cover.jpg';
      expect(
        MediaCoverImage.decodeFlexible(localPath)?.url,
        equals(localPath),
      );

      const encryptedCover = MediaResource(
        url: 'https://cdn.example.com/secret.img',
        headers: {'Referer': 'https://origin.example/'},
        decrypt: MediaDecryptSpec(
          algorithm: MediaDecryptAlgorithm.aesCbc,
          key: 'f5d965df75336270',
          iv: '97b60394abc2fbe1',
          headerMagicCheck: true,
        ),
      );
      final encodedJson = MediaCoverImage.encodeResource(encryptedCover);
      expect(encodedJson, isNotNull);
      expect(encodedJson!.startsWith('{'), isTrue);

      final decoded = MediaCoverImage.decodeFlexible(encodedJson);
      expect(decoded, isNotNull);
      expect(decoded!.url, equals(encryptedCover.url));
      expect(decoded.headers['Referer'], equals('https://origin.example/'));
      expect(decoded.decrypt?.algorithm, equals(MediaDecryptAlgorithm.aesCbc));
      expect(decoded.decrypt?.key, equals('f5d965df75336270'));
      expect(decoded.decrypt?.iv, equals('97b60394abc2fbe1'));
    });

    testWidgets('YspDecryptedImageProvider 可在后台 Isolate 正常解密 AES-128-CBC 图片', (
      tester,
    ) async {
      final tempDir = Directory.systemTemp.createTempSync('ysp_img_dec_');
      try {
        // 最小合法 1x1 像素透明 PNG 明文字节
        final plainPng = Uint8List.fromList(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
          ),
        );
        const spec = MediaDecryptSpec(
          algorithm: MediaDecryptAlgorithm.aesCbc,
          key: 'f5d965df75336270',
          iv: '97b60394abc2fbe1',
          headerMagicCheck: true,
        );
        final encrypted = MediaDecryptor.encryptBytes(plainPng, spec);
        final cipherFile = File('${tempDir.path}/encrypted_cover.jpg')
          ..writeAsBytesSync(encrypted, flush: true);

        final provider = YspDecryptedImageProvider(
          MediaResource(url: cipherFile.path, decrypt: spec),
          diskCacheDir: Directory('${tempDir.path}/cache'),
        );

        final image = await tester.runAsync(() async {
          final completer = Completer<ui.Image>();
          final stream = provider.resolve(ImageConfiguration.empty);
          late final ImageStreamListener listener;
          listener = ImageStreamListener(
            (info, _) {
              stream.removeListener(listener);
              completer.complete(info.image);
            },
            onError: (err, st) {
              stream.removeListener(listener);
              completer.completeError(err, st);
            },
          );
          stream.addListener(listener);
          return completer.future;
        });

        expect(image, isNotNull);
        expect(image!.width, equals(1));
        expect(image.height, equals(1));
        image.dispose();
      } finally {
        await tester.runAsync(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
      }
    });

    test('download_models 智能识别剧集序号并正确按剧集聚合与计算进度', () {
      expect(extractEpisodeOrder('第2集', 'ep2'), equals(2));
      expect(extractEpisodeOrder('第10集 结局篇', 'ep10'), equals(10));
      expect(extractEpisodeOrder('EP05', 'e5'), equals(5));

      final baseTime = DateTime(2026, 12, 8, 12);
      final groups = groupDownloadTasks([
        DownloadTaskRecord(
          taskId: 's1_v1_ep10',
          sourceId: 's1',
          videoId: 'v1',
          episodeId: 'ep10',
          title: '时空短剧',
          episodeTitle: '第10集',
          sourceUrl: 'https://example.com/10.mp4',
          status: DownloadStatus.paused,
          progress: 0.5,
          createdAt: baseTime,
        ),
        DownloadTaskRecord(
          taskId: 's1_v1_ep2',
          sourceId: 's1',
          videoId: 'v1',
          episodeId: 'ep2',
          title: '时空短剧',
          episodeTitle: '第2集',
          sourceUrl: 'https://example.com/2.mp4',
          status: DownloadStatus.completed,
          progress: 1.0,
          downloadedBytes: 2048,
          createdAt: baseTime.add(const Duration(seconds: 2)),
        ),
      ]);

      expect(groups.length, equals(1));
      final g = groups.first;
      // 组内必须按自然序号 第2集 在 第10集 前排序
      expect(g.episodes.map((e) => e.episodeId), equals(['ep2', 'ep10']));
      expect(g.completedEpisodes, equals(1));
      expect(g.totalEpisodes, equals(2));
      expect(g.overallProgress, closeTo(0.75, 0.001));
      expect(g.badgeLabel, equals('已缓存 1/2'));
    });

    testWidgets('EpisodeFlowChips 采用流布局完整呈现长短剧集标题且可识别缓存图标', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 480));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: EpisodeFlowChips(
                episodes: const [
                  EpisodeChipData(
                    episodeId: '1',
                    title: '1',
                    isCompleted: true,
                  ),
                  EpisodeChipData(
                    episodeId: '2',
                    title: '第12集 揭开秘密真相特别篇',
                    isPlaying: true,
                  ),
                  EpisodeChipData(
                    episodeId: '3',
                    title: '大结局（上）',
                    isDownloading: true,
                    progress: 0.4,
                  ),
                ],
                onTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Wrap), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('第12集 揭开秘密真相特别篇'), findsOneWidget);
      expect(find.text('大结局（上） 40%'), findsOneWidget);
      expect(find.byIcon(Icons.offline_pin_rounded), findsOneWidget);
      expect(find.byIcon(Icons.equalizer_rounded), findsOneWidget);
    });

    testWidgets('下载管理页采用剧集宫格布局展示总进度与集数，并可打开流布局剧集抽屉', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final tempRoot = Directory.systemTemp.createTempSync('ysp_wt_dl_grid_');
      final mediaFile = File('${tempRoot.path}/ep1.mp4')..writeAsBytesSync([1, 2, 3]);
      final now = DateTime.now();

      final initialTasks = [
        DownloadTaskRecord(
          taskId: 'src_d1_ep1',
          sourceId: 'src',
          videoId: 'd1',
          episodeId: 'ep1',
          title: '逆袭苍穹',
          episodeTitle: '第1集',
          sourceUrl: 'https://example.com/1.mp4',
          localPath: mediaFile.path,
          status: DownloadStatus.completed,
          progress: 1.0,
          downloadedBytes: 1024 * 1024,
          createdAt: now,
        ),
        DownloadTaskRecord(
          taskId: 'src_d1_ep2',
          sourceId: 'src',
          videoId: 'd1',
          episodeId: 'ep2',
          title: '逆袭苍穹',
          episodeTitle: '第2集 觉醒',
          sourceUrl: 'https://example.com/2.mp4',
          status: DownloadStatus.paused,
          progress: 0.5,
          createdAt: now.add(const Duration(milliseconds: 10)),
        ),
      ];

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appRuntimeDirsProvider.overrideWithValue(
              AppRuntimeDirs(proxyCacheDir: tempRoot, downloadDir: tempRoot),
            ),
            jsRuntimeBridgeProvider.overrideWithValue(NoopJsRuntimeBridge()),
            initialDownloadTasksProvider.overrideWithValue(initialTasks),
          ],
          child: const MaterialApp(home: ToolboxPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 验证按剧集聚合宫格布局与进度/集数文案
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.text('逆袭苍穹'), findsOneWidget);
      expect(find.text('1/2 集'), findsOneWidget);
      expect(find.textContaining('共 1 部剧（2 集）'), findsOneWidget);

      // 点击海报宫格卡展开剧集详情流布局抽屉
      await tester.tap(find.text('逆袭苍穹'));
      await tester.pumpAndSettle();
      expect(find.byType(EpisodeFlowChips), findsOneWidget);
      expect(find.text('第1集'), findsOneWidget);
      expect(find.text('第2集 觉醒'), findsOneWidget);

      await cleanupTreeAndDb(tester, db, tempRoot);
    });
  });
}

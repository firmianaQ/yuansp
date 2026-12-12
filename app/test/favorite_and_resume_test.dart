import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:yuansp_app/core/database/app_database.dart';
import 'package:yuansp_app/core/navigation/app_routes.dart';
import 'package:yuansp_app/core/providers/app_providers.dart';
import 'package:yuansp_app/features/library/presentation/library_page.dart';
import 'package:yuansp_app/features/player/presentation/short_feed_player_page.dart';

class _FakeSeriesExecutionService extends StubSourceExecutionService {
  final List<String> resolvedEpisodeIds = [];

  @override
  Future<VideoDetail> loadVideoDetail(
    SourceManifest source,
    PageTarget target,
  ) async {
    return VideoDetail(
      id: target.id,
      sourceId: source.id,
      title: target.title ?? '测试短剧',
      routes: [
        PlayRoute(
          id: 'default',
          name: '默认线路',
          episodes: [
            for (var i = 1; i <= 5; i++)
              EpisodeItem(
                id: 'ep_$i',
                title: '第0$i集',
                index: i - 1,
              ),
          ],
        ),
      ],
    );
  }

  @override
  Future<PlayableStream> resolvePlayStream(
    SourceManifest source, {
    required String episodeId,
    PlayableStream? existing,
  }) async {
    resolvedEpisodeIds.add(episodeId);
    return PlayableStream(
      url: '/tmp/$episodeId.mp4',
      format: StreamFormat.mp4,
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  const testSource = SourceManifest(
    id: 'test.drama',
    name: '测试短剧源',
    version: '1.0.0',
    engineType: SourceEngineType.catalog,
  );

  const testDramaItem = MediaItem(
    id: 'drama_1',
    sourceId: 'test.drama',
    title: '贴地武夫',
    detailTarget: PageTarget(type: 'detail', id: 'drama_1', title: '贴地武夫'),
    isShortVideo: true,
  );

  Future<void> cleanupTreeAndDb(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(db.close);
  }

  group('Issue #2 收藏剧集与剧集进度断点续播测试', () {
    testWidgets('再次点击多集短剧时自动从数据库恢复上次观看集数与进度，不重置回第1集', (
      tester,
    ) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeExec = _FakeSeriesExecutionService();

      // 预先写入观看记录：上次看到第03集 45 秒处
      await tester.runAsync(
        () => db.upsertWatchHistory(
          WatchHistoriesCompanion(
            id: const drift.Value('test.drama::drama_1'),
            sourceId: const drift.Value('test.drama'),
            videoId: const drift.Value('drama_1'),
            title: const drift.Value('贴地武夫'),
            episodeId: const drift.Value('ep_3'),
            episodeTitle: const drift.Value('第03集'),
            routeIndex: const drift.Value(0),
            positionMs: const drift.Value(45000),
            durationMs: const drift.Value(120000),
            isShortVideo: const drift.Value(true),
            updatedAt: drift.Value(DateTime.now()),
          ),
        ),
      );

      // 模拟从首页或搜索页再次点击该剧集（未传 initialEpisodeId / initialPositionMs）
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            sourceExecutionServiceProvider.overrideWithValue(fakeExec),
          ],
          child: const MaterialApp(
            home: ShortFeedPlayerPage(
              args: ShortFeedRouteArgs(
                source: testSource,
                items: [testDramaItem],
                initialIndex: 0,
                isLocalFeed: false,
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 必须直接解析第 3 集，而非从第 1 集重新开始
      expect(fakeExec.resolvedEpisodeIds, equals(['ep_3']));
      expect(find.textContaining('第03集 · 共 5 集'), findsOneWidget);

      // 数据库里的观看记录必须保持第 3 集与原进度，不得被第 1 集覆盖
      final saved = await tester.runAsync(
        () => db.getWatchHistory('test.drama', 'drama_1'),
      );
      expect(saved, isNotNull);
      expect(saved!.episodeId, equals('ep_3'));
      expect(saved.episodeTitle, equals('第03集'));
      expect(saved.positionMs, equals(45000));

      await cleanupTreeAndDb(tester, db);
    });

    testWidgets('短剧播放页支持一键收藏，且历史与收藏页展示已收藏剧集与上次观看集数', (
      tester,
    ) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeExec = _FakeSeriesExecutionService();

      await tester.runAsync(
        () => db.upsertWatchHistory(
          WatchHistoriesCompanion(
            id: const drift.Value('test.drama::drama_1'),
            sourceId: const drift.Value('test.drama'),
            videoId: const drift.Value('drama_1'),
            title: const drift.Value('贴地武夫'),
            episodeId: const drift.Value('ep_4'),
            episodeTitle: const drift.Value('第04集'),
            routeIndex: const drift.Value(0),
            positionMs: const drift.Value(12000),
            durationMs: const drift.Value(90000),
            isShortVideo: const drift.Value(true),
            updatedAt: drift.Value(DateTime.now()),
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            sourceExecutionServiceProvider.overrideWithValue(fakeExec),
          ],
          child: const MaterialApp(
            home: ShortFeedPlayerPage(
              args: ShortFeedRouteArgs(
                source: testSource,
                items: [testDramaItem],
                initialIndex: 0,
                isLocalFeed: false,
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 点击收藏按钮
      final favBtn = find.byKey(const Key('short_feed_favorite_button'));
      expect(favBtn, findsOneWidget);
      await tester.tap(favBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final favRows = await tester.runAsync(
        () => db.select(db.favorites).get(),
      );
      expect(favRows, hasLength(1));
      expect(favRows!.first.id, equals('test.drama::drama_1'));

      // 打开「历史与收藏」页面的「我的收藏」标签
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('library_scope'),
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            sourceExecutionServiceProvider.overrideWithValue(fakeExec),
          ],
          child: const MaterialApp(
            home: LibraryPage(initialTabIndex: 1),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.text('我的收藏'), findsOneWidget);
      expect(find.text('贴地武夫'), findsOneWidget);
      expect(find.text('上次看到：第04集'), findsOneWidget);

      await cleanupTreeAndDb(tester, db);
    });
  });
}

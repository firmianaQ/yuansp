import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';
import 'package:yuansp_app/app/router.dart';
import 'package:yuansp_app/core/database/app_database.dart';
import 'package:yuansp_app/core/navigation/app_routes.dart';
import 'package:yuansp_app/core/providers/app_providers.dart';
import 'package:yuansp_app/core/settings/app_settings.dart';
import 'package:yuansp_app/core/storage/device_storage_service.dart';
import 'package:yuansp_app/features/player/application/windows_series.dart';
import 'package:yuansp_app/features/player/presentation/video_detail_player_page.dart';
import 'package:yuansp_app/features/player/presentation/windows_series_page.dart';
import 'package:yuansp_app/features/player/widgets/ysp_player_surface.dart';
import 'package:yuansp_app/features/local/presentation/local_player_home_page.dart';
import 'package:yuansp_app/features/player/presentation/short_feed_player_page.dart';

const source = SourceManifest(
  id: 'test.series',
  name: '测试剧集源',
  version: '1.0.0',
  engineType: SourceEngineType.catalog,
);
const secondSource = SourceManifest(
  id: 'test.other',
  name: '第二剧集源',
  version: '1.0.0',
  engineType: SourceEngineType.catalog,
);
const target = PageTarget(type: 'detail', id: 'same_id', title: '测试长剧');
const item = MediaItem(
  id: 'same_id',
  sourceId: 'test.series',
  title: '测试长剧',
  detailTarget: target,
);
const otherItem = MediaItem(
  id: 'same_id',
  sourceId: 'test.other',
  title: '另一部剧',
  detailTarget: target,
);
const shortItem = MediaItem(
  id: 'short',
  sourceId: 'test.series',
  title: '既有短剧',
  detailTarget: target,
  isShortVideo: true,
);
const episodes = [
  EpisodeItem(id: 'e1', title: '第1集'),
  EpisodeItem(id: 'e2', title: '第2集'),
  EpisodeItem(id: 'e3', title: '第3集'),
  EpisodeItem(id: 'e4', title: '第4集'),
];
const routes = [PlayRoute(id: 'primary', name: '正式线路', episodes: episodes)];

PlayRoute _series(int count) => PlayRoute(
  id: 'test-route',
  name: '第一季',
  episodes: [
    for (var i = 1; i <= count; i++) EpisodeItem(id: 'e$i', title: '第$i集'),
  ],
);

class _Service extends StubSourceExecutionService {
  _Service({this.series = routes, this.summary = '一部测试用长剧'});

  final List<PlayRoute> series;
  final String summary;
  final detailRequests = <String>[];

  @override
  Stream<AggregateSearchResult> aggregateSearch(
    List<SourceManifest> sources,
    String keyword, {
    int page = 1,
  }) async* {
    for (final entry in sources) {
      yield AggregateSearchResult(
        source: entry,
        elapsedMs: 1,
        items: entry.id == source.id ? [item, shortItem] : [otherItem],
      );
    }
  }

  @override
  Future<VideoDetail> loadVideoDetail(
    SourceManifest source,
    PageTarget target,
  ) async {
    detailRequests.add(source.id);
    return VideoDetail(
      id: target.id,
      sourceId: source.id,
      title: '测试长剧',
      summary: summary,
      routes: series,
    );
  }

  @override
  Future<PlayableStream> resolvePlayStream(
    SourceManifest source, {
    required String episodeId,
    PlayableStream? existing,
  }) async => PlayableStream(url: '/tmp/test-$episodeId.mp4');
}

class _Storage extends DeviceStorageService {
  @override
  Future<VideoScanResult> scanDeviceVideos() async =>
      const VideoScanResult(permissionDenied: false, items: []);
}

class _Player extends YspPlayerController {
  _Player(AppSettings settings, VoidCallback onEpisodeEnd)
    : super(initialSettings: settings, onEpisodeEndAutoNext: onEpisodeEnd);

  final starts =
      <({String? sourceId, String? episodeId, int position, bool exact})>[];

  @override
  Future<void> openStream(
    PlayableStream stream, {
    List<DanmakuItem> danmaku = const [],
    int initialPositionMs = 0,
    bool exactInitialPosition = false,
    String? sourceId,
    String? videoId,
    String? episodeId,
    bool preferOfflineCache = true,
    bool forceLocalCache = false,
    LocalMediaProxyServer? proxyServer,
    OfflineDownloadService? downloadService,
    int streamIndex = 0,
    bool autoPlay = true,
  }) async {
    starts.add((
      sourceId: sourceId,
      episodeId: episodeId,
      position: initialPositionMs,
      exact: exactInitialPosition,
    ));
    debugSeedPlaybackState(
      position: Duration(milliseconds: initialPositionMs),
      duration: const Duration(minutes: 50),
      playing: autoPlay,
    );
  }

  @override
  Future<void> playOrPause() async => debugSeedPlaybackState(playing: !playing);
}

InstalledSourceEntry _entry(SourceManifest manifest) => InstalledSourceEntry(
  record: InstalledSource(
    id: manifest.id,
    name: manifest.name,
    version: manifest.version,
    engineType: 'catalog',
    manifestJson: '{}',
    enabled: true,
    isHidden: false,
    sortOrder: 0,
    installedAt: DateTime(2026),
    updatedAt: DateTime(2026),
  ),
  manifest: manifest,
);

Widget _app(
  AppDatabase db,
  _Service service,
  List<_Player> players, {
  bool windows = true,
}) => ProviderScope(
  overrides: [
    appDatabaseProvider.overrideWithValue(db),
    sourceExecutionServiceProvider.overrideWithValue(service),
    deviceStorageServiceProvider.overrideWithValue(_Storage()),
    windowsSeriesProvider.overrideWithValue(windows),
    installedSourcesProvider.overrideWithValue(
      AsyncData([_entry(source), _entry(secondSource)]),
    ),
    windowsSeriesControllerFactoryProvider.overrideWithValue((
      settings,
      onEpisodeEnd,
    ) {
      final player = _Player(settings, onEpisodeEnd);
      players.add(player);
      return player;
    }),
  ],
  child: Consumer(
    builder: (context, ref, _) {
      return MaterialApp.router(routerConfig: ref.watch(appRouterProvider));
    },
  ),
);

Future<void> _seed(
  AppDatabase db, {
  String episodeId = 'e2',
  int position = 1456000,
  String sourceId = 'test.series',
}) => db.upsertWatchHistory(
  WatchHistoriesCompanion(
    id: drift.Value('$sourceId::same_id'),
    sourceId: drift.Value(sourceId),
    videoId: const drift.Value('same_id'),
    title: drift.Value(sourceId == source.id ? item.title : otherItem.title),
    episodeId: drift.Value(episodeId),
    episodeTitle: const drift.Value('第2集'),
    routeIndex: const drift.Value(0),
    positionMs: drift.Value(position),
    durationMs: const drift.Value(3000000),
    isShortVideo: const drift.Value(true),
    extraJson: drift.Value(
      jsonEncode((sourceId == source.id ? item : otherItem).toJson()),
    ),
    updatedAt: drift.Value(DateTime(2026)),
  ),
);

Future<void> _step(WidgetTester tester, {int ticks = 7}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 8)),
    );
    await tester.pump(const Duration(milliseconds: 90));
  }
}

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _dispose(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await _step(tester);
  await tester.runAsync(db.close);
}

Future<void> _find(WidgetTester tester, {bool keyboard = false}) async {
  if (keyboard) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  } else {
    await tester.tap(find.byTooltip('搜索片源'));
  }
  await _step(tester);
  expect(find.byType(TextField), findsOneWidget);
  await tester.enterText(find.byType(TextField), '测试');
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await _step(tester);
}

Future<void> _keyboardBack(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await _step(tester);
}

Future<void> _openDetails(
  WidgetTester tester,
  AppDatabase db,
  _Service service,
  List<_Player> players,
) async {
  await tester.pumpWidget(_app(db, service, players));
  await _step(tester);
  await _find(tester);
  await tester.tap(find.text('测试长剧'));
  await _step(tester);
  expect(find.byType(WindowsSeriesPage), findsOneWidget);
  expect(players, isEmpty);
}

Future<void> _mouseClick(WidgetTester tester, Finder target) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.down(tester.getCenter(target));
  await mouse.up();
  await _step(tester);
}

Finder _cell(int episode) =>
    find.byKey(ValueKey('series-episode-e$episode-${episode - 1}'));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  test('exact episode identity: reordered, removed, ambiguous; short path unchanged', () {
    const fallback = PlayRoute(
      id: 'fallback',
      name: '备选',
      episodes: [EpisodeItem(id: 'archive', title: '旧集')],
    );
    expect(matchWindowsSeriesEpisode([fallback, ...routes], 'e2', 0), (
      routeIndex: 1,
      episodeIndex: 1,
    ));
    expect(matchWindowsSeriesEpisode(routes, 'missing', 0), isNull);
    expect(
      matchWindowsSeriesEpisode([...routes, ...routes], 'e2', null),
      isNull,
    );
    expect(windowsSeriesTarget(shortItem), isNull);
    expect(seriesPositionLabel(1456000), '24:16');
    expect(
      AppSettings.fromJson(
        const AppSettings(windowsSeriesLegacyKeys: true).toJson(),
      ).windowsSeriesLegacyKeys,
      isTrue,
    );
  });

  testWidgets(
    'long series: pinned header, tail and resume on resize without autoplay',
    (tester) async {
      await _setSize(tester, const Size(1280, 900));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final players = <_Player>[];
      final service = _Service(
        series: [_series(326)],
        summary: '很长的故事简介。' * 100,
      );
      await tester.runAsync(() => _seed(db, episodeId: 'e248'));
      await _openDetails(tester, db, service, players);
      expect(tester.widget<ListTile>(_cell(248)).selected, isTrue);
      expect(_cell(1), findsNothing);
      expect(_cell(201), findsOneWidget);
      expect(_cell(250), findsOneWidget);
      expect(_cell(251), findsNothing);

      tester.view.physicalSize = const Size(800, 560);
      await _step(tester);
      expect(_cell(248).hitTestable(), findsOneWidget);
      final title = find.text('测试长剧');
      final heading = tester.getTopLeft(title);
      final play = find.text('继续观看 · 第248集');
      final action = tester.getTopLeft(play);
      await _mouseClick(tester, find.text('301–326'));
      expect(_cell(301).hitTestable(), findsOneWidget);
      expect(_cell(326), findsOneWidget);
      expect(_cell(327), findsNothing);
      expect(_cell(248), findsNothing);
      await tester.drag(_cell(301), const Offset(0, -400));
      await _step(tester);
      expect(_cell(326).hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(title), heading);
      expect(tester.getTopLeft(play), action);
      await _mouseClick(tester, find.text('上次观看 · 24:16'));
      expect(_cell(248).hitTestable(), findsOneWidget);
      expect(tester.widget<ListTile>(_cell(248)).focusNode!.hasFocus, isTrue);
      expect(players, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _step(tester);
      expect(players.single.starts.single, (
        sourceId: source.id,
        episodeId: 'e248',
        position: 1456000,
        exact: true,
      ));
      await _keyboardBack(tester);
      expect(_cell(248).hitTestable(), findsOneWidget);
      expect(tester.widget<ListTile>(_cell(248)).focusNode!.hasFocus, isTrue);
      await _dispose(tester, db);
    },
  );

  testWidgets(
    '50/51 boundary: Tab and Enter select a range, next episode returns to the new page',
    (tester) async {
      await _setSize(tester, const Size(1280, 900));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final players = <_Player>[];
      await _openDetails(tester, db, _Service(series: [_series(51)]), players);
      expect(_cell(50), findsOneWidget);
      expect(_cell(51), findsNothing);
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _step(tester);
      expect(_cell(51).hitTestable(), findsOneWidget);
      expect(_cell(50), findsNothing);
      expect(players, isEmpty);
      await _mouseClick(tester, find.text('1–50'));
      await tester.ensureVisible(_cell(50));
      await _mouseClick(tester, _cell(50));
      expect(players.single.starts.single.episodeId, 'e50');
      final next = find.byKey(const ValueKey('series-next'));
      await tester.ensureVisible(next);
      await tester.tap(next);
      await _step(tester);
      expect(players.single.starts.last.episodeId, 'e51');
      players.single.debugSeedPlaybackState(
        position: const Duration(seconds: 67),
      );
      await _keyboardBack(tester);
      expect(_cell(51).hitTestable(), findsOneWidget);
      expect(tester.widget<ListTile>(_cell(51)).selected, isTrue);
      expect(tester.widget<ListTile>(_cell(51)).focusNode!.hasFocus, isTrue);
      expect(_cell(50), findsNothing);
      await _dispose(tester, db);
    },
  );

  testWidgets(
    'route-specific ranges: switch from 812 episodes to 50 and back without playing',
    (tester) async {
      await _setSize(tester, const Size(800, 560));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final players = <_Player>[];
      final second = PlayRoute(
        id: 'season2',
        name: '第二季',
        episodes: _series(50).episodes,
      );
      await tester.runAsync(() => _seed(db, episodeId: 'e812'));
      await _openDetails(
        tester,
        db,
        _Service(series: [_series(812), second]),
        players,
      );
      expect(_cell(812).hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('上一段'));
      await _step(tester);
      expect(_cell(751), findsOneWidget);
      expect(_cell(812), findsNothing);
      await tester.tap(find.text('第一季'));
      await _step(tester);
      await tester.tap(find.text('第二季').last);
      await _step(tester);
      expect(find.byTooltip('上一段'), findsNothing);
      expect(find.text('1–50'), findsNothing);
      expect(_cell(1).hitTestable(), findsOneWidget);
      expect(_cell(50), findsOneWidget);
      await tester.tap(find.text('第二季'));
      await _step(tester);
      await tester.tap(find.text('第一季').last);
      await _step(tester);
      expect(_cell(812).hitTestable(), findsOneWidget);
      expect(players, isEmpty);
      await _dispose(tester, db);
    },
  );

  testWidgets(
    'narrow home opens same source and exact position; missing episode never overwrites old history',
    (tester) async {
      await _setSize(tester, const Size(800, 560));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final exec = _Service();
      final players = <_Player>[];
      await tester.runAsync(() async {
        await _seed(db);
        await _seed(db, sourceId: secondSource.id, episodeId: 'missing');
      });
      await tester.pumpWidget(_app(db, exec, players));
      await _step(tester);
      expect(find.text('继续看 第2集 · 24:16'), findsNWidgets(2));
      await tester.tap(find.text('另一部剧'));
      await _step(tester);
      expect(find.textContaining('原进度未改动'), findsOneWidget);
      expect(players.single.starts, isEmpty);
      await tester.tap(find.byType(BackButton));
      await _step(tester);
      expect(
        (await tester.runAsync(
          () => db.getWatchHistory(secondSource.id, target.id),
        ))?.episodeId,
        'missing',
      );
      expect(
        (await tester.runAsync(
          () => db.getWatchHistory(secondSource.id, target.id),
        ))?.positionMs,
        1456000,
      );

      await tester.tap(find.text('测试长剧'));
      await _step(tester);
      expect(players.last.starts.single, (
        sourceId: source.id,
        episodeId: 'e2',
        position: 1456000,
        exact: true,
      ));
      await tester.tap(find.byTooltip('返回').first);
      await _step(tester);
      expect(
        find.byKey(const ValueKey('series-resume-test.series::same_id')),
        findsOneWidget,
      );
      await _dispose(tester, db);
    },
  );

  testWidgets(
    'wide search → choose episode → manual next → return → recreated app resumes',
    (tester) async {
      await _setSize(tester, const Size(1280, 900));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final exec = _Service();
      final players = <_Player>[];
      await tester.pumpWidget(_app(db, exec, players));
      await _step(tester);
      await _find(tester, keyboard: true);
      await tester.tap(find.text('测试长剧'));
      await _step(tester);
      expect(find.byType(WindowsSeriesPage), findsOneWidget);
      expect(find.text('选集 · 全部剧集'), findsOneWidget);
      expect(find.text('1–50'), findsNothing);
      expect(players, isEmpty);
      expect(exec.detailRequests, [source.id]);

      await tester.tap(find.text('第2集'));
      await _step(tester);
      expect(players.single.starts.single.episodeId, 'e2');
      expect(exec.detailRequests, [
        source.id,
      ], reason: 'player reuses prefetched detail');
      final player = players.single;
      final autoNext = find.widgetWithText(FilterChip, '自动播放下一集');
      await tester.ensureVisible(autoNext);
      await tester.tap(autoNext);
      await _step(tester);
      expect(player.autoPlayNext, isFalse);
      player.debugCompletePlayback();
      await _step(tester);
      expect(player.starts, hasLength(1));
      final next = find.byKey(const ValueKey('series-next'));
      await tester.ensureVisible(next);
      await tester.tap(next);
      await _step(tester);
      expect(player.starts.last.episodeId, 'e3');
      player.setAutoPlayNext(true);
      player.debugCompletePlayback();
      await _step(tester);
      expect(player.starts.last.episodeId, 'e4');
      player.debugCompletePlayback();
      await _step(tester);
      expect(
        player.starts,
        hasLength(3),
        reason: 'final episode must not cross series',
      );
      expect(find.text('下一集'), findsNothing);
      player.debugSeedPlaybackState(position: const Duration(seconds: 67));

      await _keyboardBack(tester);
      expect(find.byType(WindowsSeriesPage), findsOneWidget);
      expect(find.text('上次观看 · 1:07'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await _step(tester);
      expect(find.text('测试长剧'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '测试',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await _step(tester);
      await tester.pumpWidget(_app(db, exec, players));
      await _step(tester);
      await tester.tap(find.text('测试长剧'));
      await _step(tester);
      expect(players.last.starts.single, (
        sourceId: source.id,
        episodeId: 'e4',
        position: 67000,
        exact: true,
      ));
      await _dispose(tester, db);
    },
  );

  testWidgets(
    'mobile long results and explicit Windows short results keep the short-player route',
    (tester) async {
      await _setSize(tester, const Size(800, 560));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final exec = _Service();
      final players = <_Player>[];

      for (final windows in [false, true]) {
        tester.view.physicalSize = windows
            ? const Size(800, 560)
            : const Size(393, 852);
        await tester.pumpWidget(_app(db, exec, players, windows: windows));
        await _step(tester);
        final context = tester.element(find.byType(LocalPlayerHomePage));
        final router = GoRouter.of(context);
        router.push(AppRoutePaths.search);
        await _step(tester);
        await tester.enterText(find.byType(TextField), '测试');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await _step(tester);
        await tester.tap(find.text(windows ? '既有短剧' : '测试长剧'));
        await _step(tester);
        expect(find.byType(ShortFeedPlayerPage), findsOneWidget);
        expect(find.byType(WindowsSeriesPage), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await _step(tester);
      }
      await _dispose(tester, db);
    },
  );

  testWidgets(
    'canvas keyboard yields to episode dialog; windowed Esc does not leave playback',
    (tester) async {
      await _setSize(tester, const Size(800, 560));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final exec = _Service();
      final players = <_Player>[];
      await tester.runAsync(() => _seed(db, position: 10000));
      await tester.pumpWidget(_app(db, exec, players));
      await _step(tester);
      await tester.tap(find.text('测试长剧'));
      await _step(tester);
      final player = players.single;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(player.position, const Duration(seconds: 20));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(player.starts, hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(player.playing, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(VideoDetailPlayerPage), findsOneWidget);

      final episodeControl = find.byKey(
        const ValueKey('series-episode-picker'),
      );
      await tester.ensureVisible(episodeControl);
      await tester.tap(episodeControl);
      await _step(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pump();
      expect(player.muted, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _step(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(VideoDetailPlayerPage), findsOneWidget);
      await _dispose(tester, db);
    },
  );
}

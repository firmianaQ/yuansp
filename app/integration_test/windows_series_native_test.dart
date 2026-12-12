import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:yuansp_app/app/app.dart';
import 'package:yuansp_app/core/database/app_database.dart';
import 'package:yuansp_app/core/providers/app_providers.dart';
import 'package:yuansp_app/core/storage/device_storage_service.dart';
import 'package:yuansp_app/core/window/desktop_window_service.dart';
import 'package:yuansp_app/features/player/presentation/video_detail_player_page.dart';
import 'package:yuansp_app/features/player/presentation/windows_series_page.dart';
import 'package:yuansp_app/features/player/widgets/ysp_player_surface.dart';

import 'fixtures/synthetic_clip.dart';

const _source = SourceManifest(
  id: 'qa.native.windows',
  name: 'Windows 验收模拟源',
  version: '1.0.0',
  engineType: SourceEngineType.catalog,
);
const _target = PageTarget(type: 'detail', id: 'native_series', title: '山海剧场');
const _item = MediaItem(
  id: 'native_series',
  sourceId: 'qa.native.windows',
  title: '山海剧场',
  detailTarget: _target,
);
const _episodes = [
  EpisodeItem(id: 'ep1', title: '第1集'),
  EpisodeItem(id: 'ep2', title: '第2集'),
  EpisodeItem(id: 'ep3', title: '第3集'),
];

class _FixtureSource extends StubSourceExecutionService {
  _FixtureSource(this.media);
  final File media;
  final openedEpisodes = <String>[];

  @override
  Stream<AggregateSearchResult> aggregateSearch(
    List<SourceManifest> sources,
    String keyword, {
    int page = 1,
  }) async* {
    for (final source in sources) {
      yield AggregateSearchResult(source: source, elapsedMs: 1, items: [_item]);
    }
  }

  @override
  Future<VideoDetail> loadVideoDetail(
    SourceManifest source,
    PageTarget target,
  ) async => VideoDetail(
    id: target.id,
    sourceId: source.id,
    title: _item.title,
    routes: const [PlayRoute(id: 'main', name: '测试线路', episodes: _episodes)],
  );

  @override
  Future<PlayableStream> resolvePlayStream(
    SourceManifest source, {
    required String episodeId,
    PlayableStream? existing,
  }) async {
    openedEpisodes.add(episodeId);
    return PlayableStream(url: media.uri.toString());
  }
}

class _EmptyDeviceMedia extends DeviceStorageService {
  @override
  Future<VideoScanResult> scanDeviceVideos() async =>
      const VideoScanResult(permissionDenied: false, items: []);
}

Future<void> _wait(
  WidgetTester tester,
  bool Function() ready,
  String description,
) async {
  final timeout = Stopwatch()..start();
  while (!ready() && timeout.elapsed < const Duration(seconds: 12)) {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 60));
  }
  expect(ready(), isTrue, reason: description);
}

Future<void> _chord(
  WidgetTester tester,
  LogicalKeyboardKey modifier,
  LogicalKeyboardKey key,
) async {
  await tester.sendKeyDownEvent(modifier);
  try {
    await tester.sendKeyEvent(key);
  } finally {
    await tester.sendKeyUpEvent(modifier);
  }
  await tester.pump();
}

Future<void> _click(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await pointer.down(tester.getCenter(finder));
  await pointer.up();
  await tester.pump();
}

Future<void> _activate(WidgetTester tester, Finder control) async {
  // Use Tab traversal and Enter; don't request focus programmatically or tap.
  final target = tester.element(control);
  for (var attempt = 0; attempt < 35; attempt++) {
    final context = FocusManager.instance.primaryFocus?.context;
    var focused = context == target;
    context?.visitAncestorElements((ancestor) {
      if (ancestor == target) focused = true;
      return !focused;
    });
    if (focused) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      return;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  fail('Tab 无法把焦点移到 $control');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final (keyboard, wide) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets('Windows ${wide ? '最大化' : '最小窗口'}：'
        '${keyboard ? '键盘' : '鼠标'}搜索、选集、实际播放、返回、磁盘续播', (tester) async {
      MediaKit.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final scratch = await Directory.systemTemp.createTemp('yuansp-series-');
      final databaseFile = File('${scratch.path}/history.sqlite');
      final media = await File('${scratch.path}/episode.mp4')
          .writeAsBytes(base64Decode(syntheticClip));
      final db = AppDatabase.forTesting(NativeDatabase(databaseFile));
      AppDatabase? reopened;
      final source = _FixtureSource(media);
      final windowService = DesktopWindowService();
      final players = <YspPlayerController>[];

      Widget app(AppDatabase database) => ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          sourceExecutionServiceProvider.overrideWithValue(source),
          deviceStorageServiceProvider.overrideWithValue(_EmptyDeviceMedia()),
          desktopWindowServiceProvider.overrideWithValue(windowService),
          // Observe the ordinary native controller; do not replace its I/O.
          windowsSeriesControllerFactoryProvider.overrideWithValue((
            settings,
            next,
          ) {
            final player = YspPlayerController(
              initialSettings: settings,
              onEpisodeEndAutoNext: next,
              windowsSeriesRecovery: true,
            );
            players.add(player);
            return player;
          }),
        ],
        child: const YuanspApp(),
      );

      try {
        await db.upsertInstalledSource(
          InstalledSourcesCompanion(
            id: const Value('qa.native.windows'),
            name: Value(_source.name),
            version: Value(_source.version),
            engineType: const Value('catalog'),
            manifestJson: Value(jsonEncode(_source.toJson())),
            installedAt: Value(DateTime.now()),
            updatedAt: Value(DateTime.now()),
          ),
        );
        await windowService.initialize();
        await tester.pumpWidget(app(db));
        await tester.pump();
        final window =
            WindowManager.instance.getCurrent() ??
            WindowManager.instance.getAll().first;
        if (wide) {
          window.maximize();
          await _wait(tester, () => window.isMaximized, '原生窗口最大化');
          await tester.pump(const Duration(milliseconds: 300));
        } else {
          if (window.isMaximized) window.unmaximize();
          window.setSize(DesktopWindowService.minimumSize.toNative(), false);
          await _wait(
            tester,
            () => (window.bounds.toRect().width - 800).abs() <= 2,
            '原生窗口缩至允许的最小宽度',
          );
        }

        if (keyboard) {
          await _chord(
            tester,
            LogicalKeyboardKey.controlLeft,
            LogicalKeyboardKey.keyF,
          );
        } else {
          await _click(tester, find.byTooltip('搜索片源'));
        }
        final search = find.byType(TextField);
        await _wait(tester, () => search.evaluate().isNotEmpty, '搜索栏出现');
        await _wait(
          tester,
          () => find.text('聚合源 1/1').evaluate().isNotEmpty,
          '测试源已从 SQLite 加载',
        );
        await tester.enterText(search, '山海');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        final result = find.text(_item.title);
        await _wait(tester, () => result.evaluate().isNotEmpty, '测试剧集可搜索');
        if (keyboard) {
          await _activate(
            tester,
            find.ancestor(of: result, matching: find.byType(InkWell)).first,
          );
        } else {
          await _click(tester, result);
        }
        final episode = find.byKey(const ValueKey('series-episode-ep2-1'));
        await _wait(tester, () => episode.evaluate().isNotEmpty, '详情展示选集');
        expect(find.text('选集 · 全部剧集'), findsOneWidget);
        expect(players, isEmpty, reason: '打开剧集卡不得自动播放');
        if (keyboard) {
          await _activate(tester, episode);
        } else {
          await _click(tester, episode);
        }
        await _wait(
          tester,
          () =>
              players.length == 1 &&
              players.first.isEngineReady &&
              players.first.playing &&
              players.first.position >= const Duration(milliseconds: 700) &&
              (players.first.duration.inSeconds - 24).abs() <= 1,
          '原生 libmpv 解码了 24 秒 MP4 并推进真实播放时间',
        );
        expect(source.openedEpisodes.single, 'ep2');
        final player = players.first;
        await player.videoController!.waitUntilFirstFrameRendered.timeout(
          const Duration(seconds: 8),
        );
        await _wait(
          tester,
          () => player.hasConfirmedPlayback && player.errorMessage == null,
          '原生出帧后不留软件解码降级警告遮罩',
        );

        if (keyboard) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await tester.pump();
          await _wait(tester, () => window.isFullScreen, 'F 进入真全屏');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          await _wait(tester, () => !window.isFullScreen, 'Esc 退出真全屏');
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await _wait(
            tester,
            () => player.position >= const Duration(seconds: 10),
            '播放画布方向键快进十秒',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await _wait(tester, () => !player.playing, '空格暂停播放');
          await _chord(
            tester,
            LogicalKeyboardKey.altLeft,
            LogicalKeyboardKey.arrowLeft,
          );
        } else {
          await _click(tester, find.widgetWithText(FilterChip, '自动播放下一集'));
          expect(player.autoPlayNext, isFalse);
          final next = find.byKey(const ValueKey('series-next'));
          await _click(tester, next);
          await _wait(
            tester,
            () =>
                source.openedEpisodes.last == 'ep3' &&
                player.playing &&
                player.position >= const Duration(milliseconds: 700),
            '手动下一集实际开始播放',
          );
          await _click(tester, find.byTooltip('返回').first);
        }

        await _wait(
          tester,
          () =>
              find.byType(WindowsSeriesPage).evaluate().isNotEmpty &&
              find.byType(VideoDetailPlayerPage).evaluate().isEmpty,
          '返回原剧集详情',
        );
        if (keyboard) {
          await _wait(
            tester,
            () => tester.widget<ListTile>(episode).focusNode?.hasFocus ?? false,
            '出播放器后焦点回到原选集按钮',
          );
        }
        final savedEpisode = keyboard ? 'ep2' : 'ep3';
        final saved = await db.getWatchHistory(_source.id, _item.id);
        expect(
          saved?.episodeId,
          savedEpisode,
          reason: '有真实出帧和播放进度时，降级诊断不得阻断历史保存',
        );
        expect(saved?.positionMs, greaterThanOrEqualTo(keyboard ? 10000 : 500));
        if (keyboard) {
          await _chord(
            tester,
            LogicalKeyboardKey.altLeft,
            LogicalKeyboardKey.arrowLeft,
          );
        } else {
          await _click(tester, find.byType(BackButton));
        }
        await _wait(tester, () => search.evaluate().isNotEmpty, '返回原搜索界面');
        expect(tester.widget<TextField>(search).controller!.text, '山海');

        // Recreate the app/router and open a fresh SQLite connection to the
        // same on-disk database. No seeded or in-memory watch history.
        await tester.pumpWidget(const SizedBox.shrink());
        await db.close();
        reopened = AppDatabase.forTesting(NativeDatabase(databaseFile));
        await tester.pumpWidget(app(reopened));
        final resume = find.byKey(
          const ValueKey('series-resume-qa.native.windows::native_series'),
        );
        await _wait(tester, () => resume.evaluate().isNotEmpty, '首页显示磁盘续播项');
        if (keyboard) {
          await _activate(tester, resume);
        } else {
          await _click(tester, resume);
        }
        await _wait(
          tester,
          () =>
              players.length == 2 &&
              players.last.playing &&
              !players.last.hasPendingStartPosition &&
              players.last.position.inMilliseconds >= saved!.positionMs - 350,
          '原生播放器回到历史中的同集和断点',
        );
        expect(source.openedEpisodes.last, savedEpisode);
        expect(
          players.last.position.inMilliseconds,
          lessThan(saved!.positionMs + 2200),
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        windowService.dispose();
        await (reopened ?? db).close();
        // The native media handle may outlive widget disposal briefly.
        try {
          await scratch.delete(recursive: true);
        } on FileSystemException {
          // The hosted runner removes its temporary directory after the job.
        }
      }
    }, skip: !Platform.isWindows);
  }
}

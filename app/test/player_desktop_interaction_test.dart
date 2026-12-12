import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:yuansp_app/core/database/app_database.dart';
import 'package:yuansp_app/core/navigation/app_routes.dart';
import 'package:yuansp_app/core/providers/app_providers.dart';
import 'package:yuansp_app/core/settings/app_settings.dart';
import 'package:yuansp_app/features/player/presentation/short_feed_player_page.dart';
import 'package:yuansp_app/features/player/widgets/player_cover_image.dart';
import 'package:yuansp_app/features/player/widgets/player_settings_sheet.dart';
import 'package:yuansp_app/features/player/widgets/ysp_player_surface.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  YspPlayerController createSeededController() {
    final ctrl = YspPlayerController(
      initialSettings: const AppSettings(longPressSpeed: 3.0),
    );
    ctrl.debugSeedPlaybackState(
      position: const Duration(seconds: 60),
      duration: const Duration(seconds: 200),
      playing: true,
    );
    return ctrl;
  }

  group('YspPlayerSurface Phase 2 桌面焦点与键鼠快捷键测试', () {
    testWidgets('无需先点击即可触发快捷键，输入框获焦时不误触，点击画布后立即恢复', (tester) async {
      final controller = createSeededController();
      addTearDown(controller.dispose);

      var fullscreenToggles = 0;
      var theaterToggles = 0;
      var alwaysOnTopToggles = 0;
      var prevEpisodeCalls = 0;
      var nextEpisodeCalls = 0;
      final textCtrl = TextEditingController();
      addTearDown(textCtrl.dispose);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    height: 260,
                    child: YspPlayerSurface(
                      controller: controller,
                      title: '测试影片',
                      onToggleFullscreen: () => fullscreenToggles++,
                      onToggleTheaterMode: () => theaterToggles++,
                      onToggleAlwaysOnTop: () => alwaysOnTopToggles++,
                      onPreviousEpisode: () => prevEpisodeCalls++,
                      onNextEpisode: () => nextEpisodeCalls++,
                      hasNextEpisode: true,
                    ),
                  ),
                  TextField(
                    key: const Key('url_input'),
                    controller: textCtrl,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 1. 打开即响应全套快捷键（无需先点击画布）
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pump();
      expect(controller.muted, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.pump();
      expect(controller.rate, 1.25);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
      await tester.pump();
      expect(controller.rate, 1.0);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.pump();
      expect(controller.rate, 1.0);

      final danmakuBefore = controller.danmakuEnabled;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pump();
      expect(controller.danmakuEnabled, !danmakuBefore);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      expect(fullscreenToggles, 3);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      expect(theaterToggles, 1);
      expect(alwaysOnTopToggles, 1);
      expect(prevEpisodeCalls, 2);
      expect(nextEpisodeCalls, 2);

      // 数字键 5 跳转至 50%（100s）
      await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
      await tester.pump();
      expect(controller.position, const Duration(seconds: 100));

      // 2. 聚焦输入框后，所有快捷键被 EditableText 守卫拦截
      await tester.tap(find.byKey(const Key('url_input')));
      await tester.pump();

      final mutedBeforeInput = controller.muted;
      final rateBeforeInput = controller.rate;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.pump();

      expect(controller.muted, mutedBeforeInput);
      expect(controller.rate, rateBeforeInput);
      expect(fullscreenToggles, 3);
      expect(theaterToggles, 1);

      // 3. 点击播放画布夺回焦点，快捷键立即恢复生效
      await tester.tap(find.byType(YspPlayerSurface));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pump();
      expect(controller.muted, !mutedBeforeInput);
    });

    testWidgets('支持左方向键连发、Shift 大步快进及右方向键短按快进与长按临时倍速', (tester) async {
      final controller = createSeededController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: YspPlayerSurface(
                controller: controller,
                title: '快进与倍速测试',
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 左方向键 KeyDown + KeyRepeat 连续快退 5s + 5s = 10s
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(controller.position, const Duration(seconds: 50));

      // Shift + 右方向键快进 30s
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(controller.position, const Duration(seconds: 80));

      // 裸按右方向键短按（< 300ms）→ 快进 5s，不触发临时倍速
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.rate, 1.0);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controller.position, const Duration(seconds: 85));
      expect(controller.rate, 1.0);

      // 裸按右方向键长按（>= 300ms）→ 触发 3.0x 临时倍速，松手恢复 1.0x 且不再额外 +5s
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 350));
      expect(controller.rate, 3.0);
      expect(find.text('3.0x 倍速快进中'), findsOneWidget);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controller.rate, 1.0);
      expect(controller.position, const Duration(seconds: 85));
    });

    testWidgets('鼠标滚轮在影院模式调音、在沉浸流模式 320ms 防抖切集，且鼠标竖拖不误触亮度/音量手势', (tester) async {
      final controller = createSeededController();
      addTearDown(controller.dispose);
      await controller.setVolume(50);

      // 1. 影院模式：滚轮上下调节 playerVolume ±5%，竖拖不触发亮度/音量 HUD
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: YspPlayerSurface(
                controller: controller,
                title: '鼠标交互测试',
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final center = tester.getCenter(find.byType(YspPlayerSurface));
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      tester.binding.handlePointerEvent(mouse.addPointer(location: center));
      await tester.pump();

      // 鼠标垂直拖拽不应触发亮度或音量 HUD
      tester.binding.handlePointerEvent(mouse.down(center));
      await tester.pump();
      tester.binding.handlePointerEvent(
        mouse.move(center + const Offset(0, -120)),
      );
      await tester.pump();
      tester.binding.handlePointerEvent(mouse.up());
      await tester.pump();
      expect(find.textContaining('亮度'), findsNothing);
      expect(controller.playerVolume, 50);

      // 鼠标滚轮向上 +5%、向下 -5%
      tester.binding.handlePointerEvent(mouse.hover(center));
      await tester.pump();
      tester.binding.handlePointerEvent(mouse.scroll(const Offset(0, -120)));
      await tester.pump();
      expect(controller.playerVolume, 55);

      tester.binding.handlePointerEvent(mouse.scroll(const Offset(0, 120)));
      await tester.pump();
      expect(controller.playerVolume, 50);

      // 2. 沉浸流模式：滚轮防抖切集（320ms 内二次滚动被忽略），Ctrl+滚轮调音，鼠标双击全屏
      var prevCalls = 0;
      var nextCalls = 0;
      var fsCalls = 0;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: YspPlayerSurface(
                controller: controller,
                title: '沉浸流测试',
                immersiveOnly: true,
                wheelControlsFeed: true,
                onPreviousFeedItem: () => prevCalls++,
                onNextFeedItem: () => nextCalls++,
                onToggleFullscreen: () => fsCalls++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final feedCenter = tester.getCenter(find.byType(YspPlayerSurface));
      tester.binding.handlePointerEvent(mouse.hover(feedCenter));
      await tester.pump();

      // 连续两次下滚：第一次触发 next，100ms 内第二次被防抖忽略
      tester.binding.handlePointerEvent(mouse.scroll(const Offset(0, 120)));
      await tester.pump(const Duration(milliseconds: 100));
      tester.binding.handlePointerEvent(mouse.scroll(const Offset(0, 120)));
      await tester.pump();
      expect(nextCalls, 1);

      // 超过 320ms 后上滚：触发 prev
      await tester.pump(const Duration(milliseconds: 350));
      tester.binding.handlePointerEvent(mouse.scroll(const Offset(0, -120)));
      await tester.pump();
      expect(prevCalls, 1);

      // Ctrl + 滚轮向上：改为调节音量而不切集
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      tester.binding.handlePointerEvent(mouse.scroll(const Offset(0, -120)));
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(prevCalls, 1);
      expect(controller.playerVolume, 55);

      // 鼠标双击触发真全屏
      await tester.tapAt(feedCenter, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(feedCenter, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 350));
      expect(fsCalls, 1);
    });

    testWidgets('全屏 Esc 先退全屏、悬停底栏不自动隐藏，且顶层弹窗打开时底层不抢占快捷键', (tester) async {
      final controller = createSeededController();
      addTearDown(controller.dispose);

      var exitFsCalls = 0;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: YspPlayerSurface(
                controller: controller,
                title: '全屏与弹窗隔离测试',
                isFullscreen: true,
                onExitFullscreen: () => exitFsCalls++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 悬停到底部进度与控制栏区域，超过 3.5 秒控制栏仍保持可见
      final playButtonCenter = tester.getCenter(find.byIcon(Icons.pause_rounded));
      final mouse = TestPointer(2, PointerDeviceKind.mouse);
      tester.binding.handlePointerEvent(
        mouse.addPointer(location: playButtonCenter),
      );
      await tester.pump();
      tester.binding.handlePointerEvent(mouse.hover(playButtonCenter));
      await tester.pump(const Duration(seconds: 5));
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      // Esc 退出全屏
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(exitFsCalls, 1);

      // 打开顶层 Dialog 后，底层播放页不响应 M 键静音
      final ctx = tester.element(find.byType(YspPlayerSurface));
      showDialog<void>(
        context: ctx,
        builder: (_) => const AlertDialog(content: Text('顶层弹窗')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('顶层弹窗'), findsOneWidget);

      final mutedBeforeDialog = controller.muted;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pump();
      expect(controller.muted, mutedBeforeDialog);
    });

    testWidgets('短视频页按 W 进入迷你分栏切选其他视频后再按 W 还原时同步显示新视频画布而非旧占位图', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase.forTesting(NativeDatabase.memory());

      const items = [
        MediaItem(
          id: 'local_1',
          sourceId: 'local.device',
          title: '本地视频一',
          playStream: PlayableStream(url: '/tmp/v1.mp4'),
        ),
        MediaItem(
          id: 'local_2',
          sourceId: 'local.device',
          title: '本地视频二',
          playStream: PlayableStream(url: '/tmp/v2.mp4'),
        ),
        MediaItem(
          id: 'local_3',
          sourceId: 'local.device',
          title: '本地视频三',
          playStream: PlayableStream(url: '/tmp/v3.mp4'),
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: ShortFeedPlayerPage(
              args: ShortFeedRouteArgs(
                items: items,
                initialIndex: 0,
                isLocalFeed: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('1 / 3'), findsOneWidget);
      expect(
        tester.widget<YspPlayerSurface>(find.byType(YspPlayerSurface)).title,
        '本地视频一',
      );

      // 按 W 进入迷你分栏（先 pump 一帧启动 AnimatedContainer 动画，再推进 350ms 完成收缩让底部网格展开）
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('展开沉浸流'), findsOneWidget);

      // 在底部网格选择第 3 条视频（先确保标题滚入可视区域再点击，避免小视口下命中越界）
      final thirdVideoTitle = find.text('本地视频三').last;
      await tester.ensureVisible(thirdVideoTitle);
      await tester.pump();
      await tester.tap(thirdVideoTitle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      // 再次按 W 还原沉浸流，应直接定位到第 3 条视频并挂载 YspPlayerSurface（而非第 1 条的占位封面）
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('展开沉浸流'), findsNothing);
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.byType(YspPlayerSurface), findsOneWidget);
      expect(
        tester.widget<YspPlayerSurface>(find.byType(YspPlayerSurface)).title,
        '本地视频三',
      );
      expect(find.byType(PlayerCoverImage), findsNothing);

      // 显式卸载组件树并冲刷 Drift StreamQueryStore 清理定时器后再关闭数据库
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(db.close);
    });
  });

  group('YspPlayerSurface Phase 3 桌面播放条、右键菜单、后退侧键与宽屏弹窗测试', () {
    testWidgets('桌面端底栏静音/音量滑块、顶栏置顶/剧场按钮正常响应，且全屏隐藏触摸锁屏按钮', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = createSeededController();
      addTearDown(controller.dispose);
      await controller.setVolume(80);

      var pinCalls = 0;
      var theaterCalls = 0;
      var isFullscreen = false;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: YspPlayerSurface(
                  controller: controller,
                  title: 'Phase 3 控件测试',
                  isFullscreen: isFullscreen,
                  onToggleAlwaysOnTop: () => pinCalls++,
                  onToggleTheaterMode: () => theaterCalls++,
                  onToggleFullscreen: () =>
                      setState(() => isFullscreen = !isFullscreen),
                  onExitFullscreen: () => setState(() => isFullscreen = false),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 底栏静音按钮与音量滑块可见并可交互
      expect(find.byKey(const Key('desktop_mute_button')), findsOneWidget);
      expect(find.byKey(const Key('desktop_volume_slider')), findsOneWidget);

      await tester.tap(find.byKey(const Key('desktop_mute_button')));
      await tester.pump();
      expect(controller.muted, isTrue);

      await tester.tap(find.byKey(const Key('desktop_mute_button')));
      await tester.pump();
      expect(controller.muted, isFalse);

      // 拖动底栏音量滑块改变 playerVolume
      final sliderFinder = find.byKey(const Key('desktop_volume_slider'));
      final sliderRect = tester.getRect(sliderFinder);
      await tester.tapAt(Offset(sliderRect.left + sliderRect.width * 0.25, sliderRect.center.dy));
      await tester.pump();
      expect(controller.playerVolume, lessThan(60));

      // 顶栏置顶与剧场按钮正常触发
      expect(find.byKey(const Key('desktop_pin_button')), findsOneWidget);
      expect(find.byKey(const Key('desktop_theater_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('desktop_pin_button')));
      await tester.tap(find.byKey(const Key('desktop_theater_button')));
      await tester.pump();
      expect(pinCalls, 1);
      expect(theaterCalls, 1);

      // 切到全屏态：隐藏触摸锁屏按钮与剧场模式按钮
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);
      expect(find.byKey(const Key('desktop_theater_button')), findsNothing);
    });

    testWidgets('支持画布右键上下文菜单、鼠标后退侧键，以及宽屏下播放设置底部弹窗最大宽度收敛', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = createSeededController();
      addTearDown(controller.dispose);

      var backCalls = 0;
      var exitFsCalls = 0;
      var pinCalls = 0;
      var theaterCalls = 0;
      var isFullscreen = true;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: YspPlayerSurface(
                  controller: controller,
                  title: '右键与侧键测试',
                  isFullscreen: isFullscreen,
                  onBack: () => backCalls++,
                  onExitFullscreen: () {
                    exitFsCalls++;
                    setState(() => isFullscreen = false);
                  },
                  onToggleAlwaysOnTop: () => pinCalls++,
                  onToggleTheaterMode: () => theaterCalls++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final surfaceCenter = tester.getCenter(find.byType(YspPlayerSurface));
      final mouse = TestPointer(10, PointerDeviceKind.mouse);
      tester.binding.handlePointerEvent(
        mouse.addPointer(location: surfaceCenter),
      );
      await tester.pump();

      // 1. 全屏态按鼠标后退侧键 -> 先退出全屏，不直接离开页面
      tester.binding.handlePointerEvent(
        mouse.down(surfaceCenter, buttons: kBackMouseButton),
      );
      tester.binding.handlePointerEvent(mouse.up());
      await tester.pump();
      expect(exitFsCalls, 1);
      expect(backCalls, 0);

      // 2. 非全屏态再按鼠标后退侧键 -> 触发返回回调
      tester.binding.handlePointerEvent(
        mouse.down(surfaceCenter, buttons: kBackMouseButton),
      );
      tester.binding.handlePointerEvent(mouse.up());
      await tester.pump();
      expect(backCalls, 1);

      // 3. 右键点击画布弹出桌面上下文菜单，并点击「静音 (M)」生效
      tester.binding.handlePointerEvent(
        mouse.down(surfaceCenter, buttons: kSecondaryMouseButton),
      );
      tester.binding.handlePointerEvent(mouse.up());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('静音 (M)'), findsOneWidget);
      expect(find.text('剧场模式 (W)'), findsOneWidget);
      expect(find.text('窗口置顶 (T)'), findsOneWidget);

      await tester.tap(find.text('静音 (M)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(controller.muted, isTrue);

      // 4. 在 1280px 宽屏下打开播放设置底部弹窗，宽度收敛在 560px 以内
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(PlayerSettingsSheet), findsOneWidget);
      final sheetSize = tester.getSize(find.byType(PlayerSettingsSheet));
      expect(sheetSize.width, lessThanOrEqualTo(560.0));
    });
  });
}

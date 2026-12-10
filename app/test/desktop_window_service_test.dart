import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:yuansp_app/core/window/desktop_window_service.dart';

void main() {
  group('DesktopWindowGeometry 序列化与校验', () {
    test('正常几何信息支持 JSON 双向无损编解码', () {
      const origin = DesktopWindowGeometry(
        x: 120,
        y: 80,
        width: 1280,
        height: 800,
        isMaximized: true,
      );

      final parsed = DesktopWindowGeometry.fromJson(origin.toJson());
      expect(parsed, isNotNull);
      expect(parsed!.x, 120);
      expect(parsed.y, 80);
      expect(parsed.width, 1280);
      expect(parsed.height, 800);
      expect(parsed.isMaximized, isTrue);
      expect(parsed.rect, const Rect.fromLTWH(120, 80, 1280, 800));
    });

    test('缺失字段或非有限数值返回 null', () {
      expect(DesktopWindowGeometry.fromJson({'x': 10, 'y': 20}), isNull);
      expect(
        DesktopWindowGeometry.fromJson({
          'x': double.nan,
          'y': 20,
          'width': 1180,
          'height': 760,
        }),
        isNull,
      );
      expect(
        DesktopWindowGeometry.fromJson({
          'x': 10,
          'y': 20,
          'width': double.infinity,
          'height': 760,
        }),
        isNull,
      );
    });
  });

  group('DesktopWindowService.isGeometryVisibleOnDisplays 多屏越界保护', () {
    test('单屏内合法窗口通过校验，越界或过小窗口被拦截', () {
      const single1080p = [Size(1920, 1080)];

      expect(
        DesktopWindowService.isGeometryVisibleOnDisplays(
          const DesktopWindowGeometry(x: 100, y: 80, width: 1180, height: 760),
          single1080p,
        ),
        isTrue,
      );

      expect(
        DesktopWindowService.isGeometryVisibleOnDisplays(
          const DesktopWindowGeometry(x: 100, y: 80, width: 640, height: 480),
          single1080p,
        ),
        isFalse,
      );

      expect(
        DesktopWindowService.isGeometryVisibleOnDisplays(
          const DesktopWindowGeometry(x: 2100, y: 120, width: 1180, height: 760),
          single1080p,
        ),
        isFalse,
      );

      expect(
        DesktopWindowService.isGeometryVisibleOnDisplays(
          const DesktopWindowGeometry(x: 100, y: -120, width: 1180, height: 760),
          single1080p,
        ),
        isFalse,
      );
    });

    test('多屏环境允许左侧副屏负坐标并拦截极端越界值', () {
      const dualMonitors = [Size(1920, 1080), Size(2560, 1440)];

      expect(
        DesktopWindowService.isGeometryVisibleOnDisplays(
          const DesktopWindowGeometry(
            x: -1400,
            y: 100,
            width: 1180,
            height: 760,
          ),
          dualMonitors,
        ),
        isTrue,
      );

      expect(
        DesktopWindowService.isGeometryVisibleOnDisplays(
          const DesktopWindowGeometry(
            x: -9000,
            y: 100,
            width: 1180,
            height: 760,
          ),
          dualMonitors,
        ),
        isFalse,
      );
    });
  });

  group('DesktopWindowService.noop 安全降级', () {
    test('在无原生环境或测试环境下所有操作均安全空实现且不抛异常', () async {
      final service = DesktopWindowService.noop();
      expect(service.isSupported, isFalse);

      await service.initialize();
      service.setFullScreen(true);
      service.toggleFullScreen();
      service.exitFullScreenIfNeeded();
      service.setAlwaysOnTop(true);
      service.toggleAlwaysOnTop();
      service.setTitle('测试窗口');
      service.setPlayingTitle('示例影片', episodeTitle: '第01集');
      service.resetTitle();

      expect(service.isFullScreen.value, isFalse);
      expect(service.isAlwaysOnTop.value, isFalse);

      service.dispose();
    });
  });
}

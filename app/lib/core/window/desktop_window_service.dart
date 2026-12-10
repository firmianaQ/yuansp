import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面端主窗口持久化几何信息模型（逻辑像素坐标与最大化状态）。
class DesktopWindowGeometry {
  const DesktopWindowGeometry({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.isMaximized = false,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final bool isMaximized;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  DesktopWindowGeometry copyWith({
    double? x,
    double? y,
    double? width,
    double? height,
    bool? isMaximized,
  }) {
    return DesktopWindowGeometry(
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      isMaximized: isMaximized ?? this.isMaximized,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'x': x,
      'y': y,
      'width': width,
      'height': height,
      'isMaximized': isMaximized,
    };
  }

  static DesktopWindowGeometry? fromJson(Map<String, dynamic> json) {
    final x = (json['x'] as num?)?.toDouble();
    final y = (json['y'] as num?)?.toDouble();
    final width = (json['width'] as num?)?.toDouble();
    final height = (json['height'] as num?)?.toDouble();
    if (x == null || y == null || width == null || height == null) {
      return null;
    }
    if (!x.isFinite || !y.isFinite || !width.isFinite || !height.isFinite) {
      return null;
    }
    return DesktopWindowGeometry(
      x: x,
      y: y,
      width: width,
      height: height,
      isMaximized: (json['isMaximized'] as bool?) ?? false,
    );
  }
}

/// 桌面端（Windows / macOS / Linux）原生窗口生命周期与状态服务。
///
/// 基于 `window_manager 0.7.x` 原生 `Window` / `WindowManager` API 实现，
/// 统一封装真全屏、窗口置顶、动态标题与窗口几何记忆；在移动端、Web 或测试环境自动安全空实现。
class DesktopWindowService {
  DesktopWindowService({bool? enableNative})
      : _enableNative = enableNative ?? isDesktopPlatform;

  /// 无原生窗口交互的空实现（供测试环境与非桌面平台降级使用）。
  DesktopWindowService.noop() : _enableNative = false;

  static const String defaultTitle = '猿视频 · YuanSP';
  static const double _defaultWidth = 1180;
  static const double _defaultHeight = 760;
  static const Size defaultSize = Size(_defaultWidth, _defaultHeight);
  static const Size minimumSize = Size(800, 560);
  static const String _prefsKey = 'yuansp_desktop_window_state_v1';

  /// 当前运行平台是否为桌面端（Windows / macOS / Linux）。
  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  final bool _enableNative;
  final ValueNotifier<bool> isFullScreen = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isAlwaysOnTop = ValueNotifier<bool>(false);

  Window? _window;
  ListenerId? _listenerId;
  Timer? _persistTimer;
  DesktopWindowGeometry? _lastNormalGeometry;
  bool _initialized = false;
  bool _disposed = false;

  /// 当前实例是否启用了桌面原生窗口控制能力。
  bool get isSupported => _enableNative;

  /// 校验持久化窗口几何是否合理且可见于当前显示器列表。
  @visibleForTesting
  static bool isGeometryVisibleOnDisplays(
    DesktopWindowGeometry geometry,
    List<Size> displayLogicalSizes,
  ) {
    if (!geometry.x.isFinite ||
        !geometry.y.isFinite ||
        !geometry.width.isFinite ||
        !geometry.height.isFinite) {
      return false;
    }
    if (geometry.width < minimumSize.width ||
        geometry.height < minimumSize.height ||
        geometry.width > 7680 ||
        geometry.height > 4320) {
      return false;
    }

    if (displayLogicalSizes.isEmpty) {
      return geometry.x >= -200 &&
          geometry.y >= -40 &&
          geometry.x <= 4096 &&
          geometry.y <= 2560;
    }

    if (displayLogicalSizes.length == 1) {
      final screen = displayLogicalSizes.first;
      if (screen.width <= 0 || screen.height <= 0) return false;
      final screenRect = Rect.fromLTWH(0, 0, screen.width, screen.height);
      final overlap = geometry.rect.intersect(screenRect);
      final minVisibleW = math.min(160.0, geometry.width * 0.25);
      final minVisibleH = math.min(80.0, geometry.height * 0.25);
      return overlap.width >= minVisibleW &&
          overlap.height >= minVisibleH &&
          geometry.y >= -20;
    }

    var totalW = 0.0;
    var maxH = 0.0;
    for (final s in displayLogicalSizes) {
      totalW += s.width;
      if (s.height > maxH) maxH = s.height;
    }
    if (totalW <= 0 || maxH <= 0) return false;
    return geometry.x >= -totalW &&
        geometry.x <= totalW &&
        geometry.y >= -maxH &&
        geometry.y <= maxH * 1.5;
  }

  /// 初始化桌面主窗口属性、恢复上次几何位置并挂载原生事件监听。
  Future<void> initialize() async {
    if (!_enableNative || _initialized || _disposed) return;
    _initialized = true;

    final saved = await _loadSavedGeometry();
    final appliedEarly = _applyInitialWindowConfig(saved);

    // 等首帧绘制完成后再确保窗口可见与获焦，避免启动期白屏闪烁
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      if (!appliedEarly) {
        _applyInitialWindowConfig(saved);
      }
      final window = _ensureWindow();
      if (window == null) return;
      try {
        if (!window.isVisible) {
          window.show();
        }
        window.focus();
      } on Object catch (_) {
        // 忽略窗口聚焦瞬态异常
      }
    });
  }

  bool _applyInitialWindowConfig(DesktopWindowGeometry? saved) {
    final window = _ensureWindow();
    if (window == null) return false;

    try {
      window.title = defaultTitle;
      window.minimumSize = minimumSize.toNative();

      final displays = _currentDisplayLogicalSizes();
      if (saved != null && isGeometryVisibleOnDisplays(saved, displays)) {
        _lastNormalGeometry = saved.copyWith(isMaximized: false);
        window.bounds = saved.rect.toNative();
        if (saved.isMaximized) {
          window.maximize();
        }
      } else {
        window.setSize(defaultSize.toNative(), false);
        window.center();
        final centered = window.bounds.toRect();
        if (centered.width >= minimumSize.width &&
            centered.height >= minimumSize.height) {
          _lastNormalGeometry = DesktopWindowGeometry(
            x: centered.left,
            y: centered.top,
            width: centered.width,
            height: centered.height,
          );
        }
      }
      return true;
    } on Object catch (_) {
      return false;
    }
  }

  /// 进入或退出系统级真全屏模式。
  void setFullScreen(bool enabled) {
    if (!_enableNative || _disposed) return;
    final window = _ensureWindow();
    if (window == null) return;
    try {
      if (window.isFullScreen != enabled) {
        window.isFullScreen = enabled;
      }
      if (isFullScreen.value != enabled) {
        isFullScreen.value = enabled;
      }
    } on Object catch (_) {
      // 忽略平台原生异常
    }
  }

  /// 切换系统级真全屏模式。
  void toggleFullScreen() {
    setFullScreen(!isFullScreen.value);
  }

  /// 若当前处于真全屏则自动退出（常用于离开播放页时的状态兜底）。
  void exitFullScreenIfNeeded() {
    if (!_enableNative || _disposed) return;
    if (isFullScreen.value) {
      setFullScreen(false);
      return;
    }
    final window = _window;
    if (window == null) return;
    try {
      if (window.isFullScreen) {
        window.isFullScreen = false;
      }
    } on Object catch (_) {
      // 忽略平台原生异常
    }
  }

  /// 设置或取消窗口置顶（Always on Top）。
  void setAlwaysOnTop(bool enabled) {
    if (!_enableNative || _disposed) return;
    final window = _ensureWindow();
    if (window == null) return;
    try {
      if (window.isAlwaysOnTop != enabled) {
        window.isAlwaysOnTop = enabled;
      }
      if (isAlwaysOnTop.value != enabled) {
        isAlwaysOnTop.value = enabled;
      }
    } on Object catch (_) {
      // 忽略平台原生异常
    }
  }

  /// 切换窗口置顶状态。
  void toggleAlwaysOnTop() {
    setAlwaysOnTop(!isAlwaysOnTop.value);
  }

  /// 更新原生窗口标题栏文案。
  void setTitle(String title) {
    if (!_enableNative || _disposed) return;
    final window = _ensureWindow();
    if (window == null) return;
    final safe = title.trim().isEmpty ? defaultTitle : title.trim();
    try {
      if (window.title != safe) {
        window.title = safe;
      }
    } on Object catch (_) {
      // 忽略平台原生异常
    }
  }

  /// 设置当前播放影片对应的动态窗口标题。
  void setPlayingTitle(String mediaTitle, {String? episodeTitle}) {
    final base = mediaTitle.trim();
    if (base.isEmpty) {
      resetTitle();
      return;
    }
    final ep = episodeTitle?.trim() ?? '';
    final formatted = ep.isEmpty || ep == base ? base : '$base · $ep';
    setTitle('$formatted - $defaultTitle');
  }

  /// 还原默认应用窗口标题。
  void resetTitle() {
    setTitle(defaultTitle);
  }

  /// 释放事件监听与定时器资源。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _persistTimer?.cancel();
    _persistTimer = null;
    final listenerId = _listenerId;
    final window = _window;
    _listenerId = null;
    if (listenerId != null && window != null) {
      try {
        window.removeListener(listenerId);
      } on Object catch (_) {
        // 忽略释放阶段的原生句柄异常
      }
    }
    isFullScreen.dispose();
    isAlwaysOnTop.dispose();
  }

  Window? _ensureWindow() {
    if (!_enableNative || _disposed) return null;
    if (_window != null) return _window;
    try {
      var resolved = WindowManager.instance.getCurrent();
      if (resolved == null) {
        final all = WindowManager.instance.getAll();
        if (all.isNotEmpty) {
          resolved = all.first;
        }
      }
      if (resolved != null) {
        _attachWindow(resolved);
      }
      return resolved;
    } on Object catch (_) {
      return null;
    }
  }

  void _attachWindow(Window window) {
    _window = window;
    try {
      isFullScreen.value = window.isFullScreen;
      isAlwaysOnTop.value = window.isAlwaysOnTop;
      _listenerId = window.addListener(_onWindowEvent);
    } on Object catch (_) {
      // 忽略事件订阅失败
    }
  }

  void _onWindowEvent(WindowEvent event) {
    if (_disposed) return;
    switch (event) {
      case WindowEnteredFullScreenEvent():
        if (!isFullScreen.value) {
          isFullScreen.value = true;
        }
      case WindowExitedFullScreenEvent():
        if (isFullScreen.value) {
          isFullScreen.value = false;
        }
      case WindowPropertyChangedEvent():
        if (event.property == WindowProperty.alwaysOnTop) {
          try {
            final top = _window?.isAlwaysOnTop;
            if (top != null && isAlwaysOnTop.value != top) {
              isAlwaysOnTop.value = top;
            }
          } on Object catch (_) {
            // 忽略读取属性失败
          }
        }
      case WindowMovedEvent():
      case WindowResizedEvent():
      case WindowMaximizedEvent():
      case WindowRestoredEvent():
        _schedulePersistGeometry();
      default:
        break;
    }
  }

  void _schedulePersistGeometry() {
    if (!_enableNative || _disposed) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 400), _persistGeometryNow);
  }

  Future<void> _persistGeometryNow() async {
    if (!_enableNative || _disposed) return;
    final window = _window;
    if (window == null) return;

    DesktopWindowGeometry? toSave;
    try {
      if (window.isFullScreen || window.isMinimized) {
        return;
      }
      if (window.isMaximized) {
        final base = _lastNormalGeometry ??
            const DesktopWindowGeometry(
              x: 0,
              y: 0,
              width: _defaultWidth,
              height: _defaultHeight,
            );
        toSave = base.copyWith(isMaximized: true);
      } else {
        final rect = window.bounds.toRect();
        if (rect.width >= minimumSize.width &&
            rect.height >= minimumSize.height) {
          final normal = DesktopWindowGeometry(
            x: rect.left,
            y: rect.top,
            width: rect.width,
            height: rect.height,
            isMaximized: false,
          );
          _lastNormalGeometry = normal;
          toSave = normal;
        }
      }
    } on Object catch (_) {
      return;
    }

    if (toSave == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(toSave.toJson()));
    } on Object catch (_) {
      // 忽略本地偏好写入异常
    }
  }

  Future<DesktopWindowGeometry?> _loadSavedGeometry() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return DesktopWindowGeometry.fromJson(decoded);
      }
    } on Object catch (_) {
      // 忽略损坏配置，安全回退默认居中尺寸
    }
    return null;
  }

  List<Size> _currentDisplayLogicalSizes() {
    try {
      return WidgetsBinding.instance.platformDispatcher.displays
          .map((d) {
            final dpr = d.devicePixelRatio > 0 ? d.devicePixelRatio : 1.0;
            return Size(d.size.width / dpr, d.size.height / dpr);
          })
          .toList(growable: false);
    } on Object catch (_) {
      return const [];
    }
  }
}

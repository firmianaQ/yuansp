import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 猿视频全局偏好设置模型（纯本地持久化，不依赖后端云控）。
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.longPressSpeed = 3.0,
    this.swipeSeekSensitivitySec = 60,
    this.enablePortraitSwipeSeek = true,
    this.autoPlayNext = true,
    this.windowsSeriesLegacyKeys = false,
    this.loopPlay = false,
    this.defaultSkipIntroSec = 0,
    this.defaultSkipOutroSec = 0,
    this.autoUseOfflineCache = true,
    this.danmakuEnabled = true,
    this.danmakuOpacity = 0.85,
    this.danmakuFontSize = 16.0,
    this.danmakuAreaRatio = 0.5,
    this.maxConcurrentDownloads = 3,
    this.githubMirrorPrefix = '',
    this.customMirrors = const [
      'https://mirror.ghproxy.com/',
      'https://ghfast.top/',
    ],
    this.githubReleaseRepo = '',
    this.githubToken = '',
    this.showHiddenSources = false,
    this.preferShortCoverFit = false,
    this.allowLanProxy = true,
  });

  /// 外观主题模式（跟随系统 / 浅色 / 深色）。
  final ThemeMode themeMode;

  /// 长按快进倍率（0.5 ~ 5.0）。
  final double longPressSpeed;

  /// 横向滑屏调进度灵敏度（滑满屏跨度秒数：30 / 60 / 180）。
  final int swipeSeekSensitivitySec;

  /// 是否允许竖屏播放时左右滑屏调节进度。
  final bool enablePortraitSwipeSeek;

  /// 播完是否自动连播下一集。
  final bool autoPlayNext;

  /// Windows 长剧播放器沿用五秒跳转及旧快捷键。
  final bool windowsSeriesLegacyKeys;

  /// 是否开启单集循环播放。
  final bool loopPlay;

  /// 默认自动跳过片头秒数。
  final int defaultSkipIntroSec;

  /// 默认自动跳过片尾秒数。
  final int defaultSkipOutroSec;

  /// 是否优先使用已完成的本地离线缓存起播。
  final bool autoUseOfflineCache;

  /// 是否启用弹幕叠加层。
  final bool danmakuEnabled;

  /// 弹幕透明度（0.2 ~ 1.0）。
  final double danmakuOpacity;

  /// 弹幕字号。
  final double danmakuFontSize;

  /// 弹幕最大占屏高度比例（0.25 / 0.5 / 0.75 / 1.0）。
  final double danmakuAreaRatio;

  /// 离线下载最大并发数（1 ~ 8）。
  final int maxConcurrentDownloads;

  /// 当前首选 GitHub 加速镜像前缀（空字符串代表直连 GitHub）。
  final String githubMirrorPrefix;

  /// 备选 GitHub 镜像列表。
  final List<String> customMirrors;

  /// 用于检查软件更新的 GitHub 仓库（格式：owner/repo）。
  final String githubReleaseRepo;

  /// 可选 GitHub Personal Access Token（仅在直连官方 GitHub 域访问私有源仓库时附带）。
  final String githubToken;

  /// 是否在界面显示已隐藏的私密源（默认每次重启不自动显示，长按触发）。
  final bool showHiddenSources;

  /// 短视频播放器默认画面是否铺满裁切（false 为完整适应黑边）。
  final bool preferShortCoverFit;

  /// 是否允许同局域网设备访问本地媒体代理（用于 DLNA 投屏与局域网播放器播放解密/防盗链流）。
  final bool allowLanProxy;

  AppSettings copyWith({
    ThemeMode? themeMode,
    double? longPressSpeed,
    int? swipeSeekSensitivitySec,
    bool? enablePortraitSwipeSeek,
    bool? autoPlayNext,
    bool? windowsSeriesLegacyKeys,
    bool? loopPlay,
    int? defaultSkipIntroSec,
    int? defaultSkipOutroSec,
    bool? autoUseOfflineCache,
    bool? danmakuEnabled,
    double? danmakuOpacity,
    double? danmakuFontSize,
    double? danmakuAreaRatio,
    int? maxConcurrentDownloads,
    String? githubMirrorPrefix,
    List<String>? customMirrors,
    String? githubReleaseRepo,
    String? githubToken,
    bool? showHiddenSources,
    bool? preferShortCoverFit,
    bool? allowLanProxy,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      longPressSpeed: longPressSpeed ?? this.longPressSpeed,
      swipeSeekSensitivitySec:
          swipeSeekSensitivitySec ?? this.swipeSeekSensitivitySec,
      enablePortraitSwipeSeek:
          enablePortraitSwipeSeek ?? this.enablePortraitSwipeSeek,
      autoPlayNext: autoPlayNext ?? this.autoPlayNext,
      windowsSeriesLegacyKeys: windowsSeriesLegacyKeys ?? this.windowsSeriesLegacyKeys,
      loopPlay: loopPlay ?? this.loopPlay,
      defaultSkipIntroSec: defaultSkipIntroSec ?? this.defaultSkipIntroSec,
      defaultSkipOutroSec: defaultSkipOutroSec ?? this.defaultSkipOutroSec,
      autoUseOfflineCache: autoUseOfflineCache ?? this.autoUseOfflineCache,
      danmakuEnabled: danmakuEnabled ?? this.danmakuEnabled,
      danmakuOpacity: danmakuOpacity ?? this.danmakuOpacity,
      danmakuFontSize: danmakuFontSize ?? this.danmakuFontSize,
      danmakuAreaRatio: danmakuAreaRatio ?? this.danmakuAreaRatio,
      maxConcurrentDownloads:
          maxConcurrentDownloads ?? this.maxConcurrentDownloads,
      githubMirrorPrefix: githubMirrorPrefix ?? this.githubMirrorPrefix,
      customMirrors: customMirrors ?? this.customMirrors,
      githubReleaseRepo: githubReleaseRepo ?? this.githubReleaseRepo,
      githubToken: githubToken ?? this.githubToken,
      showHiddenSources: showHiddenSources ?? this.showHiddenSources,
      preferShortCoverFit: preferShortCoverFit ?? this.preferShortCoverFit,
      allowLanProxy: allowLanProxy ?? this.allowLanProxy,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'themeMode': themeMode.name,
      'longPressSpeed': longPressSpeed,
      'swipeSeekSensitivitySec': swipeSeekSensitivitySec,
      'enablePortraitSwipeSeek': enablePortraitSwipeSeek,
      'autoPlayNext': autoPlayNext,
      'windowsSeriesLegacyKeys': windowsSeriesLegacyKeys,
      'loopPlay': loopPlay,
      'defaultSkipIntroSec': defaultSkipIntroSec,
      'defaultSkipOutroSec': defaultSkipOutroSec,
      'autoUseOfflineCache': autoUseOfflineCache,
      'danmakuEnabled': danmakuEnabled,
      'danmakuOpacity': danmakuOpacity,
      'danmakuFontSize': danmakuFontSize,
      'danmakuAreaRatio': danmakuAreaRatio,
      'maxConcurrentDownloads': maxConcurrentDownloads,
      'githubMirrorPrefix': githubMirrorPrefix,
      'customMirrors': customMirrors,
      'githubReleaseRepo': githubReleaseRepo,
      'githubToken': githubToken,
      'preferShortCoverFit': preferShortCoverFit,
      'allowLanProxy': allowLanProxy,
    };
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final themeStr = (json['themeMode'] as String?) ?? 'system';
    final themeMode = switch (themeStr) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final rawMirrors = json['customMirrors'];
    final mirrors = rawMirrors is List
        ? rawMirrors.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const [
            'https://mirror.ghproxy.com/',
            'https://ghfast.top/',
          ];

    return AppSettings(
      themeMode: themeMode,
      longPressSpeed: (json['longPressSpeed'] as num?)?.toDouble() ?? 3.0,
      swipeSeekSensitivitySec:
          (json['swipeSeekSensitivitySec'] as num?)?.toInt() ?? 60,
      enablePortraitSwipeSeek:
          (json['enablePortraitSwipeSeek'] as bool?) ?? true,
      autoPlayNext: (json['autoPlayNext'] as bool?) ?? true,
      windowsSeriesLegacyKeys: (json['windowsSeriesLegacyKeys'] as bool?) ?? false,
      loopPlay: (json['loopPlay'] as bool?) ?? false,
      defaultSkipIntroSec:
          (json['defaultSkipIntroSec'] as num?)?.toInt() ?? 0,
      defaultSkipOutroSec:
          (json['defaultSkipOutroSec'] as num?)?.toInt() ?? 0,
      autoUseOfflineCache: (json['autoUseOfflineCache'] as bool?) ?? true,
      danmakuEnabled: (json['danmakuEnabled'] as bool?) ?? true,
      danmakuOpacity: (json['danmakuOpacity'] as num?)?.toDouble() ?? 0.85,
      danmakuFontSize: (json['danmakuFontSize'] as num?)?.toDouble() ?? 16.0,
      danmakuAreaRatio: (json['danmakuAreaRatio'] as num?)?.toDouble() ?? 0.5,
      maxConcurrentDownloads:
          (json['maxConcurrentDownloads'] as num?)?.toInt() ?? 3,
      githubMirrorPrefix: (json['githubMirrorPrefix'] as String?) ?? '',
      customMirrors: mirrors,
      githubReleaseRepo: (json['githubReleaseRepo'] as String?) ?? '',
      githubToken: (json['githubToken'] as String?) ?? '',
      preferShortCoverFit: (json['preferShortCoverFit'] as bool?) ?? false,
      allowLanProxy: (json['allowLanProxy'] as bool?) ?? true,
    );
  }
}

/// 偏好设置状态管理器（基于 Riverpod AsyncNotifier）。
class AppSettingsNotifier extends AsyncNotifier<AppSettings> {
  static const String _prefsKey = 'yuansp_app_settings_v2';

  @override
  Future<AppSettings> build() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) {
      return const AppSettings();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AppSettings.fromJson(decoded);
      }
    } catch (_) {
      // 忽略损坏的旧配置，自动安全回退默认值
    }
    return const AppSettings();
  }

  /// 更新并立即持久化偏好设置。
  Future<void> updateSettings(AppSettings Function(AppSettings current) updater) async {
    final current = state.value ?? const AppSettings();
    final next = updater(current);
    state = AsyncData(next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(next.toJson()));
  }

  /// 仅切换内存态的“临时显示隐藏源”彩蛋开关（重启自动恢复隐藏）。
  void toggleHiddenSourcesVisible() {
    final current = state.value ?? const AppSettings();
    state = AsyncData(
      current.copyWith(showHiddenSources: !current.showHiddenSources),
    );
  }
}

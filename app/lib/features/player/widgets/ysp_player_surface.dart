import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:path/path.dart' as p;
import 'package:screen_brightness/screen_brightness.dart';
import 'package:video_player/video_player.dart' as vp;
import 'package:volume_controller/volume_controller.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/window/desktop_window_service.dart';
import 'danmaku_overlay.dart';
import 'dlna_cast_sheet.dart';
import 'player_settings_sheet.dart';

/// 猿视频全能播放器状态控制器，封装双内核（移动端优先官方 Media3/AVPlayer，复杂格式与桌面端由 libmpv 承接）与业务逻辑。
class YspPlayerController extends ChangeNotifier {
  YspPlayerController({
    AppSettings? initialSettings,
    this.onToast,
    this.onEpisodeEndAutoNext,
    this.windowsSeriesRecovery = false,
  }) {
    if (initialSettings != null) {
      _skipIntroSec = initialSettings.defaultSkipIntroSec;
      _skipOutroSec = initialSettings.defaultSkipOutroSec;
      _loopPlay = initialSettings.loopPlay;
      _autoPlayNext = initialSettings.autoPlayNext;
      _danmakuEnabled = initialSettings.danmakuEnabled;
      _danmakuOpacity = initialSettings.danmakuOpacity;
      _danmakuFontSize = initialSettings.danmakuFontSize;
      _danmakuAreaRatio = initialSettings.danmakuAreaRatio;
    }
    _initEngine();
  }

  /// 触发轻提示回调。
  void Function(String message)? onToast;

  /// 当播放结束或触发跳过片尾时，请求切换下一集的回调。
  VoidCallback? onEpisodeEndAutoNext;

  /// A successful decoder fallback must not prevent Windows series progress
  /// from being shown or saved. Keep legacy playback unchanged elsewhere.
  final bool windowsSeriesRecovery;
  bool _confirmedPlayback = false;
  Duration _lastTransportPosition = Duration.zero;
  Duration? _confirmExactStartPosition;
  LocalMediaProxyServer? _lastProxyServer;
  final Set<int> _failedStreamIndices = <int>{};
  Timer? _codecFallbackTimer;

  mk.Player? _player;
  mkv.VideoController? _videoController;
  vp.VideoPlayerController? _vpController;
  bool _engineReady = false;
  bool _usingNativePlayer = false;
  int _openSeq = 0;
  bool _disposed = false;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _sleepTimer;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  bool _playing = false;
  bool _buffering = false;
  bool _completed = false;
  double _rate = 1.0;
  double _playerVolume = 100.0;
  bool _muted = false;
  double _volumeBeforeMute = 100.0;

  PlayerAspectMode _aspectMode = PlayerAspectMode.contain;
  int _skipIntroSec = 0;
  int _skipOutroSec = 0;
  bool _loopPlay = false;
  bool _autoPlayNext = true;
  SleepTimerPreset _sleepPreset = SleepTimerPreset.off;
  Duration? _sleepRemaining;

  bool _danmakuEnabled = true;
  double _danmakuOpacity = 0.85;
  double _danmakuFontSize = 16.0;
  double _danmakuAreaRatio = 0.5;
  List<DanmakuItem> _danmakuItems = const [];

  PlayableStream? _rootStream;
  List<PlayableStream> _availableStreams = const [];
  int _selectedStreamIndex = 0;
  int _selectedSubtitleIndex = -1;
  bool _usingLocalCache = false;
  String? _errorMessage;

  Duration? _pendingSeek;
  bool _pendingSeekIsExact = false;
  bool _pendingSkipIntro = false;
  bool _outroTriggeredForCurrent = false;
  bool _completionNotified = false;

  /// 原生 media_kit 视频控制器（供桌面端与降级场景渲染）。
  mkv.VideoController? get videoController => _videoController;

  /// 官方 video_player 原生控制器（Android Media3 / iOS AVPlayer 首选渲染器）。
  vp.VideoPlayerController? get nativeVideoController => _vpController;

  /// 当前是否正在使用移动端原生播放器内核。
  bool get usingNativePlayer => _usingNativePlayer;

  /// 内核是否成功初始化。
  bool get isEngineReady => _usingNativePlayer || _engineReady;

  /// 当前播放进度。
  Duration get position => _position;

  /// 视频总时长。
  Duration get duration => _duration;

  /// Avoid replacing a valid resume position before the backend applies it.
  bool get hasPendingStartPosition =>
      _pendingSeek != null || _confirmExactStartPosition != null;

  bool get hasConfirmedPlayback => _confirmedPlayback;

  /// 已缓冲位置。
  Duration get buffer => _buffer;

  /// 是否处于播放状态。
  bool get playing => _playing;

  /// 是否正在缓冲加载。
  bool get buffering => _buffering;

  /// 当前是否播放完成。
  bool get completed => _completed;

  /// 当前倍速。
  double get rate => _rate;

  /// 播放器内部音量（0 ~ 100）。
  double get playerVolume => _playerVolume;

  /// 是否静音。
  bool get muted => _muted;

  /// 当前画面比例模式。
  PlayerAspectMode get aspectMode => _aspectMode;

  /// 跳过片头秒数。
  int get skipIntroSec => _skipIntroSec;

  /// 跳过片尾秒数。
  int get skipOutroSec => _skipOutroSec;

  /// 单集循环标志。
  bool get loopPlay => _loopPlay;

  /// 自动连播标志。
  bool get autoPlayNext => _autoPlayNext;

  /// 定时关闭预设。
  SleepTimerPreset get sleepPreset => _sleepPreset;

  /// 定时关闭剩余倒计时。
  Duration? get sleepRemaining => _sleepRemaining;

  /// 是否开启弹幕。
  bool get danmakuEnabled => _danmakuEnabled;

  /// 弹幕透明度。
  double get danmakuOpacity => _danmakuOpacity;

  /// 弹幕字号。
  double get danmakuFontSize => _danmakuFontSize;

  /// 弹幕占屏比例。
  double get danmakuAreaRatio => _danmakuAreaRatio;

  /// 当前装载的弹幕数据。
  List<DanmakuItem> get danmakuItems => _danmakuItems;

  /// 当前实际播放流。
  PlayableStream? get activeStream {
    if (_availableStreams.isEmpty) return _rootStream;
    return _availableStreams[_selectedStreamIndex.clamp(0, _availableStreams.length - 1)];
  }

  /// 可选清晰度流列表。
  List<PlayableStream> get availableStreams => _availableStreams;

  /// 当前选中的清晰度索引。
  int get selectedStreamIndex => _selectedStreamIndex;

  /// 当前选中的字幕索引（-1 表示关闭）。
  int get selectedSubtitleIndex => _selectedSubtitleIndex;

  /// 是否命中本地离线缓存起播。
  bool get usingLocalCache => _usingLocalCache;

  /// 错误提示信息。
  String? get errorMessage => _errorMessage;

  void _initEngine() {
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      // 移动端默认优先使用系统原生 Media3 / AVPlayer 内核，按需再惰性初始化 libmpv 降级内核
      _usingNativePlayer = true;
      return;
    }
    _ensureMediaKitReady();
  }

  /// 按需初始化 libmpv（media_kit）备选与桌面端播放内核。
  void _ensureMediaKitReady() {
    if (_engineReady && _player != null && _videoController != null) return;
    try {
      final player = mk.Player(
        configuration: const mk.PlayerConfiguration(title: 'YuanSP'),
      );
      final controller = mkv.VideoController(player);
      _player = player;
      _videoController = controller;
      _engineReady = true;
      _attachListeners(player);
    } catch (e) {
      // 在无原生 libmpv 的测试或受限环境下自动降级，避免页面崩溃
      _engineReady = false;
      _errorMessage = '播放器内核暂不可用（$e）';
    }
  }

  void _attachListeners(mk.Player player) {
    _subs.add(
      player.stream.position.listen((pos) {
        if (windowsSeriesRecovery) {
          final pending = _confirmExactStartPosition;
          if (pending != null &&
              (pos - pending).abs() <= const Duration(milliseconds: 750)) {
            _confirmExactStartPosition = null;
          }
          final advancing = pos > _lastTransportPosition;
          _lastTransportPosition = pos;
          // mpv also sends software-fallback warnings via stream.error.
          // Advance on the actual engine clock, not the optimistic UI seek.
          if (advancing && _playing && _duration > Duration.zero &&
              pos > Duration.zero && _confirmExactStartPosition == null) {
            _confirmedPlayback = true;
            _codecFallbackTimer?.cancel();
            _errorMessage = null;
          }
        }
        _position = pos;
        _handlePositionAutomation(pos);
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.duration.listen((dur) {
        _duration = dur;
        _tryExecutePendingStartSeek();
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.buffer.listen((buf) {
        _buffer = buf;
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.playing.listen((val) {
        _playing = val;
        _syncWakelock(val);
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.buffering.listen((val) {
        _buffering = val;
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.completed.listen((val) {
        _completed = val;
        if (val && !_completionNotified) {
          _completionNotified = true;
          _handleMediaCompleted();
        }
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.rate.listen((r) {
        _rate = r;
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.volume.listen((v) {
        _playerVolume = v;
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.error.listen((err) {
        final trimmed = err.trim();
        if (trimmed.isEmpty) return;
        final isCodecFailure = trimmed.contains(
          'Failed to initialize a decoder for codec',
        );
        if (isCodecFailure) {
          // If playback is already advancing, ignore non-fatal auxiliary track warnings.
          if (_confirmedPlayback ||
              (_playing && _position > const Duration(milliseconds: 500))) {
            return;
          }
          final nextIdx = _findNextUntriedStreamIndex();
          if (nextIdx != null) {
            _failedStreamIndices.add(_selectedStreamIndex);
            _codecFallbackTimer?.cancel();
            _codecFallbackTimer = Timer(const Duration(milliseconds: 450), () {
              if (_disposed ||
                  _confirmedPlayback ||
                  (_playing && _position > const Duration(milliseconds: 500))) {
                return;
              }
              final nextQuality =
                  _availableStreams[nextIdx].quality ?? '备用清晰度';
              onToast?.call('当前清晰度编码暂不支持，已自动切换至 $nextQuality');
              unawaited(
                switchQuality(nextIdx, proxyServer: _lastProxyServer),
              );
            });
            return;
          }
          _errorMessage =
              '当前视频编码暂不被播放器内核支持（常见于 H.266/ByteVC2 流），请切换其他清晰度或线路';
          _safeNotify();
          return;
        }
        _errorMessage = trimmed;
        _safeNotify();
      }),
    );
    _subs.add(
      player.stream.log.listen((log) {
        if (kDebugMode &&
            (log.level == 'error' ||
                log.level == 'warn' ||
                log.level == 'fatal')) {
          debugPrint('media_kit[${log.level}] ${log.prefix}: ${log.text}');
        }
      }),
    );
  }

  void _syncWakelock(bool active) {
    if (kIsWeb) return;
    try {
      final future = active ? WakelockPlus.enable() : WakelockPlus.disable();
      unawaited(future.catchError((Object _) {}));
    } catch (_) {
      // 忽略桌面或测试环境未实现常亮插件的异常
    }
  }

  void _tryExecutePendingStartSeek() {
    if (!isEngineReady) return;
    if (_duration <= Duration.zero) return;

    if (_pendingSeek != null) {
      final target = _pendingSeek!;
      final exact = _pendingSeekIsExact;
      _pendingSeek = null;
      _pendingSeekIsExact = false;
      _pendingSkipIntro = false;
      if (exact || target < _duration - const Duration(seconds: 2)) {
        if (exact && windowsSeriesRecovery) {
          _confirmExactStartPosition = target > _duration ? _duration : target;
        }
        seek(target);
      }
      return;
    }

    if (_pendingSkipIntro) {
      _pendingSkipIntro = false;
      if (_skipIntroSec > 0 && _duration.inSeconds > _skipIntroSec + 5) {
        final target = Duration(seconds: _skipIntroSec);
        seek(target);
        onToast?.call('已自动跳过片头 $_skipIntroSec 秒');
      }
    }
  }

  void _handlePositionAutomation(Duration pos) {
    if (_skipOutroSec <= 0 || _duration <= Duration.zero) return;
    if (_outroTriggeredForCurrent || _loopPlay) return;
    if (_duration.inSeconds <= _skipOutroSec + 10) return;

    final remaining = _duration - pos;
    if (remaining <= Duration(seconds: _skipOutroSec) &&
        remaining > Duration.zero) {
      _outroTriggeredForCurrent = true;
      if (_sleepPreset == SleepTimerPreset.afterCurrent) {
        pause();
        _sleepPreset = SleepTimerPreset.off;
        onToast?.call('定时关闭：已为您播完本集并暂停');
        return;
      }
      if (_autoPlayNext && onEpisodeEndAutoNext != null) {
        onToast?.call('即将跳过片尾，自动切换下一集');
        onEpisodeEndAutoNext!.call();
      }
    }
  }

  void _handleMediaCompleted() {
    if (_sleepPreset == SleepTimerPreset.afterCurrent) {
      _sleepPreset = SleepTimerPreset.off;
      onToast?.call('定时关闭：本集已播完');
      return;
    }
    if (!_loopPlay &&
        !_outroTriggeredForCurrent &&
        _autoPlayNext &&
        onEpisodeEndAutoNext != null) {
      onEpisodeEndAutoNext!.call();
    }
  }

  int? _findNextUntriedStreamIndex() {
    if (_availableStreams.length <= 1) return null;
    for (var i = _selectedStreamIndex + 1; i < _availableStreams.length; i++) {
      if (!_failedStreamIndices.contains(i)) return i;
    }
    for (var i = 0; i < _selectedStreamIndex; i++) {
      if (!_failedStreamIndices.contains(i)) return i;
    }
    return null;
  }

  /// 打开并播放流媒体（自动校验离线缓存、反代解密与自定义请求头）。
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
    _rootStream = stream;
    _lastProxyServer = proxyServer;
    _failedStreamIndices.clear();
    _codecFallbackTimer?.cancel();
    _availableStreams = [stream, ...stream.alternatives];
    _selectedStreamIndex =
        streamIndex.clamp(0, _availableStreams.length - 1);
    _selectedSubtitleIndex = -1;
    _danmakuItems = danmaku;
    _errorMessage = null;
    _confirmedPlayback = false;
    _lastTransportPosition = Duration.zero;
    _confirmExactStartPosition = null;
    _outroTriggeredForCurrent = false;
    _completionNotified = false;
    _usingLocalCache = forceLocalCache;
    _position = Duration.zero;
    _duration = Duration.zero;
    _buffer = Duration.zero;

    _pendingSeekIsExact = exactInitialPosition;
    if (initialPositionMs > 2000 || (exactInitialPosition && initialPositionMs > 0)) {
      _pendingSeek = Duration(milliseconds: initialPositionMs);
      _pendingSkipIntro = false;
    } else {
      _pendingSeek = null;
      _pendingSkipIntro = !exactInitialPosition && _skipIntroSec > 0;
    }

    final targetStream = activeStream ?? stream;
    final rawOriginalUrl = targetStream.url.trim();
    var playUrl = rawOriginalUrl;
    var headers = Map<String, String>.from(targetStream.headers);

    // 1. 若开启优先离线缓存，尝试命中已完成下载的本地媒体文件
    if (!_usingLocalCache &&
        preferOfflineCache &&
        downloadService != null &&
        sourceId != null &&
        videoId != null) {
      final cachedPath = downloadService.getCompletedLocalPath(
        sourceId,
        videoId,
        episodeId: episodeId,
      );
      if (cachedPath != null && cachedPath.isNotEmpty) {
        final fileExists = File(cachedPath).existsSync();
        if (fileExists) {
          playUrl = cachedPath;
          headers = const {};
          _usingLocalCache = true;
        }
      }
    }

    if (!_usingLocalCache && playUrl.isEmpty) {
      _errorMessage = targetStream.needsSniff
          ? '该剧集暂未解析出直链，正在等待网页嗅探规则返回地址'
          : '该剧集未提供有效播放地址';
      _safeNotify();
      return;
    }

    // 在经过本地反代改写 URL 前先识别媒体封装提示，确保无扩展名反代路径也能按 HLS/DASH 解析
    final formatHint = _inferNativeVideoFormat(playUrl, targetStream.format);

    // 2. 本地离线 .m3u8 清单需经本地静态目录挂载，以便 Media3 按相对路径加载分片与密钥
    final needsDecrypt =
        targetStream.decrypt != null && targetStream.decrypt!.isEnabled;
    final lowerPlayUrl = playUrl.toLowerCase();
    final isHttpStream =
        lowerPlayUrl.startsWith('http://') || lowerPlayUrl.startsWith('https://');
    if (!isHttpStream &&
        proxyServer != null &&
        (lowerPlayUrl.endsWith('.m3u8') || lowerPlayUrl.endsWith('.m3u'))) {
      if (!proxyServer.isRunning) {
        try {
          await proxyServer.start();
        } catch (_) {}
      }
      final localPath = playUrl.startsWith('file://')
          ? Uri.parse(playUrl).toFilePath()
          : playUrl;
      final mountBase = proxyServer.registerLocalDirectory(
        File(localPath).parent,
      );
      if (mountBase.isNotEmpty) {
        playUrl = '$mountBase/${Uri.encodeComponent(p.basename(localPath))}';
        headers = const {};
      }
    } else if (!_usingLocalCache &&
        proxyServer != null &&
        (needsDecrypt || (isHttpStream && headers.isNotEmpty))) {
      final alreadyProxied = proxyServer.baseUrl.isNotEmpty &&
          playUrl.startsWith(proxyServer.baseUrl);
      if (!alreadyProxied) {
        if (!proxyServer.isRunning) {
          try {
            await proxyServer.start();
          } catch (_) {}
        }
        playUrl = proxyServer.buildReverseProxyUrl(
          playUrl,
          headers: headers,
          decrypt: needsDecrypt ? targetStream.decrypt : null,
        );
      }
      headers = const {};
    }

    _safeNotify();

    final seq = ++_openSeq;
    final lowerFinalUrl = playUrl.toLowerCase();
    final finalIsHttp =
        lowerFinalUrl.startsWith('http://') || lowerFinalUrl.startsWith('https://');

    if (_shouldUseNativePlayer(playUrl, targetStream.format)) {
      await _openWithNativePlayer(
        seq: seq,
        playUrl: playUrl,
        isHttp: finalIsHttp,
        headers: headers,
        formatHint: formatHint,
        autoPlay: autoPlay,
        fallbackRawUrl: playUrl,
      );
      return;
    }

    await _openWithMediaKit(
      seq: seq,
      playUrl: playUrl,
      headers: headers,
      subtitles: targetStream.subtitles,
      autoPlay: autoPlay,
    );
  }

  /// 切换清晰度流并无缝保持当前播放位置。
  Future<void> switchQuality(
    int index, {
    LocalMediaProxyServer? proxyServer,
  }) async {
    if (index < 0 || index >= _availableStreams.length) return;
    if (index == _selectedStreamIndex) return;
    final currentPos = _position;
    final target = _availableStreams[index];
    final rawOriginalUrl = target.url.trim();
    _selectedStreamIndex = index;
    _errorMessage = null;
    _confirmedPlayback = false;
    _codecFallbackTimer?.cancel();
    _pendingSeek = currentPos;
    _pendingSeekIsExact = false;
    _pendingSkipIntro = false;
    _usingLocalCache = false;
    _safeNotify();

    var url = rawOriginalUrl;
    var headers = Map<String, String>.from(target.headers);
    final formatHint = _inferNativeVideoFormat(url, target.format);
    final needsDecrypt = target.decrypt != null && target.decrypt!.isEnabled;
    final lowerUrl = url.toLowerCase();
    final isHttpStream =
        lowerUrl.startsWith('http://') || lowerUrl.startsWith('https://');
    if (!isHttpStream &&
        proxyServer != null &&
        (lowerUrl.endsWith('.m3u8') || lowerUrl.endsWith('.m3u'))) {
      if (!proxyServer.isRunning) {
        try {
          await proxyServer.start();
        } catch (_) {}
      }
      final localPath = url.startsWith('file://')
          ? Uri.parse(url).toFilePath()
          : url;
      final mountBase = proxyServer.registerLocalDirectory(
        File(localPath).parent,
      );
      if (mountBase.isNotEmpty) {
        url = '$mountBase/${Uri.encodeComponent(p.basename(localPath))}';
        headers = const {};
      }
    } else if (proxyServer != null &&
        (needsDecrypt || (isHttpStream && headers.isNotEmpty))) {
      final alreadyProxied = proxyServer.baseUrl.isNotEmpty &&
          url.startsWith(proxyServer.baseUrl);
      if (!alreadyProxied) {
        if (!proxyServer.isRunning) {
          try {
            await proxyServer.start();
          } catch (_) {}
        }
        url = proxyServer.buildReverseProxyUrl(
          url,
          headers: headers,
          decrypt: needsDecrypt ? target.decrypt : null,
        );
      }
      headers = const {};
    }

    final seq = ++_openSeq;
    final lowerFinal = url.toLowerCase();
    final finalIsHttp =
        lowerFinal.startsWith('http://') || lowerFinal.startsWith('https://');

    if (_shouldUseNativePlayer(rawOriginalUrl, target.format)) {
      await _openWithNativePlayer(
        seq: seq,
        playUrl: url,
        isHttp: finalIsHttp,
        headers: headers,
        formatHint: formatHint,
        autoPlay: true,
        fallbackRawUrl: url,
      );
      onToast?.call('已切换画质：${target.quality ?? '线路 ${index + 1}'}');
      return;
    }

    await _openWithMediaKit(
      seq: seq,
      playUrl: url,
      headers: headers,
      subtitles: target.subtitles,
      autoPlay: true,
    );
    if (_errorMessage == null) {
      onToast?.call('已切换画质：${target.quality ?? '线路 ${index + 1}'}');
    }
  }

  /// 推断原生播放器的流格式提示（本地反代无扩展名时尤需显式标明 HLS/DASH）。
  vp.VideoFormat? _inferNativeVideoFormat(String rawUrl, StreamFormat format) {
    if (format == StreamFormat.hls) return vp.VideoFormat.hls;
    if (format == StreamFormat.dash) return vp.VideoFormat.dash;
    final lower = rawUrl.toLowerCase();
    if (lower.contains('.m3u8') || lower.contains('.m3u')) {
      return vp.VideoFormat.hls;
    }
    if (lower.contains('.mpd')) {
      return vp.VideoFormat.dash;
    }
    return null;
  }

  /// 判断当前设备与媒体格式是否优先由官方原生 Media3 / AVPlayer 承接播放。
  bool _shouldUseNativePlayer(String rawUrl, StreamFormat format) {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return false;
    final lower = rawUrl.toLowerCase();
    const unsupportedExts = ['.rmvb', '.wmv', '.avi', '.flv', '.vob'];
    for (final ext in unsupportedExts) {
      if (lower.contains(ext)) return false;
    }
    if (format == StreamFormat.flv) return false;
    return true;
  }

  /// 释放当前正在运行的原生 video_player 控制器实例。
  Future<void> _disposeNativeController() async {
    final old = _vpController;
    _vpController = null;
    if (old != null) {
      old.removeListener(_onNativeControllerTick);
      try {
        await old.dispose();
      } catch (_) {}
    }
  }

  /// 使用官方原生 Media3 / AVPlayer 打开媒体流，失败时无缝降级回 libmpv。
  Future<void> _openWithNativePlayer({
    required int seq,
    required String playUrl,
    required bool isHttp,
    required Map<String, String> headers,
    required vp.VideoFormat? formatHint,
    required bool autoPlay,
    required String fallbackRawUrl,
  }) async {
    await _disposeNativeController();
    if (_player != null) {
      try {
        await _player!.pause();
      } catch (_) {}
    }

    _usingNativePlayer = true;
    _buffering = true;
    _playing = false;
    _completed = false;
    _safeNotify();

    vp.VideoPlayerController? nextCtrl;
    try {
      if (isHttp) {
        nextCtrl = vp.VideoPlayerController.networkUrl(
          Uri.parse(playUrl),
          formatHint: formatHint,
          httpHeaders: headers,
        );
      } else {
        final localPath = playUrl.startsWith('file://')
            ? Uri.parse(playUrl).toFilePath()
            : playUrl;
        nextCtrl = vp.VideoPlayerController.file(File(localPath));
      }

      await nextCtrl.initialize();

      if (_disposed || seq != _openSeq) {
        await nextCtrl.dispose();
        return;
      }

      _vpController = nextCtrl;
      nextCtrl.addListener(_onNativeControllerTick);
      await nextCtrl.setLooping(_loopPlay);
      await nextCtrl.setPlaybackSpeed(_rate);
      await nextCtrl.setVolume((_playerVolume / 100.0).clamp(0.0, 1.0));
      _onNativeControllerTick();
      if (autoPlay) {
        await nextCtrl.play();
      }
      _tryExecutePendingStartSeek();
    } catch (e) {
      if (nextCtrl != null) {
        nextCtrl.removeListener(_onNativeControllerTick);
        try {
          await nextCtrl.dispose();
        } catch (_) {}
      }
      if (_disposed || seq != _openSeq) return;
      if (kDebugMode) {
        debugPrint('原生播放器初始化失败，自动切换 libmpv 兜底: $e');
      }
      await _openWithMediaKit(
        seq: seq,
        playUrl: fallbackRawUrl,
        headers: headers,
        subtitles: activeStream?.subtitles ?? const <SubtitleTrack>[],
        autoPlay: autoPlay,
      );
    }
  }

  /// 原生控制器状态高频同步回调（同步进度、缓冲、报错、自动连播与完成信号）。
  void _onNativeControllerTick() {
    final ctrl = _vpController;
    if (ctrl == null || _disposed) return;
    final val = ctrl.value;

    _position = val.position;
    _duration = val.duration;
    _playing = val.isPlaying;
    _buffering = !val.isInitialized || val.isBuffering;
    _buffer = val.buffered.isNotEmpty ? val.buffered.last.end : Duration.zero;
    if (val.hasError && (val.errorDescription?.trim().isNotEmpty ?? false)) {
      _errorMessage = val.errorDescription;
    }

    _syncWakelock(_playing);
    _tryExecutePendingStartSeek();
    _handlePositionAutomation(_position);

    if (!_loopPlay &&
        val.isInitialized &&
        val.duration > Duration.zero &&
        !val.isPlaying &&
        val.position >= val.duration - const Duration(milliseconds: 250) &&
        !_completionNotified) {
      _completed = true;
      _completionNotified = true;
      _handleMediaCompleted();
    }
    _safeNotify();
  }

  /// 使用 libmpv（media_kit）打开媒体流（桌面端主力及移动端复杂封装降级路径）。
  Future<void> _openWithMediaKit({
    required int seq,
    required String playUrl,
    required Map<String, String> headers,
    required List<SubtitleTrack> subtitles,
    required bool autoPlay,
  }) async {
    await _disposeNativeController();
    _usingNativePlayer = false;
    _ensureMediaKitReady();
    _safeNotify();

    if (_disposed || seq != _openSeq) return;
    if (!_engineReady || _player == null) return;

    try {
      await _player!.setPlaylistMode(
        _loopPlay ? mk.PlaylistMode.single : mk.PlaylistMode.none,
      );
      await _player!.setRate(_rate);
      await _player!.open(
        mk.Media(
          playUrl,
          httpHeaders: headers.isEmpty ? null : headers,
        ),
        play: autoPlay,
      );
      if (subtitles.isNotEmpty) {
        await selectSubtitle(0);
      }
    } catch (e) {
      _errorMessage = '加载播放地址失败：$e';
      _safeNotify();
    }
  }

  /// 切换外挂字幕轨道（-1 为关闭）。
  Future<void> selectSubtitle(int index) async {
    _selectedSubtitleIndex = index;
    _safeNotify();
    if (!_engineReady || _player == null) return;
    try {
      final subtitles = activeStream?.subtitles ?? const <SubtitleTrack>[];
      if (index < 0 || index >= subtitles.length) {
        await _player!.setSubtitleTrack(mk.SubtitleTrack.no());
      } else {
        final sub = subtitles[index];
        await _player!.setSubtitleTrack(
          mk.SubtitleTrack.uri(
            sub.url,
            title: sub.label,
            language: sub.language,
          ),
        );
      }
    } catch (_) {
      // 忽略部分编码器不支持动态挂字幕的异常
    }
  }

  /// 播放或暂停。
  Future<void> playOrPause() async {
    if (_usingNativePlayer && _vpController != null) {
      if (_vpController!.value.isPlaying) {
        await _vpController!.pause();
      } else {
        await _vpController!.play();
      }
      return;
    }
    if (!_engineReady || _player == null) return;
    await _player!.playOrPause();
  }

  /// 恢复播放。
  Future<void> play() async {
    if (_usingNativePlayer && _vpController != null) {
      await _vpController!.play();
      return;
    }
    if (!_engineReady || _player == null) return;
    await _player!.play();
  }

  /// 暂停播放。
  Future<void> pause() async {
    if (_usingNativePlayer && _vpController != null) {
      await _vpController!.pause();
      return;
    }
    if (!_engineReady || _player == null) return;
    await _player!.pause();
  }

  /// 跳转到指定时间位置。
  Future<void> seek(Duration position) async {
    final clamped = position < Duration.zero
        ? Duration.zero
        : (_duration > Duration.zero && position > _duration
              ? _duration
              : position);
    _position = clamped;
    _safeNotify();
    if (_usingNativePlayer && _vpController != null) {
      await _vpController!.seekTo(clamped);
      return;
    }
    if (!_engineReady || _player == null) return;
    await _player!.seek(clamped);
  }

  /// 设置播放倍速。
  Future<void> setRate(double rate) async {
    final safe = rate.clamp(0.25, 5.0);
    _rate = safe;
    _safeNotify();
    if (_usingNativePlayer && _vpController != null) {
      await _vpController!.setPlaybackSpeed(safe);
      return;
    }
    if (!_engineReady || _player == null) return;
    await _player!.setRate(safe);
  }

  /// 设置播放器内部音量（0 ~ 100）。
  Future<void> setVolume(double volume) async {
    final safe = volume.clamp(0.0, 100.0);
    _playerVolume = safe;
    _muted = safe <= 0.1;
    _safeNotify();
    if (_usingNativePlayer && _vpController != null) {
      await _vpController!.setVolume((safe / 100.0).clamp(0.0, 1.0));
      return;
    }
    if (!_engineReady || _player == null) return;
    await _player!.setVolume(safe);
  }

  /// 静音或恢复音量。
  Future<void> toggleMute() async {
    if (_muted) {
      await setVolume(_volumeBeforeMute > 5 ? _volumeBeforeMute : 80.0);
    } else {
      _volumeBeforeMute = _playerVolume > 5 ? _playerVolume : 80.0;
      await setVolume(0.0);
    }
  }

  /// 设置画面比例模式。
  void setAspectMode(PlayerAspectMode mode) {
    _aspectMode = mode;
    _safeNotify();
  }

  /// 设置跳过片头/片尾时长。
  void setSkipTimes(int introSec, int outroSec) {
    _skipIntroSec = introSec.clamp(0, 600);
    _skipOutroSec = outroSec.clamp(0, 600);
    _safeNotify();
  }

  /// 设置单集循环开关。
  Future<void> setLoopPlay(bool loop) async {
    _loopPlay = loop;
    _safeNotify();
    if (_usingNativePlayer && _vpController != null) {
      await _vpController!.setLooping(loop);
      return;
    }
    if (!_engineReady || _player == null) return;
    await _player!.setPlaylistMode(
      loop ? mk.PlaylistMode.single : mk.PlaylistMode.none,
    );
  }

  /// 设置自动连播开关。
  void setAutoPlayNext(bool enabled) {
    _autoPlayNext = enabled;
    _safeNotify();
  }

  /// 更新弹幕数据与渲染参数。
  void updateDanmakuItems(List<DanmakuItem> items) {
    _danmakuItems = items;
    _safeNotify();
  }

  void updateDanmakuConfig({
    bool? enabled,
    double? opacity,
    double? fontSize,
    double? areaRatio,
  }) {
    if (enabled != null) _danmakuEnabled = enabled;
    if (opacity != null) _danmakuOpacity = opacity;
    if (fontSize != null) _danmakuFontSize = fontSize;
    if (areaRatio != null) _danmakuAreaRatio = areaRatio;
    _safeNotify();
  }

  /// 配置定时关闭。
  void setSleepTimer(SleepTimerPreset preset) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepPreset = preset;

    if (preset.minutes <= 0) {
      _sleepRemaining = null;
      _safeNotify();
      return;
    }

    _sleepRemaining = Duration(minutes: preset.minutes);
    _safeNotify();

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_disposed) {
        timer.cancel();
        return;
      }
      final next = (_sleepRemaining ?? Duration.zero) - const Duration(seconds: 1);
      if (next <= Duration.zero) {
        timer.cancel();
        _sleepPreset = SleepTimerPreset.off;
        _sleepRemaining = null;
        pause();
        onToast?.call('定时关闭时间已到，已自动暂停播放');
        _safeNotify();
      } else {
        _sleepRemaining = next;
        _safeNotify();
      }
    });
  }

  /// 仅用于单元测试注入播放进度、总时长与播放态（不依赖原生 libmpv）。
  @visibleForTesting
  void debugSeedPlaybackState({
    Duration? position,
    Duration? duration,
    bool? playing,
    bool clearError = true,
  }) {
    if (position != null) {
      _position = position;
      if (position > Duration.zero) _confirmedPlayback = true;
    }
    if (duration != null) _duration = duration;
    if (playing != null) _playing = playing;
    if (clearError) _errorMessage = null;
    _safeNotify();
  }

  @visibleForTesting
  void debugCompletePlayback() => _handleMediaCompleted();

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sleepTimer?.cancel();
    _codecFallbackTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final vpCtrl = _vpController;
    _vpController = null;
    if (vpCtrl != null) {
      vpCtrl.removeListener(_onNativeControllerTick);
      vpCtrl.dispose();
    }
    _syncWakelock(false);
    _player?.dispose();
    super.dispose();
  }
}

/// 播放器当前手势拖动 HUD 提示类型。
enum _GestureHudType { none, brightness, volume, seek, speed }

/// 商业级全能播放器渲染与交互容器（内置完整手势、桌面键盘快捷键、弹幕层、全屏切换、设置弹窗与投屏入口）。
class YspPlayerSurface extends ConsumerStatefulWidget {
  const YspPlayerSurface({
    super.key,
    required this.controller,
    required this.title,
    this.subtitle,
    this.isFullscreen = false,
    this.showBackButton = true,
    this.showFullscreenButton = true,
    this.immersiveOnly = false,
    this.onImmersiveDoubleTap,
    this.onBack,
    this.onToggleFullscreen,
    this.onExitFullscreen,
    this.onPreviousEpisode,
    this.onNextEpisode,
    this.hasNextEpisode = false,
    this.onPreviousFeedItem,
    this.onNextFeedItem,
    this.isTheaterMode = false,
    this.onToggleTheaterMode,
    this.onToggleAlwaysOnTop,
    this.wheelControlsFeed = false,
    this.windowsSeriesPlayback = false,
    this.extraTopActions = const <Widget>[],
    this.onOpenEpisodeDrawer,
    this.onRequestRetry,
  });

  /// 外部托管的播放器控制器（进入全屏模态层时共享同一实例不断流）。
  final YspPlayerController controller;

  /// 当前视频标题。
  final String title;

  /// 当前剧集或来源副标题。
  final String? subtitle;

  /// 是否当前处于全屏路由态。
  final bool isFullscreen;

  /// 是否在左上角显示返回按钮。
  final bool showBackButton;

  /// 是否显示全屏切换按钮。
  final bool showFullscreenButton;

  /// 是否精简为纯净播放面板（短视频流自管交互控件时设为 true）。
  final bool immersiveOnly;

  /// 沉浸短视频模式下双击屏幕回调（如红心点赞/收藏）。
  final VoidCallback? onImmersiveDoubleTap;

  /// 自定义返回逻辑（默认 pop 当前页或退出全屏）。
  final VoidCallback? onBack;

  /// 自定义全屏切换回调（桌面端接入原生真全屏时由外层单实例托管，避免双挂载路由）。
  final VoidCallback? onToggleFullscreen;

  /// 自定义退出全屏回调（用于全屏态点击返回按钮或按 Esc 时退出桌面原生全屏）。
  final VoidCallback? onExitFullscreen;

  /// 上一集切换回调（供桌面端快捷键 `[` / `PageUp` 使用）。
  final VoidCallback? onPreviousEpisode;

  /// 下一集切换回调。
  final VoidCallback? onNextEpisode;

  /// 是否存在下一集。
  final bool hasNextEpisode;

  /// 短视频流切换上一条回调（供桌面端 `↑` / `PageUp` / 滚轮上滚使用）。
  final VoidCallback? onPreviousFeedItem;

  /// 短视频流切换下一条回调（供桌面端 `↓` / `PageDown` / 滚轮下滚使用）。
  final VoidCallback? onNextFeedItem;

  /// 当前是否处于剧场模式（桌面端折叠右侧栏状态，用于高亮顶栏剧场按钮）。
  final bool isTheaterMode;

  /// 剧场模式 / 迷你列表分栏切换回调（供桌面端 `W` 键与顶栏按钮使用）。
  final VoidCallback? onToggleTheaterMode;

  /// 窗口置顶自定义回调（默认直接调用 desktopWindowServiceProvider）。
  final VoidCallback? onToggleAlwaysOnTop;

  /// 滚轮是否用于防抖切换短视频流（false 时滚轮调节播放器音量）。
  final bool wheelControlsFeed;

  /// Windows long-series keys are scoped to the canvas rather than global.
  final bool windowsSeriesPlayback;

  /// Optional compact controls rendered inside the dark top HUD bar.
  final List<Widget> extraTopActions;

  /// 全屏时可选呼出选集列表回调。
  final VoidCallback? onOpenEpisodeDrawer;

  /// 出错时点击重试回调。
  final VoidCallback? onRequestRetry;

  @override
  ConsumerState<YspPlayerSurface> createState() => _YspPlayerSurfaceState();
}

class _YspPlayerSurfaceState extends ConsumerState<YspPlayerSurface> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'YspPlayerFocus');
  AppLifecycleListener? _seriesKeyLifecycle;

  bool get _legacySeriesKeys =>
      ref.read(appSettingsProvider).value?.windowsSeriesLegacyKeys ?? false;
  bool get _showLegacyKeyLabels => !widget.windowsSeriesPlayback || _legacySeriesKeys;
  bool get _seriesControlFocused => widget.windowsSeriesPlayback &&
      _focusNode.hasFocus && !_focusNode.hasPrimaryFocus;


  bool _controlsVisible = true;
  bool _locked = false;
  Timer? _hideTimer;
  Timer? _toastTimer;
  Timer? _hudAutoHideTimer;
  Timer? _cursorHideTimer;
  String? _toastText;

  // 桌面端悬停与光标状态
  int _controlHoverCount = 0;
  bool _immersivePointerActive = true;
  PointerDeviceKind _lastPointerKind = PointerDeviceKind.touch;
  Timer? _wheelFeedCooldownTimer;

  // 键盘右方向键长按临时倍速状态
  Timer? _rightKeyHoldTimer;
  bool _rightKeyPressed = false;
  bool _rightKeyTriggeredLongPress = false;

  // 手势状态字段
  _GestureHudType _hudType = _GestureHudType.none;
  double _hudValue = 0.0; // 0~1 用于亮度/音量
  Duration _seekPreviewPos = Duration.zero;
  Duration _seekStartPos = Duration.zero;
  double _seekAccumulatedDx = 0.0;
  double _gestureStartBrightness = 0.6;
  double _gestureStartVolume = 0.6;
  double _simulatedBrightnessMask = 0.0; // 桌面无硬件亮度调节时的视觉降级遮罩
  bool _brightnessModified = false;

  // 长按倍速状态（触摸/鼠标长按与右方向键长按共用）
  bool _isLongPressSpeeding = false;
  double _rateBeforeLongPress = 1.0;

  // 双击视觉反馈动画状态
  IconData? _centerFeedbackIcon;
  Timer? _centerFeedbackTimer;

  // 进度条拖拽临时状态
  bool _isDraggingSlider = false;
  double _draggingSliderMs = 0.0;

  bool get _isDesktop => DesktopWindowService.isDesktopPlatform;

  bool get _isHoveringControls => _controlHoverCount > 0;

  bool get _isMouseLikePointer =>
      _lastPointerKind == PointerDeviceKind.mouse ||
      _lastPointerKind == PointerDeviceKind.trackpad;

  bool get _shouldHideCursor {
    if (!_isDesktop || !widget.isFullscreen) return false;
    if (!widget.controller.playing || _isDraggingSlider) return false;
    if (_hudType != _GestureHudType.none) return false;
    return widget.immersiveOnly
        ? !_immersivePointerActive
        : !_controlsVisible;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdated);
    widget.controller.onToast = _showToast;
    if (widget.windowsSeriesPlayback) {
      _seriesKeyLifecycle = AppLifecycleListener(onInactive: _cancelSeriesKeyHold);
    }
    HardwareKeyboard.instance.addHandler(_onGlobalPlayerKey);
    _restartHideTimer();
    if (_isDesktop || widget.isFullscreen || widget.windowsSeriesPlayback) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isEditableTextFocused()) {
          _focusNode.requestFocus();
        }
      });
    }
    if (widget.immersiveOnly && widget.isFullscreen) {
      _restartImmersiveCursorTimer();
    }
  }

  @override
  void didUpdateWidget(covariant YspPlayerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerUpdated);
      widget.controller.addListener(_onControllerUpdated);
      widget.controller.onToast = _showToast;
    }
    if (oldWidget.isFullscreen != widget.isFullscreen) {
      if (widget.isFullscreen) {
        if (widget.immersiveOnly) {
          _restartImmersiveCursorTimer();
        } else {
          _restartHideTimer();
        }
      } else {
        _cursorHideTimer?.cancel();
    _wheelFeedCooldownTimer?.cancel();
        if (!_immersivePointerActive) {
          _immersivePointerActive = true;
        }
      }
    }
    if (widget.windowsSeriesPlayback && widget.subtitle != oldWidget.subtitle) {
      if (!_controlsVisible) {
        _controlsVisible = true;
      }
      _restartHideTimer();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onGlobalPlayerKey);
    _seriesKeyLifecycle?.dispose();
    _rightKeyHoldTimer?.cancel();
    if (_isLongPressSpeeding) {
      _isLongPressSpeeding = false;
      widget.controller.setRate(_rateBeforeLongPress);
    }
    widget.controller.removeListener(_onControllerUpdated);
    if (identical(widget.controller.onToast, _showToast)) {
      widget.controller.onToast = null;
    }
    _hideTimer?.cancel();
    _toastTimer?.cancel();
    _hudAutoHideTimer?.cancel();
    _cursorHideTimer?.cancel();
    _centerFeedbackTimer?.cancel();
    _focusNode.dispose();
    if (_brightnessModified && !kIsWeb) {
      try {
        unawaited(
          ScreenBrightness.instance
              .resetApplicationScreenBrightness()
              .catchError((Object _) {}),
        );
      } catch (_) {
        // 忽略释放阶段的亮度重置异常
      }
    }
    super.dispose();
  }

  void _onControllerUpdated() {
    if (!mounted) return;
    if (widget.controller.playing &&
        _controlsVisible &&
        !_isHoveringControls &&
        !_isDraggingSlider &&
        (_hideTimer == null || !_hideTimer!.isActive)) {
      _restartHideTimer();
    }
    setState(() {});
  }

  void _showToast(String message) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() => _toastText = message);
    _toastTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) {
        setState(() => _toastText = null);
      }
    });
  }

  void _showCenterFeedback(IconData icon) {
    _centerFeedbackTimer?.cancel();
    setState(() => _centerFeedbackIcon = icon);
    _centerFeedbackTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) {
        setState(() => _centerFeedbackIcon = null);
      }
    });
  }

  void _showTransientVolumeHud(double normalizedVolume) {
    _hudAutoHideTimer?.cancel();
    setState(() {
      _hudType = _GestureHudType.volume;
      _hudValue = normalizedVolume.clamp(0.0, 1.0);
    });
    _hudAutoHideTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted && _hudType == _GestureHudType.volume) {
        setState(() => _hudType = _GestureHudType.none);
      }
    });
  }

  void _restartHideTimer({Duration delay = const Duration(milliseconds: 4500)}) {
    _hideTimer?.cancel();
    if (!_controlsVisible ||
        _isHoveringControls ||
        _isDraggingSlider ||
        _seriesControlFocused ||
        !widget.controller.playing ||
        widget.controller.position <= Duration.zero) {
      return;
    }
    _hideTimer = Timer(delay, () {
      if (mounted &&
          widget.controller.playing &&
          !_isDraggingSlider &&
          !_isHoveringControls && !_seriesControlFocused) {
        setState(() {
          _controlsVisible = false;
          _controlHoverCount = 0;
        });
      }
    });
  }

  void _restartImmersiveCursorTimer() {
    _cursorHideTimer?.cancel();
    if (!_isDesktop || !widget.immersiveOnly || !widget.isFullscreen) return;
    _cursorHideTimer = Timer(const Duration(milliseconds: 3000), () {
      if (mounted &&
          widget.isFullscreen &&
          widget.controller.playing &&
          _hudType == _GestureHudType.none) {
        setState(() => _immersivePointerActive = false);
      }
    });
  }

  void _setHoveringControls(bool hovering) {
    if (hovering) {
      _controlHoverCount++;
      _hideTimer?.cancel();
    } else {
      _controlHoverCount = (_controlHoverCount - 1).clamp(0, 99);
      if (_controlHoverCount == 0 && _controlsVisible) {
        _restartHideTimer();
      }
    }
  }

  void _toggleControls() {
    setState(() {
      _controlsVisible = !_controlsVisible;
      if (!_controlsVisible) {
        _controlHoverCount = 0;
      }
    });
    if (_controlsVisible) {
      _restartHideTimer();
    }
  }

  Future<void> _togglePlayPause() async {
    final wasPlaying = widget.controller.playing;
    await widget.controller.playOrPause();
    // 沉浸模式下由外层统一渲染唯一居中磨砂暂停图标，避免双图标重叠
    if (!widget.immersiveOnly) {
      _showCenterFeedback(
        wasPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
      );
    }
    _restartHideTimer();
  }

  void _adjustVolumeByDelta(double delta) {
    final next = (widget.controller.playerVolume + delta).clamp(0.0, 100.0);
    widget.controller.setVolume(next);
    _showTransientVolumeHud(next / 100.0);
  }

  Future<void> _toggleMuteWithFeedback() async {
    await widget.controller.toggleMute();
    final muted = widget.controller.muted;
    _showTransientVolumeHud(muted ? 0.0 : widget.controller.playerVolume / 100.0);
    _showToast(muted ? '已静音' : '已恢复音量 ${widget.controller.playerVolume.round()}%');
  }

  void _startTempSpeedup() {
    if (_locked || _isLongPressSpeeding) return;
    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    _rateBeforeLongPress = widget.controller.rate;
    _isLongPressSpeeding = true;
    widget.controller.setRate(settings.longPressSpeed);
    _hudAutoHideTimer?.cancel();
    setState(() {
      _hudType = _GestureHudType.speed;
      _hudValue = settings.longPressSpeed;
    });
  }

  void _stopTempSpeedup() {
    if (!_isLongPressSpeeding) return;
    _isLongPressSpeeding = false;
    widget.controller.setRate(_rateBeforeLongPress);
    setState(() {
      if (_hudType == _GestureHudType.speed) {
        _hudType = _GestureHudType.none;
      }
    });
  }

  // ==================== 手势交互逻辑 ====================

  void _onLongPressStart(LongPressStartDetails details) {
    _startTempSpeedup();
  }

  void _onLongPressEnd() {
    _stopTempSpeedup();
  }

  Future<void> _onVerticalDragStart(
    DragStartDetails details,
    double boxWidth,
  ) async {
    if (_locked || widget.immersiveOnly) return;
    final kind = details.kind ?? _lastPointerKind;
    if (kind == PointerDeviceKind.mouse || kind == PointerDeviceKind.trackpad) {
      return;
    }
    final isLeft = details.localPosition.dx < boxWidth * 0.5;
    if (isLeft) {
      double currentB = 0.6;
      try {
        if (!kIsWeb) {
          currentB = await ScreenBrightness.instance.application;
        }
      } catch (_) {
        currentB = (1.0 - _simulatedBrightnessMask).clamp(0.1, 1.0);
      }
      _gestureStartBrightness = currentB.clamp(0.0, 1.0);
      if (mounted) {
        setState(() {
          _hudType = _GestureHudType.brightness;
          _hudValue = _gestureStartBrightness;
        });
      }
    } else {
      double currentV = widget.controller.playerVolume / 100.0;
      try {
        if (!kIsWeb) {
          currentV = await VolumeController.instance.getVolume();
        }
      } catch (_) {
        currentV = (widget.controller.playerVolume / 100.0).clamp(0.0, 1.0);
      }
      _gestureStartVolume = currentV.clamp(0.0, 1.0);
      if (mounted) {
        setState(() {
          _hudType = _GestureHudType.volume;
          _hudValue = _gestureStartVolume;
        });
      }
    }
  }

  Future<void> _onVerticalDragUpdate(
    DragUpdateDetails details,
    double boxHeight,
  ) async {
    if (_locked || widget.immersiveOnly) return;
    if (_hudType != _GestureHudType.brightness &&
        _hudType != _GestureHudType.volume) {
      return;
    }
    final deltaFraction = -(details.delta.dy) / (boxHeight * 0.65);

    if (_hudType == _GestureHudType.brightness) {
      _gestureStartBrightness =
          (_gestureStartBrightness + deltaFraction).clamp(0.02, 1.0);
      setState(() => _hudValue = _gestureStartBrightness);
      try {
        if (!kIsWeb) {
          await ScreenBrightness.instance
              .setApplicationScreenBrightness(_gestureStartBrightness);
          _brightnessModified = true;
        }
      } catch (_) {
        // 桌面端不支持系统屏幕亮度插件时，使用安全的画面压暗遮罩模拟亮度调节
        setState(() {
          _simulatedBrightnessMask = (1.0 - _gestureStartBrightness) * 0.72;
        });
      }
    } else if (_hudType == _GestureHudType.volume) {
      _gestureStartVolume =
          (_gestureStartVolume + deltaFraction).clamp(0.0, 1.0);
      setState(() => _hudValue = _gestureStartVolume);
      try {
        if (!kIsWeb) {
          VolumeController.instance.showSystemUI = false;
          await VolumeController.instance.setVolume(_gestureStartVolume);
        } else {
          await widget.controller.setVolume(_gestureStartVolume * 100.0);
        }
      } catch (_) {
        await widget.controller.setVolume(_gestureStartVolume * 100.0);
      }
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_hudType == _GestureHudType.brightness ||
        _hudType == _GestureHudType.volume) {
      setState(() => _hudType = _GestureHudType.none);
    }
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    if (_locked || widget.immersiveOnly) return;
    final kind = details.kind ?? _lastPointerKind;
    if (kind == PointerDeviceKind.mouse || kind == PointerDeviceKind.trackpad) {
      return;
    }
    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    if (!widget.isFullscreen && !settings.enablePortraitSwipeSeek) return;
    if (widget.controller.duration <= Duration.zero) return;

    _seekStartPos = widget.controller.position;
    _seekPreviewPos = _seekStartPos;
    _seekAccumulatedDx = 0.0;
    setState(() => _hudType = _GestureHudType.seek);
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details, double boxWidth) {
    if (_hudType != _GestureHudType.seek) return;
    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    _seekAccumulatedDx += details.delta.dx;
    final spanSec = settings.swipeSeekSensitivitySec.toDouble();
    final deltaSec = (_seekAccumulatedDx / boxWidth) * spanSec;
    final targetMs = (_seekStartPos.inMilliseconds + (deltaSec * 1000).round())
        .clamp(0, widget.controller.duration.inMilliseconds);
    setState(() {
      _seekPreviewPos = Duration(milliseconds: targetMs);
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (_hudType != _GestureHudType.seek) return;
    final target = _seekPreviewPos;
    setState(() => _hudType = _GestureHudType.none);
    widget.controller.seek(target);
    _restartHideTimer();
  }

  // ==================== 桌面键盘与滚轮快捷键 ====================

  bool _isEditableTextFocused() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    if (focusContext.widget is EditableText) return true;
    return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _isCurrentRouteActive() {
    final route = ModalRoute.of(context);
    return route == null || route.isCurrent;
  }

  int? _digitIndexFromKey(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
      return 0;
    }
    if (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1) {
      return 1;
    }
    if (key == LogicalKeyboardKey.digit2 || key == LogicalKeyboardKey.numpad2) {
      return 2;
    }
    if (key == LogicalKeyboardKey.digit3 || key == LogicalKeyboardKey.numpad3) {
      return 3;
    }
    if (key == LogicalKeyboardKey.digit4 || key == LogicalKeyboardKey.numpad4) {
      return 4;
    }
    if (key == LogicalKeyboardKey.digit5 || key == LogicalKeyboardKey.numpad5) {
      return 5;
    }
    if (key == LogicalKeyboardKey.digit6 || key == LogicalKeyboardKey.numpad6) {
      return 6;
    }
    if (key == LogicalKeyboardKey.digit7 || key == LogicalKeyboardKey.numpad7) {
      return 7;
    }
    if (key == LogicalKeyboardKey.digit8 || key == LogicalKeyboardKey.numpad8) {
      return 8;
    }
    if (key == LogicalKeyboardKey.digit9 || key == LogicalKeyboardKey.numpad9) {
      return 9;
    }
    return null;
  }

  void _stepPlaybackRate(double delta) {
    final current = widget.controller.rate;
    final stepped = (((current + delta) * 100).round() / 100.0).clamp(0.25, 3.0);
    widget.controller.setRate(stepped);
    final label = stepped == stepped.roundToDouble()
        ? stepped.toStringAsFixed(1)
        : stepped.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
    _showToast('倍速 ${label}x');
  }

  void _seekRelativeSeconds(int seconds) {
    final target = widget.controller.position + Duration(seconds: seconds);
    widget.controller.seek(target);
    _showToast(seconds >= 0 ? '快进 $seconds 秒' : '快退 ${-seconds} 秒');
  }

  void _handlePointerScroll(PointerScrollEvent event) {
    if (_locked) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0) return;

    if (widget.wheelControlsFeed &&
        (widget.onNextFeedItem != null || widget.onPreviousFeedItem != null)) {
      if (HardwareKeyboard.instance.isControlPressed) {
        _adjustVolumeByDelta(dy < 0 ? 5.0 : -5.0);
        return;
      }
      if (_wheelFeedCooldownTimer?.isActive ?? false) {
        return;
      }
      _wheelFeedCooldownTimer = Timer(const Duration(milliseconds: 320), () {});
      if (dy > 0) {
        widget.onNextFeedItem?.call();
      } else {
        widget.onPreviousFeedItem?.call();
      }
      return;
    }

    _adjustVolumeByDelta(dy < 0 ? 5.0 : -5.0);
  }

  bool _onGlobalPlayerKey(KeyEvent event) =>
      !widget.windowsSeriesPlayback && _onHardwareKeyEvent(event);

  void _cancelSeriesKeyHold() {
    if (!_rightKeyPressed) return;
    _rightKeyHoldTimer?.cancel();
    _rightKeyHoldTimer = null;
    _rightKeyPressed = false;
    _rightKeyTriggeredLongPress = false;
    if (mounted) _stopTempSpeedup();
  }

  KeyEventResult _onWindowsSeriesKey(FocusNode node, KeyEvent event) {
    const ignored = KeyEventResult.ignored;
    const handled = KeyEventResult.handled;
    if (!mounted || !_isCurrentRouteActive() || _isEditableTextFocused()) {
      return ignored;
    }
    if (event.synthesized) {
      _cancelSeriesKeyHold();
      return ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final plain = !keyboard.isAltPressed && !keyboard.isControlPressed &&
        !keyboard.isMetaPressed && !keyboard.isShiftPressed;
    if (plain && key == LogicalKeyboardKey.escape && event is KeyDownEvent &&
        widget.isFullscreen) {
      _exitFullscreen();
      return handled;
    }
    if (!node.hasPrimaryFocus || _locked || key == LogicalKeyboardKey.escape) {
      _cancelSeriesKeyHold();
      return ignored;
    }
    if (_legacySeriesKeys) {
      return _onHardwareKeyEvent(event) ? handled : ignored;
    }
    if (key == LogicalKeyboardKey.tab && !_controlsVisible &&
        event is KeyDownEvent) {
      setState(() => _controlsVisible = true);
      _restartHideTimer();
      return handled;
    }
    if (!plain || event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return ignored;
    }
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
      _restartHideTimer();
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      _seekRelativeSeconds(key == LogicalKeyboardKey.arrowRight ? 10 : -10);
      return handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      _adjustVolumeByDelta(key == LogicalKeyboardKey.arrowUp ? 5 : -5);
      return handled;
    }
    if (event is! KeyDownEvent) return ignored;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _togglePlayPause();
      return handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      _toggleMuteWithFeedback();
      return handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
      return handled;
    }
    return ignored;
  }

  bool _onHardwareKeyEvent(KeyEvent event) {
    if (!mounted || !_isCurrentRouteActive()) return false;
    final key = event.logicalKey;

    if (event is KeyUpEvent && key == LogicalKeyboardKey.arrowRight) {
      if (!_rightKeyPressed) return false;
      _rightKeyHoldTimer?.cancel();
      _rightKeyHoldTimer = null;
      final wasLongPress = _rightKeyTriggeredLongPress;
      _rightKeyPressed = false;
      _rightKeyTriggeredLongPress = false;
      if (wasLongPress) {
        _stopTempSpeedup();
      } else if (!_locked && !_isEditableTextFocused()) {
        _seekRelativeSeconds(5);
      }
      return true;
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return false;
    }
    if (_isEditableTextFocused()) return false;

    final isDown = event is KeyDownEvent;
    final isShift = HardwareKeyboard.instance.isShiftPressed;
    final isAlt = HardwareKeyboard.instance.isAltPressed;
    final isCtrlOrMeta = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;

    if (key == LogicalKeyboardKey.escape &&
        isDown &&
        !isShift &&
        !isAlt &&
        !isCtrlOrMeta) {
      if (widget.isFullscreen) {
        _exitFullscreen();
      } else if (widget.onBack != null) {
        widget.onBack!();
      } else {
        Navigator.of(context).maybePop();
      }
      return true;
    }

    if (_locked) return false;

    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        isDown &&
        isAlt &&
        !isCtrlOrMeta) {
      _toggleFullscreen();
      return true;
    }

    if (isCtrlOrMeta) return false;

    if (key == LogicalKeyboardKey.arrowRight && !isAlt) {
      if (isShift) {
        _seekRelativeSeconds(30);
        return true;
      }
      if (isDown && !_rightKeyPressed) {
        _rightKeyPressed = true;
        _rightKeyTriggeredLongPress = false;
        _rightKeyHoldTimer?.cancel();
        _rightKeyHoldTimer = Timer(const Duration(milliseconds: 300), () {
          if (mounted && _rightKeyPressed && !_locked &&
              (!widget.windowsSeriesPlayback ||
                  (_focusNode.hasPrimaryFocus && _isCurrentRouteActive()))) {
            _rightKeyTriggeredLongPress = true;
            _startTempSpeedup();
          }
        });
      }
      return true;
    }

    if (key == LogicalKeyboardKey.arrowLeft && !isAlt) {
      _seekRelativeSeconds(isShift ? -30 : -5);
      return true;
    }

    if (key == LogicalKeyboardKey.keyJ && !isAlt && !isShift) {
      _seekRelativeSeconds(-10);
      return true;
    }
    if (key == LogicalKeyboardKey.keyL && !isAlt && !isShift) {
      _seekRelativeSeconds(10);
      return true;
    }

    final hasFeedNav =
        widget.onPreviousFeedItem != null || widget.onNextFeedItem != null;
    if (key == LogicalKeyboardKey.arrowUp) {
      if (hasFeedNav && !isAlt) {
        if (isDown) widget.onPreviousFeedItem?.call();
        return true;
      }
      _adjustVolumeByDelta(5);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (hasFeedNav && !isAlt) {
        if (isDown) widget.onNextFeedItem?.call();
        return true;
      }
      _adjustVolumeByDelta(-5);
      return true;
    }

    if (!isAlt &&
        (key == LogicalKeyboardKey.equal ||
            key == LogicalKeyboardKey.add ||
            key == LogicalKeyboardKey.numpadAdd)) {
      _adjustVolumeByDelta(5);
      return true;
    }
    if (!isAlt &&
        (key == LogicalKeyboardKey.minus ||
            key == LogicalKeyboardKey.numpadSubtract)) {
      _adjustVolumeByDelta(-5);
      return true;
    }

    if (!isDown || isAlt) return false;

    if ((key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) &&
        !isShift) {
      _togglePlayPause();
      return true;
    }

    if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
      _toggleFullscreen();
      return true;
    }

    if (key == LogicalKeyboardKey.keyM && !isShift) {
      _toggleMuteWithFeedback();
      return true;
    }

    if (key == LogicalKeyboardKey.keyC && !isShift) {
      _stepPlaybackRate(0.25);
      return true;
    }
    if (key == LogicalKeyboardKey.keyX && !isShift) {
      _stepPlaybackRate(-0.25);
      return true;
    }
    if (key == LogicalKeyboardKey.keyZ && !isShift) {
      widget.controller.setRate(1.0);
      _showToast('已恢复 1.0x 原速');
      return true;
    }

    if (key == LogicalKeyboardKey.keyD && !isShift) {
      final nextEnabled = !widget.controller.danmakuEnabled;
      widget.controller.updateDanmakuConfig(enabled: nextEnabled);
      _showToast(nextEnabled ? '已开启弹幕' : '已关闭弹幕');
      return true;
    }

    if (key == LogicalKeyboardKey.keyT && !isShift) {
      return _triggerToggleAlwaysOnTop();
    }

    if (key == LogicalKeyboardKey.keyW && !isShift) {
      if (widget.onToggleTheaterMode != null) {
        widget.onToggleTheaterMode!();
        return true;
      }
      return false;
    }

    if (key == LogicalKeyboardKey.pageUp ||
        key == LogicalKeyboardKey.bracketLeft) {
      final action = widget.onPreviousFeedItem ?? widget.onPreviousEpisode;
      if (action != null) {
        action();
        return true;
      }
      return false;
    }

    if (key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.bracketRight) {
      final action = widget.onNextFeedItem ?? widget.onNextEpisode;
      if (action != null) {
        action();
        return true;
      }
      return false;
    }

    if (!isShift) {
      final digit = _digitIndexFromKey(key);
      if (digit != null && widget.controller.duration > Duration.zero) {
        final targetMs =
            (widget.controller.duration.inMilliseconds * digit * 0.1).round();
        final target = Duration(milliseconds: targetMs);
        widget.controller.seek(target);
        _showToast('跳转至 ${digit * 10}% (${_formatDuration(target)})');
        return true;
      }
    }

    return false;
  }

  // ==================== 全屏与弹窗控制 ====================

  Future<void> _toggleFullscreen() async {
    if (widget.onToggleFullscreen != null) {
      widget.onToggleFullscreen!();
      return;
    }
    if (widget.isFullscreen) {
      _exitFullscreen();
    } else {
      await _enterFullscreen();
    }
  }

  Future<void> _enterFullscreen() async {
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.immersiveSticky,
        );
      } catch (_) {
        // 忽略系统方向与沉浸栏切换异常
      }
    }

    if (!mounted) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (ctx, animation, secondaryAnimation) {
          return Scaffold(
            backgroundColor: Colors.black,
            body: YspPlayerSurface(
              controller: widget.controller,
              title: widget.title,
              subtitle: widget.subtitle,
              isFullscreen: true,
              showBackButton: true,
              showFullscreenButton: true,
              onNextEpisode: widget.onNextEpisode,
              windowsSeriesPlayback: widget.windowsSeriesPlayback,
              hasNextEpisode: widget.hasNextEpisode,
              onOpenEpisodeDrawer: widget.onOpenEpisodeDrawer,
              onRequestRetry: widget.onRequestRetry,
            ),
          );
        },
      ),
    );

    if (mounted) {
      widget.controller.onToast = _showToast;
    }

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } catch (_) {
        // 忽略系统方向与沉浸栏恢复异常
      }
    }
  }

  void _exitFullscreen() {
    if (widget.onExitFullscreen != null) {
      widget.onExitFullscreen!();
    } else if (widget.onBack != null) {
      widget.onBack!();
    } else {
      Navigator.of(context, rootNavigator: true).maybePop();
    }
  }

  bool _triggerToggleAlwaysOnTop() {
    if (widget.onToggleAlwaysOnTop != null) {
      widget.onToggleAlwaysOnTop!();
      return true;
    }
    final win = ref.read(desktopWindowServiceProvider);
    if (win.isSupported) {
      win.toggleAlwaysOnTop();
      _showToast(win.isAlwaysOnTop.value ? '窗口已置顶' : '已取消窗口置顶');
      return true;
    }
    return false;
  }

  void _handleBackAction() {
    if (widget.isFullscreen) {
      _exitFullscreen();
    } else if (widget.onBack != null) {
      widget.onBack!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _showDesktopContextMenu(Offset globalPosition) async {
    _focusNode.requestFocus();
    _hideTimer?.cancel();
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    final ctrl = widget.controller;
    final win = ref.read(desktopWindowServiceProvider);
    final isPinned = win.isAlwaysOnTop.value;
    final canPin = widget.onToggleAlwaysOnTop != null || win.isSupported;
    final canFullscreen =
        widget.showFullscreenButton || widget.onToggleFullscreen != null;
    final hasStreamUrl = ctrl.activeStream?.url.trim().isNotEmpty == true;

    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem<String>(
          value: 'play_pause',
          child: Row(
            children: [
              Icon(
                ctrl.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text(ctrl.playing ? '暂停 (Space)' : '播放 (Space)'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'mute',
          child: Row(
            children: [
              Icon(
                ctrl.muted || ctrl.playerVolume <= 0
                    ? Icons.volume_up_rounded
                    : Icons.volume_off_rounded,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text(ctrl.muted || ctrl.playerVolume <= 0 ? '取消静音 (M)' : '静音 (M)'),
            ],
          ),
        ),
        if (canFullscreen)
          PopupMenuItem<String>(
            value: 'fullscreen',
            child: Row(
              children: [
                Icon(
                  widget.isFullscreen
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(widget.isFullscreen ? '退出全屏 (F)' : '全屏播放 (F)'),
              ],
            ),
          ),
        if (widget.onToggleTheaterMode != null && !widget.isFullscreen)
          PopupMenuItem<String>(
            value: 'theater',
            child: Row(
              children: [
                Icon(
                  widget.isTheaterMode
                      ? Icons.view_sidebar_outlined
                      : Icons.crop_landscape_rounded,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text('${widget.isTheaterMode ? '退出剧场模式' : '剧场模式'}${_showLegacyKeyLabels ? ' (W)' : ''}'),
              ],
            ),
          ),
        if (canPin)
          PopupMenuItem<String>(
            value: 'pin',
            child: Row(
              children: [
                Icon(
                  isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text('${isPinned ? '取消窗口置顶' : '窗口置顶'}${_showLegacyKeyLabels ? ' (T)' : ''}'),
              ],
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'danmaku',
          child: Row(
            children: [
              Icon(
                ctrl.danmakuEnabled
                    ? Icons.subtitles_off_outlined
                    : Icons.subtitles_rounded,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text('${ctrl.danmakuEnabled ? '关闭弹幕' : '开启弹幕'}${_showLegacyKeyLabels ? ' (D)' : ''}'),
            ],
          ),
        ),
        if (hasStreamUrl) ...[
          const PopupMenuItem<String>(
            value: 'cast',
            child: Row(
              children: [
                Icon(Icons.cast_rounded, size: 18),
                SizedBox(width: 10),
                Text('DLNA 投屏 / 局域网地址'),
              ],
            ),
          ),
          const PopupMenuItem<String>(
            value: 'copy_url',
            child: Row(
              children: [
                Icon(Icons.copy_rounded, size: 18),
                SizedBox(width: 10),
                Text('复制播放地址'),
              ],
            ),
          ),
        ],
        const PopupMenuItem<String>(
          value: 'settings',
          child: Row(
            children: [
              Icon(Icons.tune_rounded, size: 18),
              SizedBox(width: 10),
              Text('播放设置'),
            ],
          ),
        ),
      ],
    );

    if (!mounted) return;
    switch (selected) {
      case 'play_pause':
        _togglePlayPause();
        break;
      case 'mute':
        await _toggleMuteWithFeedback();
        break;
      case 'fullscreen':
        _toggleFullscreen();
        break;
      case 'theater':
        widget.onToggleTheaterMode?.call();
        break;
      case 'pin':
        _triggerToggleAlwaysOnTop();
        break;
      case 'danmaku':
        final next = !ctrl.danmakuEnabled;
        ctrl.updateDanmakuConfig(enabled: next);
        _showToast(next ? '已开启弹幕' : '已关闭弹幕');
        break;
      case 'cast':
        _openCastSheet();
        break;
      case 'copy_url':
        final url = ctrl.activeStream?.url.trim() ?? '';
        if (url.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: url));
          _showToast('已复制当前视频地址');
        }
        break;
      case 'settings':
        _openSettingsSheet();
        break;
    }
    _restartHideTimer();
  }

  void _openSettingsSheet() {
    _restartHideTimer();
    final ctrl = widget.controller;
    final proxy = ref.read(mediaProxyProvider);
    final useDesktopDrawer = _isDesktop || widget.windowsSeriesPlayback;

    Widget buildSheet(BuildContext ctx) => PlayerSettingsSheet(
      isDesktopPanel: useDesktopDrawer,
      initial: PlayerSettingsData(
        playbackSpeed: ctrl.rate,
        aspectMode: ctrl.aspectMode,
        skipIntroSec: ctrl.skipIntroSec,
        skipOutroSec: ctrl.skipOutroSec,
        loopPlay: ctrl.loopPlay,
        autoPlayNext: ctrl.autoPlayNext,
        sleepTimer: ctrl.sleepPreset,
        sleepRemaining: ctrl.sleepRemaining,
        danmakuEnabled: ctrl.danmakuEnabled,
        danmakuOpacity: ctrl.danmakuOpacity,
        danmakuFontSize: ctrl.danmakuFontSize,
        danmakuAreaRatio: ctrl.danmakuAreaRatio,
        hasDanmaku: ctrl.danmakuItems.isNotEmpty,
        availableStreams: ctrl.availableStreams,
        selectedStreamIndex: ctrl.selectedStreamIndex,
        selectedSubtitleIndex: ctrl.selectedSubtitleIndex,
      ),
      onSpeedChanged: ctrl.setRate,
      onAspectChanged: ctrl.setAspectMode,
      onSkipTimesChanged: ctrl.setSkipTimes,
      onLoopChanged: ctrl.setLoopPlay,
      onAutoNextChanged: ctrl.setAutoPlayNext,
      onSleepTimerChanged: ctrl.setSleepTimer,
      onDanmakuChanged: ({enabled, opacity, fontSize, areaRatio}) {
        ctrl.updateDanmakuConfig(
          enabled: enabled,
          opacity: opacity,
          fontSize: fontSize,
          areaRatio: areaRatio,
        );
      },
      onStreamSelected: (idx) => ctrl.switchQuality(idx, proxyServer: proxy),
      onSubtitleSelected: ctrl.selectSubtitle,
      onSaveSkipAsDefault: (intro, outro) {
        ref.read(appSettingsProvider.notifier).updateSettings(
              (s) => s.copyWith(
                defaultSkipIntroSec: intro,
                defaultSkipOutroSec: outro,
              ),
            );
      },
    );

    if (useDesktopDrawer) {
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: '关闭播放设置',
        barrierColor: Colors.black.withValues(alpha: 0.45),
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (ctx, animation, secondaryAnimation) => Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 14, 14, 14),
            child: SizedBox(
              width: 360,
              child: Material(
                type: MaterialType.transparency,
                child: buildSheet(ctx),
              ),
            ),
          ),
        ),
        transitionBuilder: (ctx, animation, secondaryAnimation, child) {
          final offset = Tween<Offset>(
            begin: const Offset(0.18, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: offset, child: child),
          );
        },
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: buildSheet,
    );
  }

  void _openCastSheet() {
    final stream = widget.controller.activeStream;
    if (stream == null || stream.url.isEmpty) {
      _showToast('当前暂无可供投屏的媒体流地址');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => DlnaCastSheet(
        stream: stream,
        title: widget.subtitle != null && widget.subtitle!.isNotEmpty
            ? '${widget.title} - ${widget.subtitle}'
            : widget.title,
        currentPosition: widget.controller.position,
        totalDuration: widget.controller.duration,
      ),
    );
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds;
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    if (widget.windowsSeriesPlayback) ref.watch(appSettingsProvider);
    final enableDoubleTap = !_locked &&
        (_isDesktop ||
            !widget.immersiveOnly ||
            widget.onImmersiveDoubleTap != null);

    return Focus(
      focusNode: _focusNode,
      autofocus: _isDesktop || widget.isFullscreen || widget.windowsSeriesPlayback,
      onKeyEvent: widget.windowsSeriesPlayback ? _onWindowsSeriesKey : null,
      onFocusChange: widget.windowsSeriesPlayback
          ? (focused) {
              if (!focused) _cancelSeriesKeyHold();
            }
          : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final boxW = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : MediaQuery.of(context).size.width;
          final boxH = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 240.0;

          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (event) {
              _lastPointerKind = event.kind;
              // In series mode the canvas gesture acquires focus itself.
              // Do not steal focus when the click landed on a slider or button.
              if (!widget.windowsSeriesPlayback) _focusNode.requestFocus();
              if (event.kind == PointerDeviceKind.mouse) {
                if ((event.buttons & kBackMouseButton) != 0) {
                  _handleBackAction();
                  return;
                }
                if (event.buttons == kMiddleMouseButton && !_locked) {
                  _toggleMuteWithFeedback();
                }
              }
            },
            onPointerHover: (event) {
              _lastPointerKind = event.kind;
            },
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver.register(
                  event,
                  (PointerSignalEvent resolved) {
                    if (resolved is PointerScrollEvent) {
                      _handlePointerScroll(resolved);
                    }
                  },
                );
              }
            },
            child: MouseRegion(
              cursor: _shouldHideCursor
                  ? SystemMouseCursors.none
                  : SystemMouseCursors.basic,
              onHover: (_) {
                if (widget.immersiveOnly) {
                  if (!_immersivePointerActive) {
                    setState(() => _immersivePointerActive = true);
                  }
                  _restartImmersiveCursorTimer();
                } else {
                  if (!_controlsVisible) {
                    setState(() => _controlsVisible = true);
                  }
                  _restartHideTimer();
                }
              },
              onExit: (_) {
                _controlHoverCount = 0;
                if (!widget.immersiveOnly &&
                    _controlsVisible &&
                    widget.controller.playing &&
                    !_isDraggingSlider) {
                  _restartHideTimer(delay: const Duration(milliseconds: 600));
                }
              },
              child: Container(
                color: Colors.black,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 画布手势层：独立承接视频区域手势与右键菜单，避免外层 DoubleTapGestureRecognizer
                    // 导致顶栏/底栏按钮产生 300ms 双击等待延迟或快点按钮误触全屏。
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        _focusNode.requestFocus();
                        if (_locked) {
                          _toggleControls();
                          return;
                        }
                        if (widget.immersiveOnly || _isMouseLikePointer) {
                          if (!widget.immersiveOnly && !_controlsVisible) {
                            setState(() => _controlsVisible = true);
                          }
                          _togglePlayPause();
                        } else {
                          _toggleControls();
                        }
                      },
                      onDoubleTap: enableDoubleTap
                          ? () {
                              _focusNode.requestFocus();
                              if (_isMouseLikePointer) {
                                if (widget.showFullscreenButton ||
                                    widget.onToggleFullscreen != null) {
                                  _toggleFullscreen();
                                } else {
                                  _togglePlayPause();
                                }
                              } else if (widget.immersiveOnly) {
                                widget.onImmersiveDoubleTap?.call();
                              } else {
                                _togglePlayPause();
                              }
                            }
                          : null,
                      onLongPressStart: _onLongPressStart,
                      onLongPressEnd: (_) => _onLongPressEnd(),
                      onLongPressCancel: _onLongPressEnd,
                      onSecondaryTapUp: _isDesktop && !_locked
                          ? (d) => _showDesktopContextMenu(d.globalPosition)
                          : null,
                      onVerticalDragStart: widget.immersiveOnly
                          ? null
                          : (d) => _onVerticalDragStart(d, boxW),
                      onVerticalDragUpdate: widget.immersiveOnly
                          ? null
                          : (d) => _onVerticalDragUpdate(d, boxH),
                      onVerticalDragEnd:
                          widget.immersiveOnly ? null : _onVerticalDragEnd,
                      onHorizontalDragStart: _onHorizontalDragStart,
                      onHorizontalDragUpdate: (d) =>
                          _onHorizontalDragUpdate(d, boxW),
                      onHorizontalDragEnd: _onHorizontalDragEnd,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // 1. 视频底层画布
                          _buildVideoCanvas(ctrl),

                    // 2. 模拟亮度调节护眼遮罩
                    if (_simulatedBrightnessMask > 0.01)
                      IgnorePointer(
                        child: Container(
                          color: Colors.black
                              .withValues(alpha: _simulatedBrightnessMask),
                        ),
                      ),

                    // 3. 弹幕渲染层
                    DanmakuOverlay(
                      items: ctrl.danmakuItems,
                      position: ctrl.position,
                      isPlaying: ctrl.playing,
                      playbackRate: ctrl.rate,
                      enabled: ctrl.danmakuEnabled,
                      opacity: ctrl.danmakuOpacity,
                      fontSize: ctrl.danmakuFontSize,
                      areaRatio: ctrl.danmakuAreaRatio,
                    ),

                    // 4. 缓冲加载指示器
                    if (ctrl.buffering && ctrl.errorMessage == null)
                      const Center(
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: Colors.white,
                          ),
                        ),
                      ),

                    // 6. 离线缓存极速起播微章
                    if (ctrl.usingLocalCache && !widget.immersiveOnly)
                      Positioned(
                        left: 14,
                        top: _controlsVisible ? 52 : 12,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.green.shade700.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.offline_pin_rounded,
                                  color: Colors.white,
                                  size: 13,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  '本地离线播放',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                    // 7. 居中双击暂停/播放反馈图标
                    if (_centerFeedbackIcon != null)
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              _centerFeedbackIcon,
                              color: Colors.white,
                              size: 40,
                            ),
                          ),
                        ),
                      ),

                    // 8. 手势 HUD（亮度 / 音量 / 进度预览 / 长按倍速）
                    if (_hudType != _GestureHudType.none)
                      _buildGestureHud(ctrl),

                    // 9. 轻提示 Toast 胶囊
                    if (_toastText != null)
                      Positioned(
                        left: 24,
                        bottom: widget.immersiveOnly ? 96 : 64,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              _toastText!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ),
                        ],
                      ),
                    ),

                    // 5. 错误/降级覆盖层（独立于画布双击手势层）
                    if (ctrl.errorMessage != null) _buildErrorOverlay(ctrl),

                    // 10. 标准控制层（独立于画布双击手势层，按钮 0ms 即时响应）
                    if (!widget.immersiveOnly && _controlsVisible)
                      _buildControlsOverlay(ctrl, boxW),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildVideoCanvas(YspPlayerController ctrl) {
    final BoxFit boxFit;
    double? forcedRatio;
    switch (ctrl.aspectMode) {
      case PlayerAspectMode.contain:
        boxFit = BoxFit.contain;
      case PlayerAspectMode.cover:
        boxFit = BoxFit.cover;
      case PlayerAspectMode.fill:
        boxFit = BoxFit.fill;
      case PlayerAspectMode.ratio16x9:
        boxFit = BoxFit.fill;
        forcedRatio = 16 / 9;
      case PlayerAspectMode.ratio4x3:
        boxFit = BoxFit.fill;
        forcedRatio = 4 / 3;
    }

    if (ctrl.usingNativePlayer) {
      final vpCtrl = ctrl.nativeVideoController;
      if (vpCtrl == null || !vpCtrl.value.isInitialized) {
        return const ColoredBox(color: Colors.black);
      }
      final rawSize = vpCtrl.value.size;
      final w = rawSize.width > 0 ? rawSize.width : 16.0;
      final h = rawSize.height > 0 ? rawSize.height : 9.0;
      final nativeSurface = SizedBox.expand(
        child: ClipRect(
          child: FittedBox(
            fit: boxFit,
            alignment: Alignment.center,
            child: SizedBox(
              width: w,
              height: h,
              child: vp.VideoPlayer(vpCtrl),
            ),
          ),
        ),
      );
      if (forcedRatio != null) {
        return Center(
          child: AspectRatio(aspectRatio: forcedRatio, child: nativeSurface),
        );
      }
      return nativeSurface;
    }

    if (!ctrl.isEngineReady || ctrl.videoController == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.smart_display_outlined,
                color: Colors.white54,
                size: 48,
              ),
              const SizedBox(height: 10),
              Text(
                ctrl.activeStream?.url.isNotEmpty == true
                    ? '播放器内核准备中或未绑定原生渲染库'
                    : '准备播放视频流',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final videoWidget = mkv.Video(
      controller: ctrl.videoController!,
      fit: boxFit,
      fill: Colors.black,
      controls: mkv.NoVideoControls,
      wakelock: false,
      pauseUponEnteringBackgroundMode: true,
      resumeUponEnteringForegroundMode: false,
    );

    if (forcedRatio != null) {
      return Center(
        child: AspectRatio(aspectRatio: forcedRatio, child: videoWidget),
      );
    }
    return videoWidget;
  }

  Widget _buildErrorOverlay(YspPlayerController ctrl) {
    return Container(
      color: Colors.black.withValues(alpha: 0.72),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: Colors.amberAccent,
            size: 42,
          ),
          const SizedBox(height: 10),
          Text(
            ctrl.errorMessage ?? '播放失败',
            style: const TextStyle(color: Colors.white, fontSize: 13),
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          if (widget.onRequestRetry != null) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: widget.onRequestRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重新加载'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGestureHud(YspPlayerController ctrl) {
    if (_hudType == _GestureHudType.speed) {
      return Positioned(
        top: widget.immersiveOnly ? 58 : 24,
        left: 0,
        right: 0,
        child: IgnorePointer(
          child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.amberAccent.withValues(alpha: 0.5)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.fast_forward_rounded,
                  color: Colors.amberAccent,
                  size: 18,
                ),
                const SizedBox(width: 6),
                Text(
                  '${_hudValue.toStringAsFixed(1)}x 倍速快进中',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      );
    }

    if (_hudType == _GestureHudType.seek) {
      final diffSec =
          (_seekPreviewPos.inSeconds - _seekStartPos.inSeconds);
      final diffText = diffSec >= 0 ? '+${diffSec}s' : '${diffSec}s';
      return IgnorePointer(
        child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_formatDuration(_seekPreviewPos)} / ${_formatDuration(ctrl.duration)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                diffText,
                style: const TextStyle(
                  color: Colors.lightBlueAccent,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        ),
      );
    }

    final isBrightness = _hudType == _GestureHudType.brightness;
    return IgnorePointer(
      child: Center(
      child: Container(
        width: 170,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isBrightness
                  ? Icons.wb_sunny_rounded
                  : (_hudValue < 0.02
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded),
              color: Colors.white,
              size: 28,
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _hudValue.clamp(0.0, 1.0),
                minHeight: 5,
                backgroundColor: Colors.white24,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${isBrightness ? '亮度' : '音量'} ${(_hudValue * 100).round()}%',
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildControlsOverlay(YspPlayerController ctrl, double boxW) {
    if (_locked) {
      return Stack(
        children: [
          Positioned(
            left: 16,
            top: 0,
            bottom: 0,
            child: Center(
              child: IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.65),
                  foregroundColor: Colors.white,
                ),
                tooltip: '解锁屏幕',
                onPressed: () {
                  setState(() => _locked = false);
                  _restartHideTimer();
                },
                icon: const Icon(Icons.lock_open_rounded),
              ),
            ),
          ),
        ],
      );
    }

    final totalMs = ctrl.duration.inMilliseconds.toDouble();
    final safeTotalMs = totalMs > 0 ? totalMs : 1.0;
    final currentMs = _isDraggingSlider
        ? _draggingSliderMs
        : ctrl.position.inMilliseconds.toDouble().clamp(0.0, safeTotalMs);
    final bufferFraction =
        (ctrl.buffer.inMilliseconds / safeTotalMs).clamp(0.0, 1.0);

    return SafeArea(
      top: widget.isFullscreen,
      bottom: widget.isFullscreen,
      child: Column(
        children: [
          // 顶部渐变控制栏（鼠标悬停时暂停自动隐藏）
          MouseRegion(
            onEnter: (_) => _setHoveringControls(true),
            onExit: (_) => _setHoveringControls(false),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 30),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.55, 1.0],
                  colors: [
                    Color(0xE8000000),
                    Color(0x94000000),
                    Color(0x00000000),
                  ],
                ),
              ),
            child: Row(
              children: [
                if (widget.showBackButton)
                  IconButton(
                    tooltip: widget.isFullscreen ? '退出全屏' : '返回',
                    color: Colors.white,
                    onPressed: widget.isFullscreen
                        ? _exitFullscreen
                        : (widget.onBack ??
                              () => Navigator.of(context).maybePop()),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (widget.subtitle != null &&
                          widget.subtitle!.isNotEmpty)
                        Text(
                          widget.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
                if (ctrl.sleepRemaining != null)
                  Container(
                    margin: const EdgeInsets.only(right: 4),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black45,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${ctrl.sleepRemaining!.inMinutes + 1}分后关',
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ...widget.extraTopActions,
                IconButton(
                  tooltip: ctrl.danmakuEnabled ? '关闭弹幕' : '开启弹幕',
                  color: ctrl.danmakuEnabled ? Colors.lightBlueAccent : Colors.white70,
                  onPressed: () {
                    ctrl.updateDanmakuConfig(enabled: !ctrl.danmakuEnabled);
                    _restartHideTimer();
                  },
                  icon: Icon(
                    ctrl.danmakuEnabled
                        ? Icons.subtitles_rounded
                        : Icons.subtitles_off_outlined,
                  ),
                ),
                if (_isDesktop &&
                    !widget.windowsSeriesPlayback &&
                    widget.onToggleTheaterMode != null &&
                    !widget.isFullscreen)
                  IconButton(
                    key: const Key('desktop_theater_button'),
                    tooltip: '${widget.isTheaterMode ? '退出剧场模式' : '剧场模式'}${_showLegacyKeyLabels ? ' (W)' : ''}',
                    color: widget.isTheaterMode
                        ? Colors.lightBlueAccent
                        : Colors.white,
                    onPressed: () {
                      widget.onToggleTheaterMode!();
                      _restartHideTimer();
                    },
                    icon: Icon(
                      widget.isTheaterMode
                          ? Icons.view_sidebar_outlined
                          : Icons.crop_landscape_rounded,
                    ),
                  ),
                if (_isDesktop &&
                    (widget.onToggleAlwaysOnTop != null ||
                        ref.read(desktopWindowServiceProvider).isSupported))
                  ValueListenableBuilder<bool>(
                    valueListenable:
                        ref.watch(desktopWindowServiceProvider).isAlwaysOnTop,
                    builder: (context, isPinned, _) => IconButton(
                      key: const Key('desktop_pin_button'),
                      tooltip: '${isPinned ? '取消窗口置顶' : '窗口置顶'}${_showLegacyKeyLabels ? ' (T)' : ''}',
                      color: isPinned ? Colors.amberAccent : Colors.white,
                      onPressed: () {
                        _triggerToggleAlwaysOnTop();
                        _restartHideTimer();
                      },
                      icon: Icon(
                        isPinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'DLNA 投屏',
                  color: Colors.white,
                  onPressed: _openCastSheet,
                  icon: const Icon(Icons.cast_rounded),
                ),
                IconButton(
                  tooltip: '播放设置',
                  color: Colors.white,
                  onPressed: _openSettingsSheet,
                  icon: const Icon(Icons.more_vert_rounded),
                ),
              ],
            ),
            ),
          ),

          // 中间区域（仅非桌面端全屏提供触摸锁屏按钮）
          Expanded(
            child: Stack(
              children: [
                if (widget.isFullscreen && !_isDesktop)
                  Positioned(
                    left: 12,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IconButton(
                        tooltip: '锁定手势',
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black45,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => setState(() => _locked = true),
                        icon: const Icon(Icons.lock_outline_rounded),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // 底部渐变进度与控制栏（鼠标悬停时暂停自动隐藏）
          MouseRegion(
            onEnter: (_) => _setHoveringControls(true),
            onExit: (_) => _setHoveringControls(false),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 38, 14, 10),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  stops: [0.0, 0.58, 1.0],
                  colors: [
                    Color(0xEE000000),
                    Color(0xA6000000),
                    Color(0x00000000),
                  ],
                ),
              ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 双层进度条（底缓冲轨道 + 可拖动滑块）
                SizedBox(
                  height: 28,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: bufferFraction,
                            minHeight: 3,
                            backgroundColor: Colors.white24,
                            color: Colors.white54,
                          ),
                        ),
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14,
                          ),
                          activeTrackColor: widget.windowsSeriesPlayback
                              ? AppTheme.netflixRed
                              : Theme.of(context).colorScheme.primary,
                          inactiveTrackColor: Colors.transparent,
                          thumbColor: widget.windowsSeriesPlayback
                              ? AppTheme.netflixRed
                              : Colors.white,
                        ),
                        child: Slider(
                          value: currentMs,
                          min: 0.0,
                          max: safeTotalMs,
                          onChangeStart: (v) {
                            _hideTimer?.cancel();
                            setState(() {
                              _isDraggingSlider = true;
                              _draggingSliderMs = v;
                            });
                          },
                          onChanged: (v) {
                            setState(() => _draggingSliderMs = v);
                          },
                          onChangeEnd: (v) {
                            setState(() => _isDraggingSlider = false);
                            ctrl.seek(Duration(milliseconds: v.round()));
                            _restartHideTimer();
                          },
                        ),
                      ),
                    ],
                  ),
                ),

                Row(
                  children: [
                    IconButton(
                      tooltip: ctrl.playing ? '暂停' : '播放',
                      color: Colors.white,
                      onPressed: _togglePlayPause,
                      icon: Icon(
                        ctrl.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 26,
                      ),
                    ),
                    if (widget.hasNextEpisode && widget.onNextEpisode != null)
                      if (widget.windowsSeriesPlayback && boxW >= 630)
                        TextButton.icon(
                          key: const ValueKey('series-next'),
                          style: TextButton.styleFrom(foregroundColor: Colors.white),
                          onPressed: widget.onNextEpisode,
                          icon: const Icon(Icons.skip_next_rounded),
                          label: const Text('下一集'),
                        )
                      else
                        IconButton(
                          key: widget.windowsSeriesPlayback
                              ? const ValueKey('series-next')
                              : null,
                          tooltip: '下一集',
                          color: Colors.white,
                          onPressed: widget.onNextEpisode,
                          icon: const Icon(Icons.skip_next_rounded),
                        ),
                    Text(
                      '${_formatDuration(Duration(milliseconds: currentMs.round()))} / ${_formatDuration(ctrl.duration)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                      ),
                    ),
                    if (_isDesktop && boxW >= 380) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        key: const Key('desktop_mute_button'),
                        tooltip: ctrl.muted || ctrl.playerVolume <= 0
                            ? '取消静音 (M)'
                            : '静音 (M)',
                        color: Colors.white,
                        onPressed: _toggleMuteWithFeedback,
                        icon: Icon(
                          ctrl.muted || ctrl.playerVolume <= 0
                              ? Icons.volume_off_rounded
                              : (ctrl.playerVolume < 50
                                    ? Icons.volume_down_rounded
                                    : Icons.volume_up_rounded),
                          size: 20,
                        ),
                      ),
                      if (boxW >= 520)
                        SizedBox(
                          width: 84,
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 2.5,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 5,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 11,
                              ),
                              activeTrackColor: Colors.white,
                              inactiveTrackColor: Colors.white30,
                              thumbColor: Colors.white,
                            ),
                            child: Slider(
                              key: const Key('desktop_volume_slider'),
                              value: ctrl.muted
                                  ? 0.0
                                  : ctrl.playerVolume.clamp(0.0, 100.0),
                              min: 0.0,
                              max: 100.0,
                              onChanged: (v) {
                                ctrl.setVolume(v);
                                _restartHideTimer();
                              },
                            ),
                          ),
                        ),
                    ],
                    const Spacer(),
                    if (_isDesktop || widget.windowsSeriesPlayback)
                      PopupMenuButton<double>(
                        tooltip: '播放速度',
                        color: const Color(0xF2181818),
                        surfaceTintColor: Colors.transparent,
                        offset: const Offset(0, -280),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: const BorderSide(color: Color(0x28FFFFFF)),
                        ),
                        onSelected: (rate) {
                          ctrl.setRate(rate);
                          _showToast('倍速 ${rate}x');
                          _restartHideTimer();
                        },
                        itemBuilder: (_) => [
                          for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0])
                            PopupMenuItem<double>(
                              value: s,
                              height: 36,
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 18,
                                    child: (ctrl.rate - s).abs() < 0.05
                                        ? const Icon(
                                            Icons.check_rounded,
                                            size: 16,
                                            color: AppTheme.netflixRed,
                                          )
                                        : null,
                                  ),
                                  Text(
                                    '${s}x',
                                    style: TextStyle(
                                      color: (ctrl.rate - s).abs() < 0.05
                                          ? Colors.white
                                          : Colors.white70,
                                      fontSize: 13,
                                      fontWeight: (ctrl.rate - s).abs() < 0.05
                                          ? FontWeight.w800
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Text(
                            ctrl.rate == 1.0 ? '倍速' : '${ctrl.rate}x',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                    else
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(44, 32),
                        ),
                        onPressed: _openSettingsSheet,
                        child: Text(
                          ctrl.rate == 1.0 ? '倍速' : '${ctrl.rate}x',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    if (ctrl.availableStreams.length > 1)
                      if (_isDesktop || widget.windowsSeriesPlayback)
                        PopupMenuButton<int>(
                          tooltip: '切换清晰度',
                          color: const Color(0xF2181818),
                          surfaceTintColor: Colors.transparent,
                          offset: Offset(
                            0,
                            -(ctrl.availableStreams.length * 38.0 + 18.0)
                                .clamp(100.0, 280.0),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: const BorderSide(color: Color(0x28FFFFFF)),
                          ),
                          onSelected: (idx) {
                            final proxy = ref.read(mediaProxyProvider);
                            unawaited(
                              ctrl.switchQuality(idx, proxyServer: proxy),
                            );
                            _restartHideTimer();
                          },
                          itemBuilder: (_) => [
                            for (var i = 0; i < ctrl.availableStreams.length; i++)
                              PopupMenuItem<int>(
                                value: i,
                                height: 36,
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 18,
                                      child: i == ctrl.selectedStreamIndex
                                          ? const Icon(
                                              Icons.check_rounded,
                                              size: 16,
                                              color: AppTheme.netflixRed,
                                            )
                                          : null,
                                    ),
                                    Text(
                                      ctrl.availableStreams[i].quality ??
                                          '线路 ${i + 1}',
                                      style: TextStyle(
                                        color: i == ctrl.selectedStreamIndex
                                            ? Colors.white
                                            : Colors.white70,
                                        fontSize: 13,
                                        fontWeight:
                                            i == ctrl.selectedStreamIndex
                                                ? FontWeight.w800
                                                : FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            child: Text(
                              ctrl.activeStream?.quality ?? '清晰度',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        )
                      else
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(44, 32),
                          ),
                          onPressed: _openSettingsSheet,
                          child: Text(
                            ctrl.activeStream?.quality ?? '清晰度',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    if ((widget.isFullscreen || widget.windowsSeriesPlayback) &&
                        widget.onOpenEpisodeDrawer != null)
                      TextButton(
                        key: widget.windowsSeriesPlayback
                            ? const ValueKey('series-episode-picker')
                            : null,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(44, 32),
                        ),
                        onPressed: widget.onOpenEpisodeDrawer,
                        child: const Text('选集', style: TextStyle(fontSize: 12)),
                      ),
                    if (widget.showFullscreenButton)
                      IconButton(
                        tooltip: widget.isFullscreen ? '退出全屏' : '全屏播放',
                        color: Colors.white,
                        onPressed: _toggleFullscreen,
                        icon: Icon(
                          widget.isFullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                        ),
                      ),
                  ],
                ),
              ],
            ),
            ),
          ),
        ],
      ),
    );
  }
}

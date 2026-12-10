import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

/// 活跃中的滚动或悬停弹幕渲染实体。
class _ActiveDanmaku {
  _ActiveDanmaku({
    required this.item,
    required this.trackIndex,
    required this.spawnTimeSec,
    required this.durationSec,
    required this.estimatedWidth,
    required this.color,
  });

  final DanmakuItem item;
  final int trackIndex;
  final double spawnTimeSec;
  final double durationSec;
  final double estimatedWidth;
  final Color color;
}

/// 高性能自定义弹幕叠加层（支持滚动、顶部悬停、底部悬停及多轨道防重叠渲染）。
class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({
    super.key,
    required this.items,
    required this.position,
    required this.isPlaying,
    this.playbackRate = 1.0,
    this.enabled = true,
    this.opacity = 0.85,
    this.fontSize = 16.0,
    this.areaRatio = 0.5,
  });

  /// 全部弹幕数据源（建议按时间升序排列）。
  final List<DanmakuItem> items;

  /// 当前视频播放时间进度。
  final Duration position;

  /// 当前是否正在播放。
  final bool isPlaying;

  /// 当前倍速（同步控制弹幕流速）。
  final double playbackRate;

  /// 是否显示弹幕。
  final bool enabled;

  /// 不透明度（0.2 ~ 1.0）。
  final double opacity;

  /// 弹幕字号。
  final double fontSize;

  /// 滚动弹幕最大占屏比例（0.25 ~ 1.0）。
  final double areaRatio;

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final List<_ActiveDanmaku> _active = [];
  late List<DanmakuItem> _sortedItems;
  int _cursor = 0;

  /// 以视频时间轴为基准的平滑运行时间（秒）。
  double _virtualTimeSec = 0.0;
  Duration? _lastTickElapsed;

  /// 滚动弹幕与悬停弹幕基础显示时长（秒）。
  static const double _scrollBaseDurationSec = 7.2;
  static const double _pinnedDurationSec = 4.0;

  @override
  void initState() {
    super.initState();
    _sortedItems = _sortDanmaku(widget.items);
    _virtualTimeSec = widget.position.inMilliseconds / 1000.0;
    _resetCursorForTime(_virtualTimeSec);
    _ticker = createTicker(_onTick);
    if (widget.enabled && widget.isPlaying) {
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(covariant DanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!identical(oldWidget.items, widget.items)) {
      _sortedItems = _sortDanmaku(widget.items);
      _active.clear();
      _virtualTimeSec = widget.position.inMilliseconds / 1000.0;
      _resetCursorForTime(_virtualTimeSec);
    }

    final posSec = widget.position.inMilliseconds / 1000.0;
    // 若用户拖放进度或发生了较大时间跳变（超过 1.2 秒），重同步时间游标
    if ((posSec - _virtualTimeSec).abs() > 1.2) {
      _virtualTimeSec = posSec;
      _active.clear();
      _resetCursorForTime(posSec);
    }

    final shouldTick = widget.enabled && widget.isPlaying;
    if (shouldTick && !_ticker.isActive) {
      _lastTickElapsed = null;
      _ticker.start();
    } else if (!shouldTick && _ticker.isActive) {
      _ticker.stop();
      _lastTickElapsed = null;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  List<DanmakuItem> _sortDanmaku(List<DanmakuItem> raw) {
    if (raw.isEmpty) return const [];
    final copy = List<DanmakuItem>.from(raw);
    copy.sort((a, b) => a.timeSec.compareTo(b.timeSec));
    return copy;
  }

  void _resetCursorForTime(double timeSec) {
    var idx = 0;
    while (idx < _sortedItems.length && _sortedItems[idx].timeSec < timeSec - 0.5) {
      idx++;
    }
    _cursor = idx;
  }

  void _onTick(Duration elapsed) {
    if (!widget.enabled) return;
    if (_lastTickElapsed == null) {
      _lastTickElapsed = elapsed;
      return;
    }
    final dtSec = (elapsed - _lastTickElapsed!).inMicroseconds / 1000000.0;
    _lastTickElapsed = elapsed;
    if (dtSec <= 0 || dtSec > 0.5) return;

    _virtualTimeSec += dtSec * widget.playbackRate.clamp(0.5, 5.0);
    _spawnDueDanmaku();
    _pruneExpiredDanmaku();
    if (mounted) {
      setState(() {});
    }
  }

  void _spawnDueDanmaku() {
    if (_sortedItems.isEmpty) return;
    while (_cursor < _sortedItems.length &&
        _sortedItems[_cursor].timeSec <= _virtualTimeSec) {
      final item = _sortedItems[_cursor];
      _cursor++;
      if (item.text.trim().isEmpty) continue;
      // 控制同屏并发弹幕密度上限，避免极端弹幕风暴阻塞绘制
      if (_active.length >= 80) continue;

      final estWidth = _estimateTextWidth(item.text, widget.fontSize);
      final duration = item.mode == DanmakuMode.scroll
          ? _scrollBaseDurationSec
          : _pinnedDurationSec;

      final track = _allocateTrack(item.mode, estWidth, duration);
      if (track < 0) continue;

      _active.add(
        _ActiveDanmaku(
          item: item,
          trackIndex: track,
          spawnTimeSec: _virtualTimeSec,
          durationSec: duration,
          estimatedWidth: estWidth,
          color: _parseHexColor(item.colorHex),
        ),
      );
    }
  }

  void _pruneExpiredDanmaku() {
    _active.removeWhere(
      (d) => (_virtualTimeSec - d.spawnTimeSec) >= d.durationSec,
    );
  }

  int _allocateTrack(DanmakuMode mode, double width, double duration) {
    final maxTracks = mode == DanmakuMode.scroll ? 16 : 6;
    for (var track = 0; track < maxTracks; track++) {
      var occupied = false;
      for (final other in _active) {
        if (other.item.mode != mode || other.trackIndex != track) continue;
        if (mode != DanmakuMode.scroll) {
          occupied = true;
          break;
        }
        // 滚动轨道防追尾判定：前一条至少走过自身宽度+安全间距
        final age = _virtualTimeSec - other.spawnTimeSec;
        final progress = age / other.durationSec;
        if (progress < 0.22) {
          occupied = true;
          break;
        }
      }
      if (!occupied) return track;
    }
    // 全部轨道已满时回退随机轨道以不丢失关键弹幕
    return math.Random().nextInt(maxTracks);
  }

  double _estimateTextWidth(String text, double fontSize) {
    var width = 0.0;
    for (final rune in text.runes) {
      width += rune > 127 ? fontSize * 1.05 : fontSize * 0.62;
    }
    return width + 12.0;
  }

  Color _parseHexColor(String hex) {
    final cleaned = hex.replaceAll('#', '').trim();
    if (cleaned.length == 6) {
      final val = int.tryParse('FF$cleaned', radix: 16);
      if (val != null) return Color(val);
    } else if (cleaned.length == 8) {
      final val = int.tryParse(cleaned, radix: 16);
      if (val != null) return Color(val);
    }
    return Colors.white;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _active.isEmpty) {
      return const SizedBox.shrink();
    }

    return IgnorePointer(
      child: RepaintBoundary(
        child: Opacity(
          opacity: widget.opacity.clamp(0.15, 1.0),
          child: CustomPaint(
            painter: _DanmakuPainter(
              activeItems: _active,
              virtualTimeSec: _virtualTimeSec,
              fontSize: widget.fontSize,
              areaRatio: widget.areaRatio,
            ),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }
}

class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter({
    required this.activeItems,
    required this.virtualTimeSec,
    required this.fontSize,
    required this.areaRatio,
  });

  final List<_ActiveDanmaku> activeItems;
  final double virtualTimeSec;
  final double fontSize;
  final double areaRatio;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final lineHeight = fontSize * 1.42;
    final usableHeight = (size.height * areaRatio.clamp(0.25, 1.0))
        .clamp(lineHeight, size.height);
    final maxScrollTracks = math.max(1, (usableHeight / lineHeight).floor());
    final maxPinnedTracks = math.max(1, (size.height * 0.35 / lineHeight).floor());

    for (final entry in activeItems) {
      final progress =
          ((virtualTimeSec - entry.spawnTimeSec) / entry.durationSec)
              .clamp(0.0, 1.0);

      double x;
      double y;
      switch (entry.item.mode) {
        case DanmakuMode.scroll:
          final track = entry.trackIndex % maxScrollTracks;
          x = size.width -
              progress * (size.width + entry.estimatedWidth + 24.0);
          y = 8.0 + track * lineHeight;
        case DanmakuMode.top:
          final track = entry.trackIndex % maxPinnedTracks;
          x = (size.width - entry.estimatedWidth) * 0.5;
          y = 10.0 + track * lineHeight;
        case DanmakuMode.bottom:
          final track = entry.trackIndex % maxPinnedTracks;
          x = (size.width - entry.estimatedWidth) * 0.5;
          y = size.height - 16.0 - (track + 1) * lineHeight;
      }

      if (y < 0 || y + lineHeight > size.height) continue;

      final textPainter = TextPainter(
        text: TextSpan(
          text: entry.item.text,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            color: entry.color,
            shadows: const [
              Shadow(
                offset: Offset(1.0, 1.0),
                blurRadius: 2.0,
                color: Color(0xCC000000),
              ),
              Shadow(
                offset: Offset(-0.6, -0.6),
                blurRadius: 1.5,
                color: Color(0x99000000),
              ),
            ],
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();

      if (entry.item.mode != DanmakuMode.scroll) {
        x = (size.width - textPainter.width) * 0.5;
      }
      textPainter.paint(canvas, Offset(x, y));
    }
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) => true;
}

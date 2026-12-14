import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

/// 视频画面填充与比例模式。
enum PlayerAspectMode {
  /// 自适应原始比例完整居中显示。
  contain('适应'),

  /// 等比裁切铺满屏幕。
  cover('铺满'),

  /// 强制拉伸填满画面。
  fill('拉伸'),

  /// 锁定 16:9 宽屏比例。
  ratio16x9('16:9'),

  /// 锁定 4:3 经典比例。
  ratio4x3('4:3');

  const PlayerAspectMode(this.label);

  /// 中文展示标签。
  final String label;
}

/// 定时关闭选项枚举。
enum SleepTimerPreset {
  off(0, '关闭'),
  afterCurrent(-1, '播完本集'),
  min15(15, '15分'),
  min30(30, '30分'),
  min60(60, '60分');

  const SleepTimerPreset(this.minutes, this.label);

  /// 分钟数（0 表示关闭，-1 表示播完当前集后暂停）。
  final int minutes;

  /// 中文标签。
  final String label;
}

/// 播放器设置弹窗状态快照。
class PlayerSettingsData {
  const PlayerSettingsData({
    required this.playbackSpeed,
    required this.aspectMode,
    required this.skipIntroSec,
    required this.skipOutroSec,
    required this.loopPlay,
    required this.autoPlayNext,
    required this.sleepTimer,
    required this.danmakuEnabled,
    required this.danmakuOpacity,
    required this.danmakuFontSize,
    required this.danmakuAreaRatio,
    required this.availableStreams,
    required this.selectedStreamIndex,
    required this.selectedSubtitleIndex,
    this.hasDanmaku = false,
    this.sleepRemaining,
  });

  final double playbackSpeed;
  final PlayerAspectMode aspectMode;
  final int skipIntroSec;
  final int skipOutroSec;
  final bool loopPlay;
  final bool autoPlayNext;
  final SleepTimerPreset sleepTimer;
  final bool danmakuEnabled;
  final double danmakuOpacity;
  final double danmakuFontSize;
  final double danmakuAreaRatio;
  final List<PlayableStream> availableStreams;
  final int selectedStreamIndex;
  final int selectedSubtitleIndex;
  final bool hasDanmaku;
  final Duration? sleepRemaining;
}

/// 打开重设计后的影院暗黑磨砂「播放设置」面板。
Future<void> showPlayerSettingsSheet(
  BuildContext context, {
  required PlayerSettingsData initial,
  required ValueChanged<double> onSpeedChanged,
  required ValueChanged<PlayerAspectMode> onAspectChanged,
  required void Function(int introSec, int outroSec) onSkipTimesChanged,
  required ValueChanged<bool> onLoopChanged,
  required ValueChanged<bool> onAutoNextChanged,
  required ValueChanged<SleepTimerPreset> onSleepTimerChanged,
  required void Function({
    bool? enabled,
    double? opacity,
    double? fontSize,
    double? areaRatio,
  }) onDanmakuChanged,
  required ValueChanged<int> onStreamSelected,
  required ValueChanged<int> onSubtitleSelected,
  void Function(int introSec, int outroSec)? onSaveSkipAsDefault,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => PlayerSettingsSheet(
      initial: initial,
      onSpeedChanged: onSpeedChanged,
      onAspectChanged: onAspectChanged,
      onSkipTimesChanged: onSkipTimesChanged,
      onLoopChanged: onLoopChanged,
      onAutoNextChanged: onAutoNextChanged,
      onSleepTimerChanged: onSleepTimerChanged,
      onDanmakuChanged: onDanmakuChanged,
      onStreamSelected: onStreamSelected,
      onSubtitleSelected: onSubtitleSelected,
      onSaveSkipAsDefault: onSaveSkipAsDefault,
    ),
  );
}

/// 影院深邃暗黑磨砂「播放设置」面板：分组明晰、比例匀称，与黑色沉浸播控画面浑然一体。
class PlayerSettingsSheet extends StatefulWidget {
  const PlayerSettingsSheet({
    super.key,
    required this.initial,
    required this.onSpeedChanged,
    required this.onAspectChanged,
    required this.onSkipTimesChanged,
    required this.onLoopChanged,
    required this.onAutoNextChanged,
    required this.onSleepTimerChanged,
    required this.onDanmakuChanged,
    required this.onStreamSelected,
    required this.onSubtitleSelected,
    this.onSaveSkipAsDefault,
    this.isDesktopPanel = false,
  });

  final PlayerSettingsData initial;
  final ValueChanged<double> onSpeedChanged;
  final ValueChanged<PlayerAspectMode> onAspectChanged;
  final void Function(int introSec, int outroSec) onSkipTimesChanged;
  final ValueChanged<bool> onLoopChanged;
  final ValueChanged<bool> onAutoNextChanged;
  final ValueChanged<SleepTimerPreset> onSleepTimerChanged;
  final void Function({
    bool? enabled,
    double? opacity,
    double? fontSize,
    double? areaRatio,
  }) onDanmakuChanged;
  final ValueChanged<int> onStreamSelected;
  final ValueChanged<int> onSubtitleSelected;
  final void Function(int introSec, int outroSec)? onSaveSkipAsDefault;
  final bool isDesktopPanel;

  @override
  State<PlayerSettingsSheet> createState() => _PlayerSettingsSheetState();
}

class _PlayerSettingsSheetState extends State<PlayerSettingsSheet> {
  static const Color _sheetBg = Color(0xF5141414);
  static const Color _cardBg = Color(0xFF1F1F1F);
  static const Color _chipBg = Color(0xFF2B2B2B);
  static const Color _chipSelectedBg = Colors.white;
  static const Color _chipSelectedFg = Color(0xFF0A0A0A);

  static const List<double> _speeds = [
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    2.0,
    3.0,
  ];

  static const List<PlayerAspectMode> _compactAspectModes = [
    PlayerAspectMode.contain,
    PlayerAspectMode.cover,
    PlayerAspectMode.ratio16x9,
    PlayerAspectMode.ratio4x3,
  ];

  late double _speed;
  late PlayerAspectMode _aspectMode;
  late int _skipIntroSec;
  late int _skipOutroSec;
  late bool _loopPlay;
  late bool _autoPlayNext;
  late SleepTimerPreset _sleepTimer;
  late bool _danmakuEnabled;
  late double _danmakuOpacity;
  late double _danmakuFontSize;
  late int _selectedStreamIndex;
  late int _selectedSubtitleIndex;

  @override
  void initState() {
    super.initState();
    final d = widget.initial;
    _speed = d.playbackSpeed;
    _aspectMode = d.aspectMode;
    _skipIntroSec = d.skipIntroSec;
    _skipOutroSec = d.skipOutroSec;
    _loopPlay = d.loopPlay;
    _autoPlayNext = d.autoPlayNext;
    _sleepTimer = d.sleepTimer;
    _danmakuEnabled = d.danmakuEnabled;
    _danmakuOpacity = d.danmakuOpacity;
    _danmakuFontSize = d.danmakuFontSize;
    _selectedStreamIndex = d.selectedStreamIndex;
    _selectedSubtitleIndex = d.selectedSubtitleIndex;
  }

  @override
  Widget build(BuildContext context) {
    final currentStream = widget.initial.availableStreams.isNotEmpty
        ? widget.initial.availableStreams[_selectedStreamIndex.clamp(
            0,
            widget.initial.availableStreams.length - 1,
          )]
        : null;
    final subtitles = currentStream?.subtitles ?? const <SubtitleTrack>[];
    final hasMultipleStreams = widget.initial.availableStreams.length > 1;
    final hasValidStream =
        currentStream != null && currentStream.url.trim().isNotEmpty;

    final desktop = widget.isDesktopPanel;
    return Container(
      constraints: desktop
          ? const BoxConstraints.expand()
          : BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.78,
            ),
      decoration: BoxDecoration(
        color: _sheetBg,
        borderRadius: desktop
            ? BorderRadius.circular(14)
            : const BorderRadius.vertical(top: Radius.circular(24)),
        border: desktop
            ? Border.all(
                color: Colors.white.withValues(alpha: 0.14),
                width: 0.9,
              )
            : Border(
                top: BorderSide(
                  color: Colors.white.withValues(alpha: 0.1),
                  width: 0.75,
                ),
              ),
        boxShadow: desktop
            ? const [
                BoxShadow(
                  color: Color(0xAA000000),
                  blurRadius: 28,
                  offset: Offset(-8, 0),
                ),
              ]
            : null,
      ),
      child: SafeArea(
        top: false,
        bottom: !desktop,
        child: Column(
          mainAxisSize: desktop ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (!desktop) ...[
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
            // 顶部极简标题栏
            Padding(
              padding: EdgeInsets.fromLTRB(20, desktop ? 16 : 12, 16, 10),
              child: Row(
                children: [
                  const Text(
                    '播放设置',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close_rounded,
                        color: Colors.white70,
                        size: 18,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 分组 1：速度与画面
                    _DarkGroupCard(
                      children: [
                        _buildSectionHeader(
                          '播放速度',
                          trailing: '${_formatSpeed(_speed)}x',
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 34,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _speeds.length,
                            separatorBuilder: (_, _) => const SizedBox(width: 8),
                            itemBuilder: (_, idx) {
                              final rate = _speeds[idx];
                              final selected = (rate - _speed).abs() < 0.01;
                              return _DarkCapsuleChip(
                                label: '${_formatSpeed(rate)}x',
                                selected: selected,
                                onTap: () {
                                  setState(() => _speed = rate);
                                  widget.onSpeedChanged(rate);
                                },
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 16),
                        _buildSectionHeader(
                          '画面比例',
                          trailing: _aspectMode.label,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            for (var i = 0;
                                i < _compactAspectModes.length;
                                i++) ...[
                              if (i > 0) const SizedBox(width: 8),
                              Expanded(
                                child: _DarkCapsuleChip(
                                  label: _compactAspectModes[i].label,
                                  selected:
                                      _aspectMode == _compactAspectModes[i],
                                  expanded: true,
                                  onTap: () {
                                    setState(
                                      () => _aspectMode = _compactAspectModes[i],
                                    );
                                    widget.onAspectChanged(
                                      _compactAspectModes[i],
                                    );
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (hasMultipleStreams) ...[
                          const SizedBox(height: 16),
                          _buildSectionHeader('清晰度'),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 34,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount:
                                  widget.initial.availableStreams.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (_, i) {
                                final stream =
                                    widget.initial.availableStreams[i];
                                final label =
                                    (stream.quality?.isNotEmpty ?? false)
                                    ? stream.quality!
                                    : '线路 ${i + 1}';
                                return _DarkCapsuleChip(
                                  label: label,
                                  selected: _selectedStreamIndex == i,
                                  onTap: () {
                                    setState(() => _selectedStreamIndex = i);
                                    widget.onStreamSelected(i);
                                  },
                                );
                              },
                            ),
                          ),
                        ],
                        if (subtitles.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          _buildSectionHeader('外挂字幕'),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 34,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                _DarkCapsuleChip(
                                  label: '关闭',
                                  selected: _selectedSubtitleIndex < 0,
                                  onTap: () {
                                    setState(
                                      () => _selectedSubtitleIndex = -1,
                                    );
                                    widget.onSubtitleSelected(-1);
                                  },
                                ),
                                for (var i = 0; i < subtitles.length; i++) ...[
                                  const SizedBox(width: 8),
                                  _DarkCapsuleChip(
                                    label: subtitles[i].label.isNotEmpty
                                        ? subtitles[i].label
                                        : '字幕 ${i + 1}',
                                    selected: _selectedSubtitleIndex == i,
                                    onTap: () {
                                      setState(
                                        () => _selectedSubtitleIndex = i,
                                      );
                                      widget.onSubtitleSelected(i);
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),

                    const SizedBox(height: 12),

                    // 分组 2：播放控制
                    _DarkGroupCard(
                      padding: EdgeInsets.zero,
                      children: [
                        _DarkSwitchRow(
                          title: '单集循环播放',
                          value: _loopPlay,
                          onChanged: (v) {
                            setState(() => _loopPlay = v);
                            widget.onLoopChanged(v);
                          },
                        ),
                        _darkDivider(),
                        _DarkSwitchRow(
                          title: '自动连播下一集',
                          value: _autoPlayNext,
                          onChanged: (v) {
                            setState(() => _autoPlayNext = v);
                            widget.onAutoNextChanged(v);
                          },
                        ),
                        _darkDivider(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Text(
                                    '定时关闭',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const Spacer(),
                                  if (_sleepTimer != SleepTimerPreset.off)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.14,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: Text(
                                        widget.initial.sleepRemaining != null
                                            ? '剩 ${widget.initial.sleepRemaining!.inMinutes + 1} 分'
                                            : _sleepTimer.label,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 34,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: SleepTimerPreset.values.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (_, idx) {
                                    final preset = SleepTimerPreset.values[idx];
                                    return _DarkCapsuleChip(
                                      label: preset.label,
                                      selected: _sleepTimer == preset,
                                      onTap: () {
                                        setState(() => _sleepTimer = preset);
                                        widget.onSleepTimerChanged(preset);
                                      },
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    // 分组 3：紧凑跳过片头片尾
                    _DarkGroupCard(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      children: [
                        Row(
                          children: [
                            const Text(
                              '片头片尾',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            if (widget.onSaveSkipAsDefault != null)
                              GestureDetector(
                                onTap: () {
                                  widget.onSaveSkipAsDefault!(
                                    _skipIntroSec,
                                    _skipOutroSec,
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('已保存为默认跳过配置'),
                                    ),
                                  );
                                },
                                child: Text(
                                  '设为默认',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.65),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _CompactStepperRow(
                          label: '跳过片头',
                          seconds: _skipIntroSec,
                          onChanged: (val) {
                            setState(() => _skipIntroSec = val);
                            widget.onSkipTimesChanged(
                              _skipIntroSec,
                              _skipOutroSec,
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        _CompactStepperRow(
                          label: '跳过片尾',
                          seconds: _skipOutroSec,
                          onChanged: (val) {
                            setState(() => _skipOutroSec = val);
                            widget.onSkipTimesChanged(
                              _skipIntroSec,
                              _skipOutroSec,
                            );
                          },
                        ),
                      ],
                    ),

                    // 分组 4：弹幕样式（仅存在弹幕数据时展示）
                    if (widget.initial.hasDanmaku) ...[
                      const SizedBox(height: 12),
                      _DarkGroupCard(
                        padding: EdgeInsets.zero,
                        children: [
                          _DarkSwitchRow(
                            title: '显示弹幕',
                            value: _danmakuEnabled,
                            onChanged: (v) {
                              setState(() => _danmakuEnabled = v);
                              widget.onDanmakuChanged(enabled: v);
                            },
                          ),
                          if (_danmakuEnabled) ...[
                            _darkDivider(),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                8,
                                16,
                                12,
                              ),
                              child: Column(
                                children: [
                                  _DarkSliderRow(
                                    label: '透明度',
                                    valueText:
                                        '${(_danmakuOpacity * 100).round()}%',
                                    value: _danmakuOpacity,
                                    min: 0.2,
                                    max: 1.0,
                                    onChanged: (v) {
                                      setState(() => _danmakuOpacity = v);
                                      widget.onDanmakuChanged(opacity: v);
                                    },
                                  ),
                                  _DarkSliderRow(
                                    label: '字号',
                                    valueText:
                                        '${_danmakuFontSize.round()}',
                                    value: _danmakuFontSize,
                                    min: 12,
                                    max: 24,
                                    onChanged: (v) {
                                      setState(() => _danmakuFontSize = v);
                                      widget.onDanmakuChanged(fontSize: v);
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],

                    // 分组 5：流操作
                    if (hasValidStream) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _DarkActionTile(
                              icon: Icons.copy_rounded,
                              label: '复制流地址',
                              onTap: () {
                                Clipboard.setData(
                                  ClipboardData(text: currentStream.url),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('已复制当前媒体流地址'),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _DarkActionTile(
                              icon: Icons.open_in_new_rounded,
                              label: '外部播放器打开',
                              onTap: () async {
                                final uri = Uri.tryParse(currentStream.url);
                                if (uri == null) return;
                                await launchUrl(
                                  uri,
                                  mode: LaunchMode.externalApplication,
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, {String? trailing}) {
    return Row(
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const Spacer(),
        if (trailing != null)
          Text(
            trailing,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
      ],
    );
  }

  Widget _darkDivider() {
    return Divider(
      height: 1,
      indent: 16,
      endIndent: 16,
      color: Colors.white.withValues(alpha: 0.07),
    );
  }

  String _formatSpeed(double speed) {
    if (speed == speed.roundToDouble()) {
      return speed.toStringAsFixed(1);
    }
    return speed.toString();
  }
}

class _DarkGroupCard extends StatelessWidget {
  const _DarkGroupCard({
    required this.children,
    this.padding = const EdgeInsets.all(16),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: _PlayerSettingsSheetState._cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
          width: 0.75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _DarkCapsuleChip extends StatelessWidget {
  const _DarkCapsuleChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.expanded = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: EdgeInsets.symmetric(
          horizontal: expanded ? 6 : 14,
          vertical: 7,
        ),
        decoration: BoxDecoration(
          color: selected
              ? _PlayerSettingsSheetState._chipSelectedBg
              : _PlayerSettingsSheetState._chipBg,
          borderRadius: BorderRadius.circular(18),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected
                ? _PlayerSettingsSheetState._chipSelectedFg
                : Colors.white.withValues(alpha: 0.8),
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _DarkSwitchRow extends StatelessWidget {
  const _DarkSwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Switch.adaptive(
              value: value,
              onChanged: onChanged,
              activeThumbColor: Colors.white,
              activeTrackColor: Colors.white.withValues(alpha: 0.35),
              inactiveThumbColor: Colors.white60,
              inactiveTrackColor: Colors.white12,
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactStepperRow extends StatelessWidget {
  const _CompactStepperRow({
    required this.label,
    required this.seconds,
    required this.onChanged,
  });

  final String label;
  final int seconds;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.82),
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          seconds == 0 ? '关闭' : '${seconds}s',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const Spacer(),
        _StepMiniButton(
          label: '-15s',
          enabled: seconds > 0,
          onTap: () => onChanged((seconds - 15).clamp(0, 600)),
        ),
        const SizedBox(width: 6),
        _StepMiniButton(
          label: '+15s',
          enabled: seconds < 600,
          onTap: () => onChanged((seconds + 15).clamp(0, 600)),
        ),
        if (seconds > 0) ...[
          const SizedBox(width: 6),
          _StepMiniButton(
            label: '归零',
            enabled: true,
            onTap: () => onChanged(0),
          ),
        ],
      ],
    );
  }
}

class _StepMiniButton extends StatelessWidget {
  const _StepMiniButton({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: enabled
              ? _PlayerSettingsSheetState._chipBg
              : _PlayerSettingsSheetState._chipBg.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: enabled ? Colors.white : Colors.white24,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _DarkSliderRow extends StatelessWidget {
  const _DarkSliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 12.5,
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _DarkActionTile extends StatelessWidget {
  const _DarkActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: _PlayerSettingsSheetState._cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.08),
            width: 0.75,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 17),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

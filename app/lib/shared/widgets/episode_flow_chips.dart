import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_theme.dart';

/// 流布局剧集标签数据模型。
class EpisodeChipData {
  const EpisodeChipData({
    required this.episodeId,
    required this.title,
    this.isSelected = false,
    this.isPlaying = false,
    this.isCompleted = false,
    this.isDownloading = false,
    this.isPaused = false,
    this.isFailed = false,
    this.progress = 0.0,
  });

  /// 剧集 ID。
  final String episodeId;

  /// 完整展示标题（按内容自适应宽度的流布局展示，不再被窄网格强行截断）。
  final String title;

  /// 是否被选中（单选高亮或多选勾选）。
  final bool isSelected;

  /// 是否正在播放（高亮与动态音律图标）。
  final bool isPlaying;

  /// 是否已完成离线缓存。
  final bool isCompleted;

  /// 是否正在下载或排队中。
  final bool isDownloading;

  /// 是否已暂停。
  final bool isPaused;

  /// 是否下载失败。
  final bool isFailed;

  /// 缓存进度（0.0 ~ 1.0）。
  final double progress;
}

/// 自适应宽度流布局剧集标签列表：
/// 根据每个标签自身文案长度自然排布，彻底告别固定窄格折叠与标题省略号。
class EpisodeFlowChips extends StatelessWidget {
  const EpisodeFlowChips({
    super.key,
    required this.episodes,
    required this.onTap,
    this.darkSurface = false,
    this.selectionMode = false,
    this.spacing = 8.0,
    this.runSpacing = 8.0,
    this.minChipWidth = 56.0,
  });

  /// 剧集标签列表。
  final List<EpisodeChipData> episodes;

  /// 点击剧集回调（回传列表下标）。
  final ValueChanged<int> onTap;

  /// 是否运行在深色沉浸面板（如短视频播放器暗黑浮层）。
  final bool darkSurface;

  /// 是否为多选缓存模式（展示勾选样式）。
  final bool selectionMode;

  /// 水平间距。
  final double spacing;

  /// 行间距。
  final double runSpacing;

  /// 最小标签宽度，确保「第1集」「1」等短标签也拥有舒适触控热区。
  final double minChipWidth;

  @override
  Widget build(BuildContext context) {
    if (episodes.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = context.appColors;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 32;

        return Wrap(
          spacing: spacing,
          runSpacing: runSpacing,
          children: [
            for (var i = 0; i < episodes.length; i++)
              _SingleEpisodeChip(
                data: episodes[i],
                maxWidth: maxW,
                minWidth: minChipWidth,
                darkSurface: darkSurface,
                selectionMode: selectionMode,
                theme: theme,
                colors: colors,
                onTap: () => onTap(i),
              ),
          ],
        );
      },
    );
  }
}

class _SingleEpisodeChip extends StatelessWidget {
  const _SingleEpisodeChip({
    required this.data,
    required this.maxWidth,
    required this.minWidth,
    required this.darkSurface,
    required this.selectionMode,
    required this.theme,
    required this.colors,
    required this.onTap,
  });

  final EpisodeChipData data;
  final double maxWidth;
  final double minWidth;
  final bool darkSurface;
  final bool selectionMode;
  final ThemeData theme;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = data.isSelected || data.isPlaying;

    final Color bgColor;
    final Color fgColor;
    final Color borderColor;

    if (darkSurface) {
      bgColor = active
          ? Colors.white
          : (data.isCompleted
              ? const Color(0xFF16A34A).withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.09));
      fgColor = active ? const Color(0xFF111216) : Colors.white;
      borderColor = active
          ? Colors.white
          : (data.isCompleted
              ? const Color(0xFF22C55E).withValues(alpha: 0.5)
              : Colors.white.withValues(alpha: 0.12));
    } else {
      if (selectionMode) {
        bgColor = data.isSelected
            ? theme.colorScheme.primaryContainer
            : colors.mutedSurface;
        fgColor = data.isSelected
            ? theme.colorScheme.onPrimaryContainer
            : theme.colorScheme.onSurface;
        borderColor = data.isSelected
            ? theme.colorScheme.primary
            : (data.isCompleted
                ? const Color(0xFF22C55E).withValues(alpha: 0.5)
                : colors.cardBorder);
      } else {
        bgColor = active
            ? theme.colorScheme.primary
            : (data.isCompleted
                ? const Color(0xFF22C55E).withValues(alpha: 0.1)
                : colors.mutedSurface);
        fgColor = active
            ? theme.colorScheme.onPrimary
            : theme.colorScheme.onSurface;
        borderColor = active
            ? theme.colorScheme.primary
            : (data.isCompleted
                ? const Color(0xFF22C55E).withValues(alpha: 0.45)
                : colors.cardBorder);
      }
    }

    Widget? leadingIcon;
    if (data.isPlaying) {
      leadingIcon = Icon(
        Icons.equalizer_rounded,
        size: 14,
        color: fgColor,
      );
    } else if (data.isCompleted) {
      leadingIcon = Icon(
        Icons.offline_pin_rounded,
        size: 14,
        color: active && !selectionMode ? fgColor : const Color(0xFF22C55E),
      );
    } else if (data.isDownloading) {
      leadingIcon = SizedBox(
        width: 12,
        height: 12,
        child: CircularProgressIndicator(
          value: data.progress > 0 ? data.progress : null,
          strokeWidth: 1.8,
          color: darkSurface ? Colors.white : theme.colorScheme.primary,
        ),
      );
    } else if (data.isFailed) {
      leadingIcon = Icon(
        Icons.error_outline_rounded,
        size: 13,
        color: colors.accentRed,
      );
    } else if (data.isPaused) {
      leadingIcon = const Icon(
        Icons.pause_circle_outline_rounded,
        size: 13,
        color: Colors.orange,
      );
    } else if (selectionMode && data.isSelected) {
      leadingIcon = Icon(
        Icons.check_rounded,
        size: 14,
        color: fgColor,
      );
    }

    final dlSuffix = data.isDownloading && data.progress > 0
        ? ' ${(data.progress * 100).round()}%'
        : '';

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: minWidth,
            maxWidth: maxWidth,
            minHeight: 36,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: borderColor, width: 0.9),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (leadingIcon != null) ...[
                  leadingIcon,
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    '${data.title}$dlSuffix',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fgColor,
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

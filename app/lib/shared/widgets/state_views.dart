import 'package:material_ui/material_ui.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../app/theme/app_theme.dart';
import 'responsive_breakpoints.dart';

/// 通用加载状态视图（支持全屏骨架网格或紧凑指示器）。
class AppLoadingView extends StatelessWidget {
  const AppLoadingView({
    super.key,
    this.message = '正在加载内容...',
    this.compact = false,
    this.layoutHint = LayoutHint.posterGrid,
  });

  /// 加载提示文案。
  final String message;

  /// 是否仅渲染紧凑居中的加载转圈。
  final bool compact;

  /// 骨架屏模拟排版形态。
  final LayoutHint layoutHint;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.8),
              ),
              if (message.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 13,
                    color: context.appColors.subtleText,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final spec = ResponsiveBreakpoints.gridSpecFor(
          layoutHint,
          constraints.maxWidth,
        );
        final itemCount = spec.crossAxisCount * 2;
        return _PulseSkeletonGrid(spec: spec, itemCount: itemCount);
      },
    );
  }
}

class _PulseSkeletonGrid extends StatefulWidget {
  const _PulseSkeletonGrid({
    required this.spec,
    required this.itemCount,
  });

  final ResponsiveGridSpec spec;
  final int itemCount;

  @override
  State<_PulseSkeletonGrid> createState() => _PulseSkeletonGridState();
}

class _PulseSkeletonGridState extends State<_PulseSkeletonGrid>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final tone = Color.lerp(
          colors.skeletonBase,
          colors.skeletonHighlight,
          _controller.value,
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            return GridView.builder(
              padding: EdgeInsets.symmetric(
                horizontal: widget.spec.horizontalPadding,
                vertical: 16,
              ),
              physics: const NeverScrollableScrollPhysics(),
              shrinkWrap: true,
              gridDelegate: widget.spec.buildSliverDelegate(
                constraints.maxWidth,
                textScale: textScale,
              ),
              itemCount: widget.itemCount,
              itemBuilder: (context, index) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: tone,
                          borderRadius: BorderRadius.circular(
                            Theme.of(context).brightness == Brightness.dark
                                ? 6
                                : 14,
                          ),
                        ),
                      ),
                    ),
                    if (widget.spec.metadataHeight > 0) ...[
                      const SizedBox(height: 8),
                      Container(
                        height: 13,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: tone,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        height: 11,
                        width: 72,
                        decoration: BoxDecoration(
                          color: tone,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ],
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

/// 通用空状态引导卡片。
class AppEmptyView extends StatelessWidget {
  const AppEmptyView({
    super.key,
    required this.title,
    this.subtitle,
    this.icon = Icons.inbox_outlined,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondaryAction,
  });

  /// 主提示标题。
  final String title;

  /// 辅助说明文案。
  final String? subtitle;

  /// 居中图标。
  final IconData icon;

  /// 主操作按钮文案。
  final String? actionLabel;

  /// 主操作按钮回调。
  final VoidCallback? onAction;

  /// 次操作按钮文案。
  final String? secondaryLabel;

  /// 次操作按钮回调。
  final VoidCallback? onSecondaryAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: theme.brightness == Brightness.dark
                          ? AppTheme.netflixRed.withValues(alpha: 0.14)
                          : theme.colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(
                        theme.brightness == Brightness.dark ? 10 : 18,
                      ),
                    ),
                    child: Icon(
                      icon,
                      size: 28,
                      color: theme.brightness == Brightness.dark
                          ? AppTheme.netflixRed
                          : theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      subtitle!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: colors.subtleText,
                      ),
                    ),
                  ],
                  if ((actionLabel != null && onAction != null) ||
                      (secondaryLabel != null && onSecondaryAction != null)) ...[
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (actionLabel != null && onAction != null)
                          FilledButton(
                            onPressed: onAction,
                            child: Text(actionLabel!),
                          ),
                        if (secondaryLabel != null && onSecondaryAction != null)
                          OutlinedButton(
                            onPressed: onSecondaryAction,
                            child: Text(secondaryLabel!),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 通用结构化错误重试视图（优先解析 YspException.userMessage）。
class AppErrorView extends StatelessWidget {
  const AppErrorView({
    super.key,
    required this.error,
    this.title = '内容加载遇到问题',
    this.onRetry,
    this.retryLabel = '重新加载',
    this.secondaryLabel,
    this.onSecondaryAction,
  });

  /// 捕获到的异常对象。
  final Object error;

  /// 错误标题。
  final String title;

  /// 重试回调。
  final VoidCallback? onRetry;

  /// 重试按钮文案。
  final String retryLabel;

  /// 辅助按钮文案。
  final String? secondaryLabel;

  /// 辅助按钮回调。
  final VoidCallback? onSecondaryAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    final String detailMessage;
    String? errorCodeLabel;
    if (error is YspException) {
      final yspError = error as YspException;
      detailMessage = yspError.userMessage;
      errorCodeLabel = yspError.code.name;
    } else {
      detailMessage = error.toString();
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.error.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.wifi_tethering_error_rounded,
                      size: 28,
                      color: theme.colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (errorCodeLabel != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.pillBackground,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '错误码：$errorCodeLabel',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    detailMessage,
                    textAlign: TextAlign.center,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.5,
                      color: colors.subtleText,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      if (onRetry != null)
                        FilledButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(retryLabel),
                        ),
                      if (secondaryLabel != null && onSecondaryAction != null)
                        OutlinedButton(
                          onPressed: onSecondaryAction,
                          child: Text(secondaryLabel!),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

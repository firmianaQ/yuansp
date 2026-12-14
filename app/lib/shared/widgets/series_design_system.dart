import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_theme.dart';

/// Hawkins-inspired unified surface card token for desktop cinema panels.
class AppSurfaceCard extends StatelessWidget {
  const AppSurfaceCard({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = 20,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double borderRadius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appColors = context.appColors;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color:
            color ??
            theme.cardTheme.color ??
            theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: appColors.cardBorder, width: 0.9),
      ),
      child: child,
    );
  }
}

/// Compact metadata pill used consistently across headers, cards, and modals.
class AppMetaPill extends StatelessWidget {
  const AppMetaPill({
    super.key,
    required this.label,
    this.highlight = false,
    this.icon,
  });

  final String label;
  final bool highlight;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    final theme = Theme.of(context);
    final fg = highlight ? Colors.amber.shade700 : appColors.subtleText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: highlight
            ? Colors.amber.withValues(alpha: 0.16)
            : appColors.pillBackground.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: highlight
              ? Colors.amber.withValues(alpha: 0.35)
              : appColors.cardBorder,
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Unified segmented pill range selector for long series (shared across detail
/// page, side drawer, and episode picker dialog).
class SeriesRangeBar extends StatefulWidget {
  const SeriesRangeBar({
    super.key,
    required this.total,
    required this.current,
    required this.onChanged,
    this.rangeSize = 50,
  });

  final int total;
  final int current;
  final ValueChanged<int> onChanged;
  final int rangeSize;

  @override
  State<SeriesRangeBar> createState() => _SeriesRangeBarState();
}

class _SeriesRangeBarState extends State<SeriesRangeBar> {
  final _scrollController = ScrollController();
  double _lastWidth = -1;

  int get _count => (widget.total + widget.rangeSize - 1) ~/ widget.rangeSize;

  String _label(int i) {
    final first = i * widget.rangeSize + 1;
    final last = math.min(first + widget.rangeSize - 1, widget.total);
    return first == last ? '$first' : '$first–$last';
  }

  @override
  void initState() {
    super.initState();
    _scrollActiveIntoView(animate: false);
  }

  @override
  void didUpdateWidget(covariant SeriesRangeBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.current != widget.current ||
        oldWidget.total != widget.total) {
      _scrollActiveIntoView(animate: true);
    }
  }

  void _scrollActiveIntoView({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent <= 0) return;
      const itemStride = 86.0;
      final viewport = _scrollController.position.viewportDimension;
      final target = (widget.current * itemStride - (viewport - itemStride) / 2)
          .clamp(0.0, maxExtent);
      if (animate) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Widget _pill(BuildContext context, int i, {double? width}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appColors = context.appColors;
    final selected = i == widget.current;
    final child = Semantics(
      selected: selected,
      child: TextButton(
        onPressed: () => widget.onChanged(i),
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          backgroundColor: selected ? colors.primary : appColors.mutedSurface,
          foregroundColor: selected ? colors.onPrimary : colors.onSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
            side: BorderSide(
              color: selected ? colors.primary : appColors.cardBorder,
              width: 0.8,
            ),
          ),
          textStyle: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(_label(i)),
        ),
      ),
    );
    return width != null ? SizedBox(width: width, child: child) : child;
  }

  @override
  Widget build(BuildContext context) {
    final count = _count;
    if (count <= 1) return const SizedBox.shrink();
    final appColors = context.appColors;

    return LayoutBuilder(
      builder: (context, constraints) {
        // A large range count must never push the episode grid off the screen.
        final width = MediaQuery.textScalerOf(context).scale(92);
        final fitsInline = count * (width + 6) <= constraints.maxWidth;
        if (!fitsInline) {
          if ((constraints.maxWidth - _lastWidth).abs() > 1) {
            _lastWidth = constraints.maxWidth;
            _scrollActiveIntoView(animate: false);
          }
          return SizedBox(
            height: 34,
            child: Row(
              children: [
                IconButton(
                  tooltip: '上一段',
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(
                    backgroundColor: appColors.mutedSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: appColors.cardBorder, width: 0.8),
                    ),
                  ),
                  icon: const Icon(Icons.chevron_left_rounded, size: 18),
                  onPressed: widget.current == 0
                      ? null
                      : () => widget.onChanged(widget.current - 1),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ListView.separated(
                    controller: _scrollController,
                    scrollDirection: Axis.horizontal,
                    itemCount: count,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (context, i) => _pill(context, i),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: '下一段',
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(
                    backgroundColor: appColors.mutedSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: appColors.cardBorder, width: 0.8),
                    ),
                  ),
                  icon: const Icon(Icons.chevron_right_rounded, size: 18),
                  onPressed: widget.current == count - 1
                      ? null
                      : () => widget.onChanged(widget.current + 1),
                ),
              ],
            ),
          );
        }
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var i = 0; i < count; i++) _pill(context, i, width: width),
          ],
        );
      },
    );
  }
}

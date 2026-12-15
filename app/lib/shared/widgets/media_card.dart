import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../app/theme/app_theme.dart';
import '../../core/downloads/download_models.dart';
import '../../core/providers/app_providers.dart';
import 'media_cache_badge.dart';
import 'media_cover_image.dart';

/// 通用媒体内容卡片组件（全面适配 7 种 LayoutHint 语义化排版，并自动显示本地缓存状态标识）。
class MediaCard extends ConsumerStatefulWidget {
  const MediaCard({
    super.key,
    required this.item,
    this.layoutHint = LayoutHint.posterGrid,
    this.onTap,
    this.onCreatorTap,
    this.onLongPress,
    this.sourceLabel,
    this.expandCoverInGrid = true,
    this.cacheGroup,
  });

  /// 视频条目数据模型。
  final MediaItem item;

  /// 当前分区的语义化排版建议。
  final LayoutHint layoutHint;

  /// 点击卡片主体回调。
  final VoidCallback? onTap;

  /// 点击创作者头像/昵称回调。
  final VoidCallback? onCreatorTap;

  /// 长按卡片回调。
  final VoidCallback? onLongPress;

  /// 可选来源标签（用于跨源聚合搜索展示所属源名称）。
  final String? sourceLabel;

  /// 在固定高度网格中是否使用 Expanded 撑开封面区域以防止溢出。
  final bool expandCoverInGrid;

  /// 可选外部传入的缓存分组信息（未传时自动根据 sourceId::id 订阅状态）。
  final MediaDownloadGroup? cacheGroup;

  @override
  ConsumerState<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends ConsumerState<MediaCard> {
  bool _hovered = false;

  MediaDownloadGroup? _resolveCacheGroup() {
    if (widget.cacheGroup != null) return widget.cacheGroup;
    final map = ref.watch(downloadGroupMapProvider);
    final exactKey = '${widget.item.sourceId}::${widget.item.id}';
    return map[exactKey];
  }

  @override
  Widget build(BuildContext context) {
    final cacheGroup = _resolveCacheGroup();
    final child = switch (widget.layoutHint) {
      LayoutHint.bannerCarousel => _buildBannerCard(context, cacheGroup),
      LayoutHint.shortFeed => _buildShortFeedCard(context, cacheGroup),
      LayoutHint.compactList => _buildCompactListCard(context, cacheGroup),
      LayoutHint.waterfall => _buildWaterfallCard(context, cacheGroup),
      LayoutHint.landscapeGrid => _buildStandardGridCard(
        context,
        aspectRatio: 16 / 9,
        cacheGroup: cacheGroup,
      ),
      LayoutHint.posterGrid ||
      LayoutHint.horizontalRail =>
        _buildStandardGridCard(
          context,
          aspectRatio: 0.67,
          cacheGroup: cacheGroup,
        ),
    };

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: child,
    );
  }

  /// 构建标准海报/横版网格卡片（兼容垂直网格与横向滚动栏）。
  Widget _buildStandardGridCard(
    BuildContext context, {
    required double aspectRatio,
    MediaDownloadGroup? cacheGroup,
  }) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final item = widget.item;
    final durationLabel = _resolveDurationText(item);
    final subtitleText = _resolveSecondaryText(item);

    final radius = colors.radiusControl;
    Widget coverWidget = _CoverFrame(
      item: item,
      borderRadius: BorderRadius.circular(radius),
      hovered: _hovered,
      cacheGroup: cacheGroup,
      topLeftLabel: item.badge,
      topRightLabel: widget.sourceLabel,
      bottomLeftLabel: item.updatedAt ?? (durationLabel != null && item.score != null ? durationLabel : null),
      bottomRightLabel: item.score != null && item.score!.isNotEmpty
          ? item.score
          : (item.updatedAt == null ? durationLabel : null),
      bottomRightIsScore: item.score != null && item.score!.isNotEmpty,
    );

    if (widget.expandCoverInGrid) {
      coverWidget = Expanded(child: coverWidget);
    } else {
      coverWidget = AspectRatio(
        aspectRatio: aspectRatio,
        child: coverWidget,
      );
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            coverWidget,
            const SizedBox(height: 7),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                height: 1.25,
                color: _hovered ? theme.colorScheme.primary : null,
              ),
            ),
            if (subtitleText != null) ...[
              const SizedBox(height: 2),
              Text(
                subtitleText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.subtleText,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 构建瀑布流自适应高度卡片。
  Widget _buildWaterfallCard(
    BuildContext context,
    MediaDownloadGroup? cacheGroup,
  ) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final item = widget.item;
    final ratio = (item.aspectRatio ?? 0.76).clamp(0.55, 1.85);
    final durationLabel = _resolveDurationText(item);

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: _hovered
              ? theme.colorScheme.primary.withValues(alpha: 0.55)
              : colors.cardBorder,
        ),
      ),
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: ratio,
              child: _CoverFrame(
                item: item,
                borderRadius: BorderRadius.zero,
                hovered: _hovered,
                cacheGroup: cacheGroup,
                topLeftLabel: item.badge,
                topRightLabel: widget.sourceLabel,
                bottomRightLabel: durationLabel ?? item.score,
                bottomRightIsScore: durationLabel == null && item.score != null,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.28,
                    ),
                  ),
                  if (_resolveSecondaryText(item) != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _resolveSecondaryText(item)!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.subtleText,
                      ),
                    ),
                  ],
                  if (item.creatorName != null || item.likeCount != null) ...[
                    const SizedBox(height: 8),
                    _CreatorLikeFooter(
                      item: item,
                      onCreatorTap: widget.onCreatorTap,
                      lightForeground: false,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 构建顶部轮播焦点横幅卡片。
  Widget _buildBannerCard(
    BuildContext context,
    MediaDownloadGroup? cacheGroup,
  ) {
    final theme = Theme.of(context);
    final item = widget.item;
    final sub = item.summary?.trim().isNotEmpty == true
        ? item.summary!
        : (item.subtitle ?? '');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedScale(
                scale: _hovered ? 1.03 : 1.0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: MediaCoverImage(
                  resource: item.cover,
                  fit: BoxFit.cover,
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.25, 0.72, 1.0],
                    colors: [
                      Colors.transparent,
                      Color(0x660B0E17),
                      Color(0xDC0A0D16),
                    ],
                  ),
                ),
              ),
              if ((cacheGroup != null && cacheGroup.badgeLabel.isNotEmpty) ||
                  item.badge != null ||
                  widget.sourceLabel != null)
                Positioned(
                  top: 12,
                  left: 12,
                  right: 12,
                  child: Row(
                    children: [
                      if (cacheGroup != null &&
                          cacheGroup.badgeLabel.isNotEmpty) ...[
                        MediaCacheBadge(group: cacheGroup),
                        const SizedBox(width: 6),
                      ],
                      if (item.badge != null && item.badge!.isNotEmpty)
                        _OverlayPill(
                          text: item.badge!,
                          background: theme.brightness == Brightness.dark
                              ? AppTheme.netflixRed.withValues(alpha: 0.92)
                              : theme.colorScheme.primary.withValues(alpha: 0.9),
                        ),
                      const Spacer(),
                      if (widget.sourceLabel != null)
                        _OverlayPill(text: widget.sourceLabel!),
                    ],
                  ),
                ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                          if (sub.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.82),
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.35),
                        ),
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建竖屏短视频沉浸卡片（底部含作者信息与点赞数）。
  Widget _buildShortFeedCard(
    BuildContext context,
    MediaDownloadGroup? cacheGroup,
  ) {
    final item = widget.item;
    final durationLabel = _resolveDurationText(item);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedScale(
                scale: _hovered ? 1.03 : 1.0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: MediaCoverImage(
                  resource: item.cover,
                  fit: BoxFit.cover,
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.42, 0.78, 1.0],
                    colors: [
                      Colors.transparent,
                      Color(0x66090B12),
                      Color(0xE0080A10),
                    ],
                  ),
                ),
              ),
              if ((cacheGroup != null && cacheGroup.badgeLabel.isNotEmpty) ||
                  item.badge != null ||
                  durationLabel != null ||
                  widget.sourceLabel != null)
                Positioned(
                  top: 8,
                  left: 8,
                  right: 8,
                  child: Row(
                    children: [
                      if (cacheGroup != null &&
                          cacheGroup.badgeLabel.isNotEmpty) ...[
                        MediaCacheBadge(group: cacheGroup),
                        const SizedBox(width: 4),
                      ],
                      if (item.badge != null && item.badge!.isNotEmpty)
                        Flexible(child: _OverlayPill(text: item.badge!)),
                      const Spacer(),
                      if (widget.sourceLabel != null)
                        _OverlayPill(text: widget.sourceLabel!)
                      else if (durationLabel != null)
                        _OverlayPill(text: durationLabel),
                    ],
                  ),
                ),
              Positioned(
                left: 10,
                right: 10,
                bottom: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 6),
                    _CreatorLikeFooter(
                      item: item,
                      onCreatorTap: widget.onCreatorTap,
                      lightForeground: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建紧凑列表条目卡片。
  Widget _buildCompactListCard(
    BuildContext context,
    MediaDownloadGroup? cacheGroup,
  ) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final item = widget.item;
    final durationLabel = _resolveDurationText(item);
    final subtitleText = _resolveSecondaryText(item) ?? item.summary;

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: _hovered
              ? theme.colorScheme.primary.withValues(alpha: 0.55)
              : colors.cardBorder,
        ),
      ),
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 122,
                height: 76,
                child: _CoverFrame(
                  item: item,
                  borderRadius: BorderRadius.circular(10),
                  hovered: _hovered,
                  cacheGroup: cacheGroup,
                  compactCacheBadge: true,
                  topLeftLabel: item.badge,
                  bottomRightLabel: durationLabel,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                        color: _hovered ? theme.colorScheme.primary : null,
                      ),
                    ),
                    if (subtitleText != null && subtitleText.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitleText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.subtleText,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (widget.sourceLabel != null) ...[
                          _InlineMetaTag(text: widget.sourceLabel!),
                          const SizedBox(width: 6),
                        ],
                        if (item.score != null && item.score!.isNotEmpty) ...[
                          Icon(
                            Icons.star_rounded,
                            size: 14,
                            color: colors.warning,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            item.score!,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: colors.warning,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (item.creatorName != null &&
                            item.creatorName!.isNotEmpty)
                          Expanded(
                            child: Text(
                              item.creatorName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colors.subtleText,
                              ),
                            ),
                          )
                        else if (item.updatedAt != null)
                          Expanded(
                            child: Text(
                              item.updatedAt!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colors.subtleText,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.subtleText,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _resolveDurationText(MediaItem item) {
    if (item.durationText != null && item.durationText!.trim().isNotEmpty) {
      return item.durationText!.trim();
    }
    return formatDurationSeconds(item.durationSec);
  }

  String? _resolveSecondaryText(MediaItem item) {
    if (item.subtitle != null && item.subtitle!.trim().isNotEmpty) {
      return item.subtitle!.trim();
    }
    if (item.creatorName != null && item.creatorName!.trim().isNotEmpty) {
      return item.creatorName!.trim();
    }
    if (item.tags.isNotEmpty) {
      return item.tags
          .take(2)
          .map((e) => e.title ?? e.id)
          .where((e) => e.isNotEmpty)
          .join(' · ');
    }
    return null;
  }
}

/// 封面图层（含悬浮微缩放、角标、缓存状态徽标、评分与底部柔和渐变）。
class _CoverFrame extends StatelessWidget {
  const _CoverFrame({
    required this.item,
    required this.borderRadius,
    required this.hovered,
    this.cacheGroup,
    this.compactCacheBadge = false,
    this.topLeftLabel,
    this.topRightLabel,
    this.bottomLeftLabel,
    this.bottomRightLabel,
    this.bottomRightIsScore = false,
  });

  final MediaItem item;
  final BorderRadius borderRadius;
  final bool hovered;
  final MediaDownloadGroup? cacheGroup;
  final bool compactCacheBadge;
  final String? topLeftLabel;
  final String? topRightLabel;
  final String? bottomLeftLabel;
  final String? bottomRightLabel;
  final bool bottomRightIsScore;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.appColors;
    final hasCacheBadge =
        cacheGroup != null && cacheGroup!.badgeLabel.isNotEmpty;
    final hasBottomMeta =
        (bottomLeftLabel?.isNotEmpty ?? false) ||
        (bottomRightLabel?.isNotEmpty ?? false);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(
          color: hovered
              ? (isDark
                  ? Colors.white.withValues(alpha: 0.55)
                  : Theme.of(context).colorScheme.primary.withValues(alpha: 0.45))
              : (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.transparent),
          width: hovered ? 1.2 : 0.75,
        ),
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedScale(
              scale: hovered ? 1.05 : 1.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: MediaCoverImage(
                resource: item.cover,
                fit: BoxFit.cover,
              ),
            ),
            if (isDark)
              AnimatedOpacity(
                opacity: hovered ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 160),
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.24),
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.66),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.7),
                          width: 1.4,
                        ),
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),
            if (hasBottomMeta)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 46,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.78),
                      ],
                    ),
                  ),
                ),
              ),
            if (hasCacheBadge ||
                (topLeftLabel?.isNotEmpty ?? false) ||
                (topRightLabel?.isNotEmpty ?? false))
              Positioned(
                top: 7,
                left: 7,
                right: 7,
                child: Row(
                  children: [
                    if (hasCacheBadge) ...[
                      Flexible(
                        child: MediaCacheBadge(
                          group: cacheGroup,
                          compact: compactCacheBadge,
                        ),
                      ),
                      if ((topLeftLabel?.isNotEmpty ?? false) ||
                          (topRightLabel?.isNotEmpty ?? false))
                        const SizedBox(width: 4),
                    ],
                    if (topLeftLabel != null && topLeftLabel!.isNotEmpty)
                      Flexible(
                        child: _OverlayPill(
                          text: topLeftLabel!,
                          background: isDark
                              ? AppTheme.netflixRed.withValues(alpha: 0.92)
                              : Theme.of(
                                  context,
                                ).colorScheme.primary.withValues(alpha: 0.92),
                        ),
                      ),
                    if ((topLeftLabel?.isNotEmpty ?? false) &&
                        (topRightLabel?.isNotEmpty ?? false))
                      const SizedBox(width: 4),
                    if (topRightLabel != null && topRightLabel!.isNotEmpty)
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _OverlayPill(text: topRightLabel!),
                        ),
                      ),
                  ],
                ),
              ),
            if (hasBottomMeta)
              Positioned(
                left: 7,
                right: 7,
                bottom: 6,
                child: Row(
                  children: [
                    if (bottomLeftLabel != null && bottomLeftLabel!.isNotEmpty)
                      Expanded(
                        child: Text(
                          bottomLeftLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    if (bottomRightLabel != null && bottomRightLabel!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: bottomRightIsScore
                              ? colors.warning.withValues(alpha: 0.92)
                              : Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          bottomRightLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: bottomRightIsScore ? Colors.black : Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _OverlayPill extends StatelessWidget {
  const _OverlayPill({
    required this.text,
    this.background,
  });

  final String text;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: background ?? Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _InlineMetaTag extends StatelessWidget {
  const _InlineMetaTag({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.pillBackground,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: primary,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _CreatorLikeFooter extends StatelessWidget {
  const _CreatorLikeFooter({
    required this.item,
    required this.onCreatorTap,
    required this.lightForeground,
  });

  final MediaItem item;
  final VoidCallback? onCreatorTap;
  final bool lightForeground;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textColor = lightForeground
        ? Colors.white.withValues(alpha: 0.85)
        : colors.subtleText;
    final canTapCreator =
        onCreatorTap != null &&
        item.hasCreatorPage &&
        (item.creatorId?.isNotEmpty ?? false);

    return Row(
      children: [
        if (item.creatorName != null && item.creatorName!.isNotEmpty)
          Expanded(
            child: GestureDetector(
              onTap: canTapCreator ? onCreatorTap : null,
              behavior: HitTestBehavior.opaque,
              child: Row(
                children: [
                  if (item.creatorAvatar != null) ...[
                    MediaCoverImage(
                      resource: item.creatorAvatar,
                      width: 18,
                      height: 18,
                      borderRadius: BorderRadius.circular(9),
                      placeholderIcon: Icons.person_outline_rounded,
                    ),
                    const SizedBox(width: 5),
                  ] else ...[
                    Icon(
                      Icons.account_circle_outlined,
                      size: 16,
                      color: textColor,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      item.creatorName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: textColor,
                        fontWeight:
                            canTapCreator ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          const Spacer(),
        if (item.likeCount != null) ...[
          const SizedBox(width: 6),
          Icon(
            Icons.favorite_border_rounded,
            size: 13,
            color: textColor,
          ),
          const SizedBox(width: 3),
          Text(
            formatCompactCount(item.likeCount!),
            style: TextStyle(
              fontSize: 11,
              color: textColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}

/// 将秒数格式化为 MM:SS 或 HH:MM:SS。
String? formatDurationSeconds(int? durationSec) {
  if (durationSec == null || durationSec <= 0) return null;
  final hours = durationSec ~/ 3600;
  final minutes = (durationSec % 3600) ~/ 60;
  final seconds = durationSec % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$mm:$ss';
  }
  return '$mm:$ss';
}

/// 将毫秒数格式化为播放进度时间文本（例如 18:20）。
String formatDurationMs(int durationMs) {
  if (durationMs <= 0) return '00:00';
  final totalSec = durationMs ~/ 1000;
  return formatDurationSeconds(totalSec) ?? '00:00';
}

/// 格式化中文紧凑计数（如 1.2万 / 3.4亿）。
String formatCompactCount(int count) {
  if (count >= 100000000) {
    return '${(count / 100000000).toStringAsFixed(1)}亿';
  }
  if (count >= 10000) {
    return '${(count / 10000).toStringAsFixed(1)}万';
  }
  return count.toString();
}

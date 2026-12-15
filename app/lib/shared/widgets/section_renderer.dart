import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../app/theme/app_theme.dart';
import '../../core/downloads/media_cache_actions.dart';
import '../../core/navigation/app_routes.dart';
import '../../features/player/application/windows_series.dart';
import 'media_card.dart';
import 'responsive_breakpoints.dart';

/// 统一点击分流方法（默认优先拉起抖音式竖屏短视频沉浸流；长视频特定场景可切详情页）。
void navigateByMediaItem(
  BuildContext context,
  SourceManifest source,
  MediaItem item,
  List<MediaItem> siblingItems, {
  PageTarget? moreTarget,
  bool preferShortPlayer = true,
  bool openWindowsSeriesDetails = false,
}) {
  if (item.nextTarget != null) {
    context.push(
      AppRoutePaths.tag,
      extra: TagListRouteArgs(
        source: source,
        target: item.nextTarget!,
      ),
    );
    return;
  }

  final seriesTarget = openWindowsSeriesDetails ? windowsSeriesTarget(item) : null;
  if (seriesTarget != null) {
    context.push(
      AppRoutePaths.windowsSeries,
      extra: DetailRouteArgs(source: source, target: seriesTarget, item: item),
    );
    return;
  }

  if (!preferShortPlayer && item.detailTarget != null && !item.isShortVideo) {
    context.push(
      AppRoutePaths.detail,
      extra: DetailRouteArgs(
        source: source,
        target: item.detailTarget!,
        item: item,
      ),
    );
    return;
  }

  final items = siblingItems.isEmpty ? <MediaItem>[item] : siblingItems;
  final foundIndex = items.indexWhere((e) => e.id == item.id);
  context.push(
    AppRoutePaths.shortFeed,
    extra: ShortFeedRouteArgs(
      source: source,
      items: items,
      initialIndex: foundIndex < 0 ? 0 : foundIndex,
      moreTarget: moreTarget,
    ),
  );
}

/// 跳转到创作者个人主页（当条目标记支持创作者页且具备 creatorId 时生效）。
void navigateToCreatorProfile(
  BuildContext context,
  SourceManifest source,
  MediaItem item,
) {
  final creatorId = item.creatorId;
  if (!item.hasCreatorPage || creatorId == null || creatorId.isEmpty) return;
  context.push(
    AppRoutePaths.creator,
    extra: CreatorRouteArgs(
      source: source,
      creatorId: creatorId,
      creatorName: item.creatorName,
      creatorAvatar: item.creatorAvatar,
    ),
  );
}

/// 将单组 ContentSection 构建为高性能 Sliver 片段列表（供 CustomScrollView 使用）。
List<Widget> buildSectionSlivers({
  required BuildContext context,
  required SourceManifest source,
  required ContentSection section,
  required double availableWidth,
  LayoutHint? overrideLayoutHint,
  Map<String, String> sourceLabels = const {},
  Map<String, SourceManifest> sourceLookup = const {},
  bool openWindowsSeriesDetails = false,
}) {
  if (section.items.isEmpty) return const [];

  final hint = overrideLayoutHint ?? section.layoutHint;
  final padding = ResponsiveBreakpoints.pagePaddingForWidth(availableWidth);
  final slivers = <Widget>[];

  if (section.title != null && section.title!.trim().isNotEmpty) {
    slivers.add(
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(padding, 16, padding, 10),
          child: SectionHeader(
            title: section.title!.trim(),
            moreTarget: section.moreTarget,
            onMoreTap: section.moreTarget != null
                ? () => context.push(
                      AppRoutePaths.tag,
                      extra: TagListRouteArgs(
                        source: source,
                        target: section.moreTarget!,
                      ),
                    )
                : null,
          ),
        ),
      ),
    );
  } else {
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 12)));
  }

  switch (hint) {
    case LayoutHint.bannerCarousel:
      slivers.add(
        SliverToBoxAdapter(
          child: _BannerCarouselSection(
            source: source,
            items: section.items,
            availableWidth: availableWidth,
            moreTarget: section.moreTarget,
          ),
        ),
      );
      break;
    case LayoutHint.horizontalRail:
      slivers.add(
        SliverToBoxAdapter(
          child: _HorizontalRailSection(
            source: source,
            items: section.items,
            availableWidth: availableWidth,
            moreTarget: section.moreTarget,
          ),
        ),
      );
      break;
    case LayoutHint.waterfall:
      final spec = ResponsiveBreakpoints.gridSpecFor(hint, availableWidth);
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: spec.horizontalPadding),
          sliver: SliverToBoxAdapter(
            child: _MasonryWaterfallGrid(
              source: source,
              items: section.items,
              columnCount: spec.crossAxisCount,
              spacing: spec.crossAxisSpacing,
              moreTarget: section.moreTarget,
              sourceLabels: sourceLabels,
              sourceLookup: sourceLookup,
            ),
          ),
        ),
      );
      break;
    case LayoutHint.posterGrid:
    case LayoutHint.landscapeGrid:
    case LayoutHint.shortFeed:
    case LayoutHint.compactList:
      final spec = ResponsiveBreakpoints.gridSpecFor(hint, availableWidth);
      final textScale = MediaQuery.textScalerOf(context).scale(1.0);
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: spec.horizontalPadding),
          sliver: SliverGrid(
            gridDelegate: spec.buildSliverDelegate(
              availableWidth,
              textScale: textScale,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final item = section.items[index];
                final itemSource = sourceLookup[item.sourceId] ?? source;
                return Consumer(
                  builder: (ctx, ref, _) => MediaCard(
                    key: openWindowsSeriesDetails
                        ? ValueKey((itemSource.id, item.id))
                        : null,
                    item: item,
                    layoutHint: hint,
                    sourceLabel: sourceLabels[item.sourceId],
                    onTap: () => navigateByMediaItem(
                      context,
                      itemSource,
                      item,
                      section.items,
                      moreTarget: section.moreTarget,
                      openWindowsSeriesDetails: openWindowsSeriesDetails,
                    ),
                    onLongPress: item.nextTarget != null
                        ? null
                        : () => showMediaLongPressActionSheet(
                              context,
                              ref: ref,
                              source: itemSource,
                              item: item,
                              onPlay: () => navigateByMediaItem(
                                context,
                                itemSource,
                                item,
                                section.items,
                                moreTarget: section.moreTarget,
                              ),
                            ),
                    onCreatorTap: () =>
                        navigateToCreatorProfile(context, itemSource, item),
                  ),
                );
              },
              childCount: section.items.length,
            ),
          ),
        ),
      );
      break;
  }

  return slivers;
}

/// 独立非 Sliver 形态的内容分区渲染组件。
class SectionRenderer extends StatelessWidget {
  const SectionRenderer({
    super.key,
    required this.source,
    required this.section,
    this.overrideLayoutHint,
  });

  /// 当前所属源。
  final SourceManifest source;

  /// 待渲染的分区数据。
  final ContentSection section;

  /// 可选外部覆写布局样式。
  final LayoutHint? overrideLayoutHint;

  @override
  Widget build(BuildContext context) {
    if (section.items.isEmpty) return const SizedBox.shrink();

    final hint = overrideLayoutHint ?? section.layoutHint;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final padding = ResponsiveBreakpoints.pagePaddingForWidth(width);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (section.title != null && section.title!.trim().isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(padding, 16, padding, 10),
                child: SectionHeader(
                  title: section.title!.trim(),
                  moreTarget: section.moreTarget,
                  onMoreTap: section.moreTarget != null
                      ? () => context.push(
                            AppRoutePaths.tag,
                            extra: TagListRouteArgs(
                              source: source,
                              target: section.moreTarget!,
                            ),
                          )
                      : null,
                ),
              ),
            switch (hint) {
              LayoutHint.bannerCarousel => _BannerCarouselSection(
                source: source,
                items: section.items,
                availableWidth: width,
                moreTarget: section.moreTarget,
              ),
              LayoutHint.horizontalRail => _HorizontalRailSection(
                source: source,
                items: section.items,
                availableWidth: width,
                moreTarget: section.moreTarget,
              ),
              LayoutHint.waterfall => Padding(
                padding: EdgeInsets.symmetric(horizontal: padding),
                child: _MasonryWaterfallGrid(
                  source: source,
                  items: section.items,
                  columnCount: ResponsiveBreakpoints.gridSpecFor(
                    hint,
                    width,
                  ).crossAxisCount,
                  spacing: width < ResponsiveBreakpoints.mobileMaxWidth ? 10 : 14,
                  moreTarget: section.moreTarget,
                ),
              ),
              _ => _EmbeddedGridSection(
                source: source,
                items: section.items,
                hint: hint,
                availableWidth: width,
                moreTarget: section.moreTarget,
              ),
            },
          ],
        );
      },
    );
  }
}

/// 分区标题栏与“更多”跳转按钮。
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.moreTarget,
    this.onMoreTap,
  });

  /// 分区标题文本。
  final String title;

  /// 查看更多目标锚点。
  final PageTarget? moreTarget;

  /// 点击更多按钮回调。
  final VoidCallback? onMoreTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;

    return Row(
      children: [
        Container(
          width: 3.5,
          height: 17,
          decoration: BoxDecoration(
            color: isDark ? AppTheme.netflixRed : theme.colorScheme.primary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
              color: isDark ? Colors.white : null,
            ),
          ),
        ),
        if (moreTarget != null && onMoreTap != null)
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onMoreTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '更多',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.subtleText,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.subtleText,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// 顶部焦点图轮播组件（支持响应式视口分屏预览、自动轮播与指示器）。
class _BannerCarouselSection extends StatefulWidget {
  const _BannerCarouselSection({
    required this.source,
    required this.items,
    required this.availableWidth,
    this.moreTarget,
  });

  final SourceManifest source;
  final List<MediaItem> items;
  final double availableWidth;
  final PageTarget? moreTarget;

  @override
  State<_BannerCarouselSection> createState() => _BannerCarouselSectionState();
}

class _BannerCarouselSectionState extends State<_BannerCarouselSection> {
  PageController? _controller;
  Timer? _autoPlayTimer;
  int _currentIndex = 0;
  double _lastFraction = -1;

  @override
  void initState() {
    super.initState();
    _initOrUpdateController();
    _startAutoPlay();
  }

  @override
  void didUpdateWidget(covariant _BannerCarouselSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _initOrUpdateController();
  }

  void _initOrUpdateController() {
    final fraction = ResponsiveBreakpoints.bannerViewportFraction(
      widget.availableWidth,
    );
    if ((fraction - _lastFraction).abs() > 0.01) {
      _lastFraction = fraction;
      _controller?.dispose();
      _controller = PageController(
        initialPage: _currentIndex.clamp(0, widget.items.length - 1),
        viewportFraction: fraction,
      );
    }
  }

  void _startAutoPlay() {
    _autoPlayTimer?.cancel();
    if (widget.items.length <= 1) return;
    _autoPlayTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _controller == null || !_controller!.hasClients) return;
      final next = (_currentIndex + 1) % widget.items.length;
      _controller!.animateToPage(
        next,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _autoPlayTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bannerHeight = ResponsiveBreakpoints.bannerHeight(widget.availableWidth);
    final isDesktopOrTablet =
        widget.availableWidth >= ResponsiveBreakpoints.mobileMaxWidth;

    return Column(
      children: [
        SizedBox(
          height: bannerHeight,
          child: Stack(
            children: [
              ScrollConfiguration(
                behavior: _DragFriendlyScrollBehavior(),
                child: PageView.builder(
                  controller: _controller,
                  itemCount: widget.items.length,
                  onPageChanged: (index) {
                    setState(() => _currentIndex = index);
                  },
                  itemBuilder: (context, index) {
                    final item = widget.items[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Consumer(
                        builder: (ctx, ref, _) => MediaCard(
                          item: item,
                          layoutHint: LayoutHint.bannerCarousel,
                          onTap: () => navigateByMediaItem(
                            context,
                            widget.source,
                            item,
                            widget.items,
                            moreTarget: widget.moreTarget,
                          ),
                          onLongPress: item.nextTarget != null
                              ? null
                              : () => showMediaLongPressActionSheet(
                                    context,
                                    ref: ref,
                                    source: widget.source,
                                    item: item,
                                    onPlay: () => navigateByMediaItem(
                                      context,
                                      widget.source,
                                      item,
                                      widget.items,
                                      moreTarget: widget.moreTarget,
                                    ),
                                  ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (isDesktopOrTablet && widget.items.length > 1) ...[
                Positioned(
                  left: 14,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _CarouselArrowButton(
                      icon: Icons.chevron_left_rounded,
                      onPressed: () {
                        final prev =
                            (_currentIndex - 1 + widget.items.length) %
                            widget.items.length;
                        _controller?.animateToPage(
                          prev,
                          duration: const Duration(milliseconds: 350),
                          curve: Curves.easeOutCubic,
                        );
                      },
                    ),
                  ),
                ),
                Positioned(
                  right: 14,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _CarouselArrowButton(
                      icon: Icons.chevron_right_rounded,
                      onPressed: () {
                        final next = (_currentIndex + 1) % widget.items.length;
                        _controller?.animateToPage(
                          next,
                          duration: const Duration(milliseconds: 350),
                          curve: Curves.easeOutCubic,
                        );
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (widget.items.length > 1) ...[
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(widget.items.length, (i) {
              final selected = i == _currentIndex;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: selected ? 18 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: selected
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(
                          context,
                        ).colorScheme.outline.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(999),
                ),
              );
            }),
          ),
        ],
      ],
    );
  }
}

class _CarouselArrowButton extends StatelessWidget {
  const _CarouselArrowButton({
    required this.icon,
    required this.onPressed,
  });

  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}

/// 横向推荐栏组件（兼容触屏滑动与桌面鼠标拖拽）。
class _HorizontalRailSection extends StatelessWidget {
  const _HorizontalRailSection({
    required this.source,
    required this.items,
    required this.availableWidth,
    this.moreTarget,
  });

  final SourceManifest source;
  final List<MediaItem> items;
  final double availableWidth;
  final PageTarget? moreTarget;

  @override
  Widget build(BuildContext context) {
    final padding = ResponsiveBreakpoints.pagePaddingForWidth(availableWidth);
    final cardWidth = ResponsiveBreakpoints.horizontalRailCardWidth(
      availableWidth,
    );
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final totalHeight = (cardWidth / 0.67) + (60.0 * textScale.clamp(1.0, 1.4));

    return SizedBox(
      height: totalHeight,
      child: ScrollConfiguration(
        behavior: _DragFriendlyScrollBehavior(),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: padding),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, index) {
            final item = items[index];
            return SizedBox(
              width: cardWidth,
              child: Consumer(
                builder: (ctx, ref, _) => MediaCard(
                  item: item,
                  layoutHint: LayoutHint.horizontalRail,
                  onTap: () => navigateByMediaItem(
                    context,
                    source,
                    item,
                    items,
                    moreTarget: moreTarget,
                  ),
                  onLongPress: item.nextTarget != null
                      ? null
                      : () => showMediaLongPressActionSheet(
                            context,
                            ref: ref,
                            source: source,
                            item: item,
                            onPlay: () => navigateByMediaItem(
                              context,
                              source,
                              item,
                              items,
                              moreTarget: moreTarget,
                            ),
                          ),
                  onCreatorTap: () =>
                      navigateToCreatorProfile(context, source, item),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 瀑布流多列自适应网格（按最短列贪心均衡分配，保留封面原始 aspectRatio）。
class _MasonryWaterfallGrid extends StatelessWidget {
  const _MasonryWaterfallGrid({
    required this.source,
    required this.items,
    required this.columnCount,
    required this.spacing,
    this.moreTarget,
    this.sourceLabels = const {},
    this.sourceLookup = const {},
  });

  final SourceManifest source;
  final List<MediaItem> items;
  final int columnCount;
  final double spacing;
  final PageTarget? moreTarget;
  final Map<String, String> sourceLabels;
  final Map<String, SourceManifest> sourceLookup;

  @override
  Widget build(BuildContext context) {
    final safeCols = columnCount.clamp(1, 8);
    final columns = List.generate(safeCols, (_) => <MediaItem>[]);
    final columnHeights = List.filled(safeCols, 0.0);

    for (final item in items) {
      var minCol = 0;
      for (var c = 1; c < safeCols; c++) {
        if (columnHeights[c] < columnHeights[minCol]) {
          minCol = c;
        }
      }
      columns[minCol].add(item);
      final ratio = (item.aspectRatio ?? 0.76).clamp(0.55, 1.85);
      // 估算封面相对高度并加上文本与底部元信息权重
      columnHeights[minCol] += (1 / ratio) + 0.42;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var c = 0; c < safeCols; c++) ...[
          if (c > 0) SizedBox(width: spacing),
          Expanded(
            child: Column(
              children: [
                for (var i = 0; i < columns[c].length; i++) ...[
                  if (i > 0) SizedBox(height: spacing),
                  Builder(
                    builder: (context) {
                      final item = columns[c][i];
                      final itemSource = sourceLookup[item.sourceId] ?? source;
                      return Consumer(
                        builder: (ctx, ref, _) => MediaCard(
                          item: item,
                          layoutHint: LayoutHint.waterfall,
                          sourceLabel: sourceLabels[item.sourceId],
                          onTap: () => navigateByMediaItem(
                            context,
                            itemSource,
                            item,
                            items,
                            moreTarget: moreTarget,
                          ),
                          onLongPress: item.nextTarget != null
                              ? null
                              : () => showMediaLongPressActionSheet(
                                    context,
                                    ref: ref,
                                    source: itemSource,
                                    item: item,
                                    onPlay: () => navigateByMediaItem(
                                      context,
                                      itemSource,
                                      item,
                                      items,
                                      moreTarget: moreTarget,
                                    ),
                                  ),
                          onCreatorTap: () =>
                              navigateToCreatorProfile(context, itemSource, item),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _EmbeddedGridSection extends StatelessWidget {
  const _EmbeddedGridSection({
    required this.source,
    required this.items,
    required this.hint,
    required this.availableWidth,
    this.moreTarget,
  });

  final SourceManifest source;
  final List<MediaItem> items;
  final LayoutHint hint;
  final double availableWidth;
  final PageTarget? moreTarget;

  @override
  Widget build(BuildContext context) {
    final spec = ResponsiveBreakpoints.gridSpecFor(hint, availableWidth);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return GridView.builder(
      padding: EdgeInsets.symmetric(horizontal: spec.horizontalPadding),
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      gridDelegate: spec.buildSliverDelegate(
        availableWidth,
        textScale: textScale,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return Consumer(
          builder: (ctx, ref, _) => MediaCard(
            item: item,
            layoutHint: hint,
            onTap: () => navigateByMediaItem(
              context,
              source,
              item,
              items,
              moreTarget: moreTarget,
            ),
            onLongPress: item.nextTarget != null
                ? null
                : () => showMediaLongPressActionSheet(
                      context,
                      ref: ref,
                      source: source,
                      item: item,
                      onPlay: () => navigateByMediaItem(
                        context,
                        source,
                        item,
                        items,
                        moreTarget: moreTarget,
                      ),
                    ),
            onCreatorTap: () => navigateToCreatorProfile(context, source, item),
          ),
        );
      },
    );
  }
}

/// 允许触屏与桌面鼠标拖拽横向滚动的滚动行为定义。
class _DragFriendlyScrollBehavior extends MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}

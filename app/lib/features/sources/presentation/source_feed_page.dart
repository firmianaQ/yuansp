import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/downloads/download_models.dart';
import '../../../core/downloads/media_cache_actions.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/media_cache_badge.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/state_views.dart';

/// 单个解析源的主打短视频流发现主页：双列 3:4 竖版卡片 + 顶部分类胶囊 + 一键全屏沉浸连刷。
class SourceFeedPage extends ConsumerStatefulWidget {
  const SourceFeedPage({super.key, required this.args});

  /// 传入的解析源清单参数。
  final SourceFeedRouteArgs args;

  @override
  ConsumerState<SourceFeedPage> createState() => _SourceFeedPageState();
}

class _SourceFeedPageState extends ConsumerState<SourceFeedPage> {
  final ScrollController _scrollController = ScrollController();

  bool _loadingTabs = true;
  bool _loadingPage = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _nextPage = 2;

  List<CategoryTab> _tabs = const [];
  int _selectedTabIndex = 0;
  List<MediaItem> _items = const [];
  YspException? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadInitial();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _loadingMore || !_hasMore) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      _loadMore();
    }
  }

  CategoryTab? get _activeTab => _tabs.isNotEmpty
      ? _tabs[_selectedTabIndex.clamp(0, _tabs.length - 1)]
      : null;

  Future<void> _loadInitial() async {
    setState(() {
      _loadingTabs = true;
      _error = null;
    });

    final exec = ref.read(sourceExecutionServiceProvider);
    try {
      final tabs = await exec.loadHomeTabs(widget.args.source);
      if (!mounted) return;
      final effectiveTabs = tabs.isNotEmpty
          ? tabs
          : const [
              CategoryTab(
                id: 'home',
                title: '推荐',
                target: PageTarget(type: 'home', id: ''),
              ),
            ];
      setState(() {
        _tabs = effectiveTabs;
        _selectedTabIndex = 0;
        _loadingTabs = false;
      });
      await _loadTabContent(0);
    } on YspException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingTabs = false;
        _error = e;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingTabs = false;
        _error = YspException(
          YspErrorCode.parseError,
          '加载分类失败：$e',
          sourceId: widget.args.source.id,
          cause: e,
        );
      });
    }
  }

  Future<void> _loadTabContent(int tabIndex) async {
    if (_tabs.isEmpty) return;
    final tab = _tabs[tabIndex.clamp(0, _tabs.length - 1)];
    setState(() {
      _selectedTabIndex = tabIndex;
      _loadingPage = true;
      _error = null;
    });

    final exec = ref.read(sourceExecutionServiceProvider);
    try {
      final page = await exec.loadSectionPage(
        widget.args.source,
        tab.target,
        page: 1,
      );
      if (!mounted || _selectedTabIndex != tabIndex) return;
      final items = page.allItems;
      setState(() {
        _loadingPage = false;
        _items = items;
        _hasMore = page.hasMore;
        _nextPage = page.nextPage ?? 2;
      });
      if (widget.args.startInImmersive && items.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openShortFeedAt(0);
        });
      }
    } on YspException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingPage = false;
        _error = e;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingPage = false;
        _error = YspException(
          YspErrorCode.parseError,
          '加载内容失败：$e',
          sourceId: widget.args.source.id,
          cause: e,
        );
      });
    }
  }

  Future<void> _loadMore() async {
    final tab = _activeTab;
    if (tab == null || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    final exec = ref.read(sourceExecutionServiceProvider);
    try {
      final page = await exec.loadSectionPage(
        widget.args.source,
        tab.target,
        page: _nextPage,
      );
      if (!mounted) return;
      final seen = _items.map((e) => e.id).toSet();
      final incoming = page.allItems.where((e) => !seen.contains(e.id)).toList();
      setState(() {
        _items = [..._items, ...incoming];
        _hasMore = page.hasMore && incoming.isNotEmpty;
        _nextPage = page.nextPage ?? (_nextPage + 1);
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _openShortFeedAt(int index) {
    if (_items.isEmpty) return;
    final tab = _activeTab;
    context.push(
      AppRoutePaths.shortFeed,
      extra: ShortFeedRouteArgs(
        source: widget.args.source,
        items: _items,
        initialIndex: index.clamp(0, _items.length - 1),
        moreTarget: tab?.target,
        isLocalFeed: false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final source = widget.args.source;
    final downloadGroupMap = ref.watch(downloadGroupMapProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(source.name),
        actions: [
          if (_items.isNotEmpty)
            TextButton.icon(
              onPressed: () => _openShortFeedAt(0),
              icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
              label: const Text('沉浸连刷'),
            ),
          if (source.capabilities.isEmpty ||
              source.capabilities.contains(SourceCapability.search))
            IconButton(
              tooltip: '搜索片源',
              onPressed: () {
                context.push(
                  AppRoutePaths.search,
                  extra: SearchRouteArgs(initialSourceId: source.id),
                );
              },
              icon: const Icon(Icons.search_rounded),
            ),
          const SizedBox(width: 4),
        ],
        bottom: _tabs.length > 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(46),
                child: SizedBox(
                  height: 46,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    scrollDirection: Axis.horizontal,
                    itemCount: _tabs.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (ctx, idx) {
                      final tab = _tabs[idx];
                      final selected = idx == _selectedTabIndex;
                      return GestureDetector(
                        onTap: () => _loadTabContent(idx),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? (theme.brightness == Brightness.dark
                                    ? Colors.white
                                    : theme.colorScheme.primary)
                                : colors.mutedSurface,
                            borderRadius: BorderRadius.circular(
                              theme.brightness == Brightness.dark ? 6 : 20,
                            ),
                            border: Border.all(
                              color: selected
                                  ? (theme.brightness == Brightness.dark
                                      ? Colors.white
                                      : theme.colorScheme.primary)
                                  : colors.cardBorder,
                              width: 0.75,
                            ),
                          ),
                          child: Text(
                            tab.title,
                            style: TextStyle(
                              color: selected
                                  ? (theme.brightness == Brightness.dark
                                      ? Colors.black
                                      : theme.colorScheme.onPrimary)
                                  : colors.subtleText,
                              fontSize: 12.5,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              )
            : null,
      ),
      body: RefreshIndicator(
        onRefresh: () => _loadTabContent(_selectedTabIndex),
        child: Builder(
          builder: (context) {
            if (_loadingTabs || (_loadingPage && _items.isEmpty)) {
              return const Center(
                child: CircularProgressIndicator(strokeWidth: 2.2),
              );
            }

            if (_error != null && _items.isEmpty) {
              return AppErrorView(
                error: _error!,
                onRetry: () => _loadTabContent(_selectedTabIndex),
                secondaryLabel: '查看运行日志',
                onSecondaryAction: () => context.push(AppRoutePaths.sourceLogs),
              );
            }

            if (_items.isEmpty) {
              return AppEmptyView(
                icon: Icons.movie_filter_outlined,
                title: '当前分类暂无内容',
                subtitle: '可以切换顶部分类标签，或点击右上角搜索查找作品。',
                actionLabel: '重新加载',
                onAction: () => _loadTabContent(_selectedTabIndex),
              );
            }

            return LayoutBuilder(
              builder: (ctx, constraints) {
                final w = constraints.maxWidth;
                final cols = w >= 1000
                    ? 5
                    : (w >= 700 ? 4 : (w >= 480 ? 3 : 2));
                return CustomScrollView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                      sliver: SliverGrid(
                        gridDelegate:
                            SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisSpacing: 16,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.60,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (ctx, idx) {
                            final item = _items[idx];
                            final cacheGroup =
                                downloadGroupMap['${source.id}::${item.id}'] ??
                                downloadGroupMap['${item.sourceId}::${item.id}'];
                            return _ShortPosterGridCard(
                              item: item,
                              cacheGroup: cacheGroup,
                              onTap: () => _openShortFeedAt(idx),
                              onLongPress: () => showMediaLongPressActionSheet(
                                context,
                                ref: ref,
                                source: source,
                                item: item,
                                onPlay: () => _openShortFeedAt(idx),
                              ),
                            );
                          },
                          childCount: _items.length,
                        ),
                      ),
                    ),
                    if (_loadingMore)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _ShortPosterGridCard extends StatelessWidget {
  const _ShortPosterGridCard({
    required this.item,
    required this.onTap,
    this.cacheGroup,
    this.onLongPress,
  });

  final MediaItem item;
  final VoidCallback onTap;
  final MediaDownloadGroup? cacheGroup;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(
                  theme.brightness == Brightness.dark ? 6 : 16,
                ),
                border: Border.all(color: colors.cardBorder, width: 0.75),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MediaCoverImage(
                    resource: item.cover,
                    fit: BoxFit.cover,
                    placeholderIcon: Icons.movie_creation_outlined,
                  ),
                  if (cacheGroup != null && cacheGroup!.badgeLabel.isNotEmpty)
                    Positioned(
                      top: 8,
                      left: 8,
                      right: item.badge != null && item.badge!.trim().isNotEmpty
                          ? 64
                          : 8,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: MediaCacheBadge(group: cacheGroup),
                      ),
                    ),
                  if (item.badge != null && item.badge!.trim().isNotEmpty)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.56),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          item.badge!.trim(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  if (item.durationText != null &&
                      item.durationText!.trim().isNotEmpty)
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.56),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          item.durationText!.trim(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
              height: 1.25,
            ),
          ),
          if (item.subtitle != null && item.subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              item.subtitle!.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.subtleText,
                fontSize: 11,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

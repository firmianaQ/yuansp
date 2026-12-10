import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/filter_group_bar.dart';
import '../../../shared/widgets/pill_tab_bar.dart';
import '../../../shared/widgets/responsive_breakpoints.dart';
import '../../../shared/widgets/section_renderer.dart';
import '../../../shared/widgets/state_views.dart';

/// 二级标签 / 分类 / 专题列表页（同步支持沙盒试运行预览与自动探查子 Tab）。
class TagListPage extends ConsumerStatefulWidget {
  const TagListPage({
    super.key,
    required this.args,
  });

  /// 页面路由参数。
  final TagListRouteArgs args;

  @override
  ConsumerState<TagListPage> createState() => _TagListPageState();
}

class _TagListPageState extends ConsumerState<TagListPage> {
  final ScrollController _scrollController = ScrollController();

  int _loadTicket = 0;
  bool _probing = true;
  Object? _probeError;

  List<CategoryTab> _subTabs = const [];
  int _selectedTabIndex = 0;

  bool _loadingPage = false;
  bool _loadingMore = false;
  Object? _pageError;
  List<ContentSection> _sections = const [];
  List<FilterGroup> _dynamicFilters = const [];
  Map<String, String> _selectedFilters = const {};
  bool _hasMore = false;
  int _nextPage = 2;
  bool _searchOnlyHint = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _initPage();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_loadingPage || _loadingMore || !_hasMore) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 280) {
      _loadCurrentTarget(loadMore: true);
    }
  }

  PageTarget get _activeTarget {
    if (_subTabs.isNotEmpty) {
      return _subTabs[_selectedTabIndex].target;
    }
    return widget.args.target;
  }

  Future<void> _initPage() async {
    final ticket = ++_loadTicket;
    setState(() {
      _probing = true;
      _probeError = null;
      _subTabs = const [];
      _selectedTabIndex = 0;
      _sections = const [];
      _dynamicFilters = const [];
      _selectedFilters = const {};
      _pageError = null;
      _hasMore = false;
      _nextPage = 2;
      _searchOnlyHint = false;
    });

    try {
      final target = widget.args.target;
      List<CategoryTab> discoveredTabs = _parseTabsFromExtra(target.extra);

      final shouldProbeHomeTabs =
          discoveredTabs.isEmpty &&
          (target.type == 'homeTabs' ||
              target.type == 'home' ||
              widget.args.isSandboxPreview);

      if (shouldProbeHomeTabs) {
        try {
          final service = ref.read(sourceExecutionServiceProvider);
          final probed = await service.loadHomeTabs(widget.args.source);
          if (!mounted || ticket != _loadTicket) return;
          if (probed.isNotEmpty) {
            discoveredTabs = probed;
          }
        } catch (e) {
          // 沙盒试运行模式下若加载首页 Tab 直接失败则展示明确报错，其余场景降级直拉分页
          if (widget.args.isSandboxPreview && target.type == 'homeTabs') {
            setState(() {
              _probing = false;
              _probeError = e;
            });
            return;
          }
        }
      }

      if (!mounted || ticket != _loadTicket) return;

      var initialIndex = 0;
      if (discoveredTabs.isNotEmpty) {
        final matched = discoveredTabs.indexWhere(
          (t) => t.id == target.id || t.target.id == target.id,
        );
        if (matched >= 0) initialIndex = matched;
      }

      setState(() {
        _probing = false;
        _subTabs = discoveredTabs;
        _selectedTabIndex = initialIndex;
        _selectedFilters = discoveredTabs.isNotEmpty
            ? _buildDefaultFilters(discoveredTabs[initialIndex].filters)
            : const {};
      });

      await _loadCurrentTarget(ticket: ticket);
    } catch (e) {
      if (!mounted || ticket != _loadTicket) return;
      setState(() {
        _probing = false;
        _probeError = e;
      });
    }
  }

  List<CategoryTab> _parseTabsFromExtra(Map<String, dynamic> extra) {
    final raw = extra['tabs'];
    if (raw is! List) return const [];
    final tabs = <CategoryTab>[];
    for (final item in raw) {
      if (item is Map) {
        tabs.add(CategoryTab.fromJson(JsonHelpers.asMap(item)));
      }
    }
    return tabs;
  }

  Map<String, String> _buildDefaultFilters(List<FilterGroup> groups) {
    final map = <String, String>{};
    for (final g in groups) {
      if (g.defaultValue != null && g.defaultValue!.isNotEmpty) {
        map[g.key] = g.defaultValue!;
      } else if (g.options.isNotEmpty) {
        map[g.key] = g.options.first.value;
      }
    }
    return map;
  }

  Future<void> _loadCurrentTarget({
    bool loadMore = false,
    int? ticket,
  }) async {
    final activeTicket = ticket ?? ++_loadTicket;
    final pageNum = loadMore ? _nextPage : 1;

    setState(() {
      if (loadMore) {
        _loadingMore = true;
      } else {
        _loadingPage = true;
        _pageError = null;
        _searchOnlyHint = false;
      }
    });

    try {
      final service = ref.read(sourceExecutionServiceProvider);
      final pageData = await service.loadSectionPage(
        widget.args.source,
        _activeTarget,
        page: pageNum,
        filters: _selectedFilters,
      );
      if (!mounted || activeTicket != _loadTicket) return;

      setState(() {
        if (loadMore) {
          _loadingMore = false;
          _sections = _mergeSections(_sections, pageData.sections);
        } else {
          _loadingPage = false;
          _sections = pageData.sections;
          _dynamicFilters = pageData.filters;
          _searchOnlyHint = pageData.searchOnlyHint;
        }
        _hasMore = pageData.hasMore;
        _nextPage = pageData.nextPage ?? (pageNum + 1);
      });
    } catch (e) {
      if (!mounted || activeTicket != _loadTicket) return;
      setState(() {
        if (loadMore) {
          _loadingMore = false;
        } else {
          _loadingPage = false;
          _pageError = e;
        }
      });
      if (loadMore && mounted) {
        final msg = e is YspException ? e.userMessage : '加载更多失败，请稍后重试';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    }
  }

  List<ContentSection> _mergeSections(
    List<ContentSection> existing,
    List<ContentSection> incoming,
  ) {
    if (incoming.isEmpty) return existing;
    if (existing.isEmpty) return incoming;
    final result = List<ContentSection>.from(existing);
    for (var i = 0; i < incoming.length; i++) {
      final sec = incoming[i];
      if (i == 0 && result.isNotEmpty) {
        final last = result.last;
        final canMerge =
            last.layoutHint != LayoutHint.bannerCarousel &&
            last.layoutHint != LayoutHint.horizontalRail &&
            (last.id == sec.id ||
                ((sec.title == null || sec.title!.isEmpty) &&
                    last.layoutHint == sec.layoutHint));
        if (canMerge) {
          result[result.length - 1] = ContentSection(
            id: last.id,
            title: last.title,
            layoutHint: last.layoutHint,
            moreTarget: last.moreTarget ?? sec.moreTarget,
            items: [...last.items, ...sec.items],
            cacheTtlSec: last.cacheTtlSec,
          );
          continue;
        }
      }
      result.add(sec);
    }
    return result;
  }

  void _onSelectSubTab(int index) {
    if (index == _selectedTabIndex && !_loadingPage) return;
    final tab = _subTabs[index];
    setState(() {
      _selectedTabIndex = index;
      _sections = const [];
      _dynamicFilters = const [];
      _selectedFilters = _buildDefaultFilters(tab.filters);
      _hasMore = false;
      _nextPage = 2;
    });
    _loadCurrentTarget();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final title = widget.args.target.title?.trim().isNotEmpty == true
        ? widget.args.target.title!.trim()
        : (widget.args.isSandboxPreview
              ? '${widget.args.source.name} · 沙盒预览'
              : '专题内容');

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (widget.args.isSandboxPreview) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.warning.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: colors.warning.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  '沙盒试运行',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: colors.warning,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          IconButton(
            tooltip: '刷新当前页',
            onPressed: _initPage,
            icon: const Icon(Icons.refresh_rounded),
          ),
          if (widget.args.isSandboxPreview)
            IconButton(
              tooltip: '查看运行日志',
              onPressed: () => context.push(AppRoutePaths.sourceLogs),
              icon: const Icon(Icons.terminal_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          if (widget.args.isSandboxPreview)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.08),
                border: Border(
                  bottom: BorderSide(color: colors.cardBorder),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.science_outlined,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '免保存沙盒预览模式：正在运行「${widget.args.source.name}」的临时编辑配置',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(child: _buildBody(context)),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_probing) {
      return const AppLoadingView(message: '正在探查专题结构...');
    }

    if (_probeError != null) {
      return AppErrorView(
        error: _probeError!,
        title: '无法加载专题结构',
        onRetry: _initPage,
        secondaryLabel: '查看运行日志',
        onSecondaryAction: () => context.push(AppRoutePaths.sourceLogs),
      );
    }

    final activeTab = _subTabs.isNotEmpty ? _subTabs[_selectedTabIndex] : null;
    final filterGroups = _mergeFilterGroups(
      activeTab?.filters ?? const [],
      _dynamicFilters,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final padding = ResponsiveBreakpoints.pagePaddingForWidth(width);

        return RefreshIndicator(
          onRefresh: () => _loadCurrentTarget(),
          child: CustomScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (_subTabs.length > 1)
                SliverToBoxAdapter(
                  child: PillCategoryTabBar(
                    tabs: _subTabs,
                    selectedIndex: _selectedTabIndex,
                    horizontalPadding: padding,
                    onSelected: _onSelectSubTab,
                  ),
                ),
              if (filterGroups.isNotEmpty)
                SliverToBoxAdapter(
                  child: FilterGroupBar(
                    groups: filterGroups,
                    selectedFilters: _selectedFilters,
                    horizontalPadding: padding,
                    onChanged: (k, v) {
                      setState(() {
                        _selectedFilters = {..._selectedFilters, k: v};
                        _nextPage = 2;
                      });
                      _loadCurrentTarget();
                    },
                  ),
                ),
              if (_loadingPage)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppLoadingView(message: '正在加载专题内容...'),
                )
              else if (_pageError != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppErrorView(
                    error: _pageError!,
                    title: '专题内容加载失败',
                    onRetry: () => _loadCurrentTarget(),
                    secondaryLabel: '查看运行日志',
                    onSecondaryAction: () =>
                        context.push(AppRoutePaths.sourceLogs),
                  ),
                )
              else if (_searchOnlyHint)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppEmptyView(
                    icon: Icons.search_rounded,
                    title: '该入口仅支持搜索查询',
                    subtitle: '当前目标未返回目录流，可使用聚合搜索页查找影片。',
                    actionLabel: '前往搜索',
                    onAction: () => context.push(
                      AppRoutePaths.search,
                      extra: SearchRouteArgs(
                        initialSourceId: widget.args.source.id,
                      ),
                    ),
                  ),
                )
              else if (_sections.every((s) => s.items.isEmpty))
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppEmptyView(
                    icon: Icons.video_library_outlined,
                    title: '该专题暂无更多内容',
                    subtitle: '试试调整筛选条件或下拉刷新。',
                    actionLabel: '重新加载',
                    onAction: () => _loadCurrentTarget(),
                  ),
                )
              else ...[
                for (final section in _sections)
                  ...buildSectionSlivers(
                    context: context,
                    source: widget.args.source,
                    section: section,
                    availableWidth: width,
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 22),
                    child: Center(
                      child: _loadingMore
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                  ),
                                ),
                                SizedBox(width: 10),
                                Text('正在加载更多...', style: TextStyle(fontSize: 13)),
                              ],
                            )
                          : _hasMore
                          ? TextButton.icon(
                              onPressed: () =>
                                  _loadCurrentTarget(loadMore: true),
                              icon: const Icon(Icons.expand_more_rounded),
                              label: const Text('加载更多'),
                            )
                          : Text(
                              '已展示全部内容',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: context.appColors.subtleText,
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  List<FilterGroup> _mergeFilterGroups(
    List<FilterGroup> tabFilters,
    List<FilterGroup> pageFilters,
  ) {
    if (tabFilters.isEmpty) return pageFilters;
    if (pageFilters.isEmpty) return tabFilters;
    final seen = <String>{for (final g in tabFilters) g.key};
    return [
      ...tabFilters,
      for (final g in pageFilters)
        if (seen.add(g.key)) g,
    ];
  }
}

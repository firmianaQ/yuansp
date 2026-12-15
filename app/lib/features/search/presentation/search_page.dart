import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/responsive_breakpoints.dart';
import '../../../shared/widgets/section_renderer.dart';
import '../../../shared/widgets/series_design_system.dart';
import '../../../shared/widgets/state_views.dart';
import '../../../shared/widgets/windows_series_navigation.dart';
import '../../player/application/windows_series.dart';

/// 搜索模式枚举。
enum _SearchMode {
  /// 跨源并发聚合搜索。
  aggregate,

  /// 仅搜索当前选中单源。
  single,
}

/// 单源在聚合搜索中的实时响应状态。
class _AggregateSourceSlot {
  const _AggregateSourceSlot({
    required this.source,
    this.isPending = true,
    this.items = const [],
    this.elapsedMs = 0,
    this.error,
  });

  final SourceManifest source;
  final bool isPending;
  final List<MediaItem> items;
  final int elapsedMs;
  final YspException? error;

  _AggregateSourceSlot copyWith({
    bool? isPending,
    List<MediaItem>? items,
    int? elapsedMs,
    YspException? error,
  }) {
    return _AggregateSourceSlot(
      source: source,
      isPending: isPending ?? this.isPending,
      items: items ?? this.items,
      elapsedMs: elapsedMs ?? this.elapsedMs,
      error: error ?? this.error,
    );
  }
}

/// 单源与跨源并发聚合搜索页面。
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.args,
  });

  /// 搜索页初始传参（可携带预设关键词与单源 ID）。
  final SearchRouteArgs? args;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _keywordController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _singleScrollController = ScrollController();

  late _SearchMode _mode;
  String? _selectedSingleSourceId;
  final Set<String> _selectedAggregateIds = <String>{};
  final Set<String> _knownAggregateSourceIds = <String>{};
  bool _aggregateIdsInitialized = false;
  bool _showSourcePickerPanel = false;
  bool _groupAggregateBySource = false;

  String _activeKeyword = '';
  int _searchTicket = 0;

  // 聚合搜索状态
  StreamSubscription<AggregateSearchResult>? _aggregateSub;
  final Map<String, _AggregateSourceSlot> _aggregateSlots = {};
  String? _filterAggregateSourceId;
  bool _aggregateFinished = false;

  // 单源搜索状态
  bool _singleLoading = false;
  bool _singleLoadingMore = false;
  Object? _singleError;
  List<MediaItem> _singleItems = const [];
  bool _singleHasMore = false;
  int _singleNextPage = 2;

  @override
  void initState() {
    super.initState();
    final initialKw = widget.args?.initialKeyword?.trim() ?? '';
    final initialSourceId = widget.args?.initialSourceId;

    _selectedSingleSourceId = initialSourceId;
    _mode = (initialKw.isNotEmpty && initialSourceId != null)
        ? _SearchMode.single
        : _SearchMode.aggregate;

    if (initialKw.isNotEmpty) {
      _keywordController.text = initialKw;
    }

    _singleScrollController.addListener(_onSingleScroll);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (initialKw.isNotEmpty) {
        _executeSearch(initialKw);
      } else {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _aggregateSub?.cancel();
    _singleScrollController.removeListener(_onSingleScroll);
    _singleScrollController.dispose();
    _keywordController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onSingleScroll() {
    if (_mode != _SearchMode.single) return;
    if (!_singleScrollController.hasClients) return;
    if (_singleLoading || _singleLoadingMore || !_singleHasMore) return;
    final pos = _singleScrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 260) {
      _loadSingleMore();
    }
  }

  void _syncAvailableSources(List<InstalledSourceEntry> sources) {
    final validIds = sources.map((e) => e.manifest.id).toSet();

    if (!_aggregateIdsInitialized && sources.isNotEmpty) {
      _aggregateIdsInitialized = true;
      for (final entry in sources) {
        final caps = entry.manifest.capabilities;
        if (caps.isEmpty || caps.contains(SourceCapability.search)) {
          _selectedAggregateIds.add(entry.manifest.id);
        }
        _knownAggregateSourceIds.add(entry.manifest.id);
      }
      if (_selectedAggregateIds.isEmpty) {
        _selectedAggregateIds.addAll(validIds);
      }
    } else {
      _selectedAggregateIds.removeWhere((id) => !validIds.contains(id));
      _knownAggregateSourceIds.removeWhere((id) => !validIds.contains(id));
      // 新导入且具备搜索能力的源自动勾选加入聚合搜索，避免用户新装源后仍只搜旧源
      for (final entry in sources) {
        final id = entry.manifest.id;
        if (_knownAggregateSourceIds.add(id)) {
          final caps = entry.manifest.capabilities;
          if (caps.isEmpty || caps.contains(SourceCapability.search)) {
            _selectedAggregateIds.add(id);
          }
        }
      }
      if (_selectedAggregateIds.isEmpty && validIds.isNotEmpty) {
        _selectedAggregateIds.addAll(validIds);
      }
    }

    if (_selectedSingleSourceId == null ||
        !validIds.contains(_selectedSingleSourceId)) {
      final active = ref.read(activeSourceProvider);
      if (active != null && validIds.contains(active.manifest.id)) {
        _selectedSingleSourceId = active.manifest.id;
      } else if (sources.isNotEmpty) {
        _selectedSingleSourceId = sources.first.manifest.id;
      }
    }
  }

  Future<void> _executeSearch(String rawKeyword) async {
    final keyword = rawKeyword.trim();
    if (keyword.isEmpty) {
      _clearActiveResults();
      return;
    }

    FocusScope.of(context).unfocus();
    await ref.read(appDatabaseProvider).addSearchKeyword(keyword);
    if (!mounted) return;

    final visibleSources =
        ref.read(installedSourcesProvider).value ?? const <InstalledSourceEntry>[];
    _syncAvailableSources(visibleSources);

    setState(() {
      _activeKeyword = keyword;
    });

    if (_mode == _SearchMode.aggregate) {
      _startAggregateSearch(visibleSources, keyword);
    } else {
      _startSingleSearch(visibleSources, keyword);
    }
  }

  void _clearActiveResults() {
    _aggregateSub?.cancel();
    _aggregateSub = null;
    setState(() {
      _activeKeyword = '';
      _aggregateSlots.clear();
      _filterAggregateSourceId = null;
      _aggregateFinished = false;
      _singleLoading = false;
      _singleLoadingMore = false;
      _singleError = null;
      _singleItems = const [];
      _singleHasMore = false;
      _singleNextPage = 2;
    });
  }

  void _startAggregateSearch(
    List<InstalledSourceEntry> visibleSources,
    String keyword,
  ) {
    _aggregateSub?.cancel();
    final ticket = ++_searchTicket;

    final selectedSources = visibleSources
        .where((e) => _selectedAggregateIds.contains(e.manifest.id))
        .map((e) => e.manifest)
        .toList(growable: false);

    setState(() {
      _aggregateSlots.clear();
      for (final s in selectedSources) {
        _aggregateSlots[s.id] = _AggregateSourceSlot(source: s);
      }
      _filterAggregateSourceId = null;
      _aggregateFinished = selectedSources.isEmpty;
    });

    if (selectedSources.isEmpty) return;

    final service = ref.read(sourceExecutionServiceProvider);
    _aggregateSub = service
        .aggregateSearch(selectedSources, keyword, page: 1)
        .listen(
          (result) {
            if (!mounted || ticket != _searchTicket) return;
            setState(() {
              _aggregateSlots[result.source.id] = _AggregateSourceSlot(
                source: result.source,
                isPending: false,
                items: result.items,
                elapsedMs: result.elapsedMs,
                error: result.error,
              );
            });
          },
          onError: (_) {
            if (!mounted || ticket != _searchTicket) return;
            setState(() {
              for (final key in _aggregateSlots.keys.toList()) {
                final cur = _aggregateSlots[key]!;
                if (cur.isPending) {
                  _aggregateSlots[key] = cur.copyWith(isPending: false);
                }
              }
              _aggregateFinished = true;
            });
          },
          onDone: () {
            if (!mounted || ticket != _searchTicket) return;
            setState(() {
              for (final key in _aggregateSlots.keys.toList()) {
                final cur = _aggregateSlots[key]!;
                if (cur.isPending) {
                  _aggregateSlots[key] = cur.copyWith(isPending: false);
                }
              }
              _aggregateFinished = true;
            });
          },
        );
  }

  Future<void> _startSingleSearch(
    List<InstalledSourceEntry> visibleSources,
    String keyword,
  ) async {
    _aggregateSub?.cancel();
    final source = visibleSources
        .where((e) => e.manifest.id == _selectedSingleSourceId)
        .firstOrNull
        ?.manifest;
    if (source == null) return;

    final ticket = ++_searchTicket;
    setState(() {
      _singleLoading = true;
      _singleLoadingMore = false;
      _singleError = null;
      _singleItems = const [];
      _singleHasMore = false;
      _singleNextPage = 2;
    });

    try {
      final service = ref.read(sourceExecutionServiceProvider);
      final page = await service.search(source, keyword, page: 1);
      if (!mounted || ticket != _searchTicket) return;

      setState(() {
        _singleLoading = false;
        _singleItems = page.allItems;
        _singleHasMore = page.hasMore;
        _singleNextPage = page.nextPage ?? 2;
      });
    } catch (e) {
      if (!mounted || ticket != _searchTicket) return;
      setState(() {
        _singleLoading = false;
        _singleError = e;
      });
    }
  }

  Future<void> _loadSingleMore() async {
    final visibleSources =
        ref.read(installedSourcesProvider).value ?? const <InstalledSourceEntry>[];
    final source = visibleSources
        .where((e) => e.manifest.id == _selectedSingleSourceId)
        .firstOrNull
        ?.manifest;
    if (source == null || _activeKeyword.isEmpty) return;

    final ticket = _searchTicket;
    final targetPage = _singleNextPage;
    setState(() => _singleLoadingMore = true);

    try {
      final service = ref.read(sourceExecutionServiceProvider);
      final page = await service.search(
        source,
        _activeKeyword,
        page: targetPage,
      );
      if (!mounted || ticket != _searchTicket) return;

      setState(() {
        _singleLoadingMore = false;
        _singleItems = [..._singleItems, ...page.allItems];
        _singleHasMore = page.hasMore;
        _singleNextPage = page.nextPage ?? (targetPage + 1);
      });
    } catch (e) {
      if (!mounted || ticket != _searchTicket) return;
      setState(() => _singleLoadingMore = false);
      final msg = e is YspException ? e.userMessage : '加载更多搜索结果失败';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  void _switchMode(_SearchMode nextMode) {
    if (_mode == nextMode) return;
    setState(() => _mode = nextMode);
    if (_activeKeyword.isNotEmpty) {
      final visible =
          ref.read(installedSourcesProvider).value ?? const <InstalledSourceEntry>[];
      if (nextMode == _SearchMode.aggregate) {
        _startAggregateSearch(visible, _activeKeyword);
      } else {
        _startSingleSearch(visible, _activeKeyword);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sourcesAsync = ref.watch(installedSourcesProvider);
    final visibleSources =
        sourcesAsync.value ?? const <InstalledSourceEntry>[];
    _syncAvailableSources(visibleSources);

    final desktop = ref.watch(windowsSeriesProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final page = Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: _SearchInputBar(
          controller: _keywordController,
          focusNode: _focusNode,
          onChanged: (text) {
            setState(() {});
            if (text.trim().isEmpty && _activeKeyword.isNotEmpty) {
              _clearActiveResults();
            }
          },
          onClear: () {
            _keywordController.clear();
            _clearActiveResults();
            _focusNode.requestFocus();
          },
          onSubmitted: _executeSearch,
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: FilledButton(
              onPressed: () => _executeSearch(_keywordController.text),
              style: FilledButton.styleFrom(
                backgroundColor: isDark ? AppTheme.netflixRed : null,
                foregroundColor: isDark ? Colors.white : null,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                minimumSize: const Size(64, 38),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(isDark ? 6 : 12),
                ),
              ),
              child: const Text('搜索'),
            ),
          ),
        ],
      ),
      body: sourcesAsync.when(
        loading: () => const AppLoadingView(message: '正在读取可用视频源...'),
        error: (err, _) => AppErrorView(
          error: err,
          title: '读取视频源列表失败',
          onRetry: () => ref.invalidate(allInstalledSourcesProvider),
        ),
        data: (sources) {
          if (sources.isEmpty) {
            return AppEmptyView(
              icon: Icons.search_off_rounded,
              title: '暂无可搜索的视频源',
              subtitle: '请先在「源管理与源商店」中安装并启用至少一个视频源。',
              actionLabel: '前往源管理',
              onAction: () => context.go(AppRoutePaths.sources),
            );
          }

          return Column(
            children: [
              _buildModeToolbar(context, sources),
              if (_showSourcePickerPanel)
                _buildSourceScopePanel(context, sources),
              Expanded(
                child: _activeKeyword.isEmpty
                    ? _buildSearchHistoryView(context)
                    : _mode == _SearchMode.aggregate
                    ? _buildAggregateResultsView(context)
                    : _buildSingleResultsView(context, sources),
              ),
            ],
          );
        },
      ),
    );
    return desktop
        ? WindowsSeriesNavigation(
            onFind: _focusNode.requestFocus,
            onBack: () => Navigator.of(context).maybePop(),
            child: page,
          )
        : page;
  }

  Widget _buildModeToolbar(
    BuildContext context,
    List<InstalledSourceEntry> sources,
  ) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final padding = ResponsiveBreakpoints.pagePaddingForWidth(
      MediaQuery.sizeOf(context).width,
    );

    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: EdgeInsets.fromLTRB(padding, 8, padding, 10),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.netflixSurface : null,
        border: Border(bottom: BorderSide(color: colors.cardBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _ModeCapsule(
                    label: '全源聚合',
                    icon: Icons.hub_outlined,
                    selected: _mode == _SearchMode.aggregate,
                    onTap: () => _switchMode(_SearchMode.aggregate),
                  ),
                  const SizedBox(width: 8),
                  _ModeCapsule(
                    label: '当前源搜索',
                    icon: Icons.filter_center_focus_rounded,
                    selected: _mode == _SearchMode.single,
                    onTap: () => _switchMode(_SearchMode.single),
                  ),
                  const SizedBox(width: 10),
                  if (_mode == _SearchMode.aggregate)
                    ActionChip(
                      avatar: Icon(
                        _showSourcePickerPanel
                            ? Icons.expand_less_rounded
                            : Icons.tune_rounded,
                        size: 16,
                      ),
                      label: Text(
                        '聚合源 ${_selectedAggregateIds.length}/${sources.length}',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      onPressed: () {
                        setState(
                          () =>
                              _showSourcePickerPanel = !_showSourcePickerPanel,
                        );
                      },
                    )
                  else
                    ActionChip(
                      avatar: Icon(
                        Icons.extension_outlined,
                        size: 16,
                        color: theme.colorScheme.primary,
                      ),
                      label: Text(
                        sources
                                .where(
                                  (e) =>
                                      e.manifest.id == _selectedSingleSourceId,
                                )
                                .firstOrNull
                                ?.manifest
                                .name ??
                            '选择源',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      onPressed: () {
                        setState(
                          () =>
                              _showSourcePickerPanel = !_showSourcePickerPanel,
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
          if (_mode == _SearchMode.aggregate && _activeKeyword.isNotEmpty)
            IconButton(
              tooltip: _groupAggregateBySource ? '切换为混排视图' : '按源分组展示',
              onPressed: () {
                setState(
                  () => _groupAggregateBySource = !_groupAggregateBySource,
                );
              },
              icon: Icon(
                _groupAggregateBySource
                    ? Icons.view_module_rounded
                    : Icons.view_agenda_outlined,
                size: 20,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSourceScopePanel(
    BuildContext context,
    List<InstalledSourceEntry> sources,
  ) {
    final colors = context.appColors;
    final padding = ResponsiveBreakpoints.pagePaddingForWidth(
      MediaQuery.sizeOf(context).width,
    );

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(padding, 10, padding, 12),
      decoration: BoxDecoration(
        color: colors.mutedSurface,
        border: Border(bottom: BorderSide(color: colors.cardBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _mode == _SearchMode.aggregate
                    ? '勾选参与并发聚合的视频源'
                    : '选择当前搜索目标源',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colors.subtleText,
                ),
              ),
              const Spacer(),
              if (_mode == _SearchMode.aggregate)
                TextButton(
                  onPressed: () {
                    setState(() {
                      if (_selectedAggregateIds.length == sources.length) {
                        _selectedAggregateIds.clear();
                      } else {
                        _selectedAggregateIds.addAll(
                          sources.map((e) => e.manifest.id),
                        );
                      }
                    });
                  },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(
                    _selectedAggregateIds.length == sources.length
                        ? '清空勾选'
                        : '全选',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in sources)
                if (_mode == _SearchMode.aggregate)
                  FilterChip(
                    label: Text(entry.manifest.name),
                    selected: _selectedAggregateIds.contains(entry.manifest.id),
                    onSelected: (checked) {
                      setState(() {
                        if (checked) {
                          _selectedAggregateIds.add(entry.manifest.id);
                        } else {
                          _selectedAggregateIds.remove(entry.manifest.id);
                        }
                      });
                    },
                  )
                else
                  ChoiceChip(
                    label: Text(entry.manifest.name),
                    selected: _selectedSingleSourceId == entry.manifest.id,
                    onSelected: (_) {
                      setState(() {
                        _selectedSingleSourceId = entry.manifest.id;
                        _showSourcePickerPanel = false;
                      });
                      if (_activeKeyword.isNotEmpty) {
                        _startSingleSearch(sources, _activeKeyword);
                      }
                    },
                  ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSearchHistoryView(BuildContext context) {
    final historyAsync = ref.watch(searchHistoriesProvider);
    final padding = ResponsiveBreakpoints.pagePaddingForWidth(
      MediaQuery.sizeOf(context).width,
    );

    return historyAsync.when(
      loading: () => const AppLoadingView(compact: true, message: '读取搜索历史...'),
      error: (err, _) => AppErrorView(error: err, title: '读取搜索历史失败'),
      data: (histories) {
        if (histories.isEmpty) {
          return AppEmptyView(
            icon: Icons.travel_explore_rounded,
            title: '输入片名开始全网聚合检索',
            subtitle: _mode == _SearchMode.aggregate
                ? '支持同时向多个已启用的视频源并发搜索，实时呈现命中数量与响应耗时。'
                : '当前处于单源精准搜索模式，可随时切换为全源并发聚合搜索。',
          );
        }

        return NetflixCenteredBody(
          maxWidth: 1120,
          child: ListView(
            padding: EdgeInsets.fromLTRB(padding, 20, padding, 28),
            children: [
              NetflixSectionTitle(
                title: '搜索历史',
                subtitle: '点击快速检索 · 长按单条或点右侧关闭可移除',
                trailing: TextButton.icon(
                  onPressed: () async {
                    await ref.read(appDatabaseProvider).clearSearchHistories();
                  },
                  icon: const Icon(Icons.delete_sweep_outlined, size: 17),
                  label: const Text('清空全部'),
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final row in histories)
                    GestureDetector(
                      onLongPress: () => ref
                          .read(appDatabaseProvider)
                          .deleteSearchKeyword(row.keyword),
                      child: InputChip(
                        label: Text(row.keyword),
                        avatar: const Icon(Icons.history_rounded, size: 16),
                        onPressed: () {
                          _keywordController.text = row.keyword;
                          _executeSearch(row.keyword);
                        },
                        onDeleted: () => ref
                            .read(appDatabaseProvider)
                            .deleteSearchKeyword(row.keyword),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAggregateResultsView(BuildContext context) {
    final desktopResults = ref.watch(windowsSeriesProvider);
    if (_aggregateSlots.isEmpty) {
      return AppEmptyView(
        icon: Icons.checklist_rounded,
        title: '请先选择至少一个参与聚合的视频源',
        subtitle: '点击上方「聚合源」按钮勾选需要同时检索的视频源。',
        actionLabel: '选择视频源',
        onAction: () => setState(() => _showSourcePickerPanel = true),
      );
    }

    final slots = _aggregateSlots.values.toList(growable: false);
    final totalHits = slots.fold<int>(0, (sum, s) => sum + s.items.length);
    final anyPending = slots.any((s) => s.isPending);

    final filteredSlots = _filterAggregateSourceId == null
        ? slots
        : slots
              .where((s) => s.source.id == _filterAggregateSourceId)
              .toList(growable: false);

    final combinedItems = <MediaItem>[];
    final sourceLabels = <String, String>{};
    final sourceLookup = <String, SourceManifest>{};
    for (final slot in filteredSlots) {
      sourceLabels[slot.source.id] = slot.source.name;
      sourceLookup[slot.source.id] = slot.source;
      for (final item in slot.items) {
        // 确保每条卡片在混排中保留精准来源 ID
        if (item.sourceId.isEmpty) {
          combinedItems.add(
            MediaItem(
              id: item.id,
              sourceId: slot.source.id,
              title: item.title,
              subtitle: item.subtitle,
              summary: item.summary,
              cover: item.cover,
              aspectRatio: item.aspectRatio,
              badge: item.badge,
              score: item.score,
              durationSec: item.durationSec,
              durationText: item.durationText,
              likeCount: item.likeCount,
              updatedAt: item.updatedAt,
              tags: item.tags,
              creatorId: item.creatorId,
              creatorName: item.creatorName,
              creatorAvatar: item.creatorAvatar,
              hasCreatorPage: item.hasCreatorPage,
              playStream: item.playStream,
              detailTarget: item.detailTarget,
              nextTarget: item.nextTarget,
              canDownload: item.canDownload,
              isShortVideo: item.isShortVideo,
              extra: item.extra,
            ),
          );
        } else {
          combinedItems.add(item);
        }
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final padding = ResponsiveBreakpoints.pagePaddingForWidth(width);

        return CustomScrollView(
          key: desktopResults ? const PageStorageKey('series-aggregate-results') : null,
          slivers: [
            SliverToBoxAdapter(
              child: _AggregateStatusStrip(
                slots: slots,
                totalHits: totalHits,
                selectedSourceId: _filterAggregateSourceId,
                horizontalPadding: padding,
                onSelectSource: (id) {
                  setState(() {
                    _filterAggregateSourceId =
                        _filterAggregateSourceId == id ? null : id;
                  });
                },
              ),
            ),
            if (combinedItems.isEmpty && anyPending && !_aggregateFinished)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: AppLoadingView(message: '正在并发检索各视频源...'),
              )
            else if (combinedItems.isEmpty && _aggregateFinished)
              SliverFillRemaining(
                hasScrollBody: false,
                child: AppEmptyView(
                  icon: Icons.search_off_rounded,
                  title: '未找到「$_activeKeyword」相关结果',
                  subtitle: '可以尝试更换关键词、精简字词，或检查更多视频源。',
                  actionLabel: '重新搜索',
                  onAction: () => _executeSearch(_activeKeyword),
                ),
              )
            else if (_groupAggregateBySource) ...[
              for (final slot in filteredSlots)
                if (slot.items.isNotEmpty || slot.error != null) ...[
                  if (slot.error != null && slot.items.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(padding, 10, padding, 4),
                        child: _SourceErrorBanner(
                          sourceName: slot.source.name,
                          error: slot.error!,
                        ),
                      ),
                    )
                  else
                    ...buildSectionSlivers(
                      context: context,
                      source: slot.source,
                      section: ContentSection(
                        id: 'agg_${slot.source.id}',
                        title:
                            '${slot.source.name}（${slot.items.length} 条 · ${slot.elapsedMs}ms）',
                        layoutHint: LayoutHint.posterGrid,
                        items: slot.items,
                      ),
                      availableWidth: width,
                      openWindowsSeriesDetails: desktopResults,
                    ),
                ],
            ] else ...[
              ...buildSectionSlivers(
                context: context,
                source: filteredSlots.first.source,
                section: ContentSection(
                  id: 'agg_mixed',
                  layoutHint: LayoutHint.posterGrid,
                  items: combinedItems,
                ),
                availableWidth: width,
                openWindowsSeriesDetails: desktopResults,
                sourceLabels: sourceLabels,
                sourceLookup: sourceLookup,
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 28)),
          ],
        );
      },
    );
  }

  Widget _buildSingleResultsView(
    BuildContext context,
    List<InstalledSourceEntry> sources,
  ) {
    final desktopResults = ref.watch(windowsSeriesProvider);
    final source = sources
        .where((e) => e.manifest.id == _selectedSingleSourceId)
        .firstOrNull
        ?.manifest;
    if (source == null) {
      return const AppEmptyView(
        title: '请先选择目标视频源',
        icon: Icons.extension_outlined,
      );
    }

    if (_singleLoading) {
      return AppLoadingView(message: '正在「${source.name}」中搜索...');
    }

    if (_singleError != null) {
      return AppErrorView(
        error: _singleError!,
        title: '「${source.name}」搜索失败',
        onRetry: () => _startSingleSearch(sources, _activeKeyword),
      );
    }

    if (_singleItems.isEmpty) {
      return AppEmptyView(
        icon: Icons.search_off_rounded,
        title: '「${source.name}」未命中结果',
        subtitle: '可尝试一键切换「全源聚合」查找其他视频源片库。',
        actionLabel: '切换为全源聚合搜索',
        onAction: () => _switchMode(_SearchMode.aggregate),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return RefreshIndicator(
          onRefresh: () => _startSingleSearch(sources, _activeKeyword),
          child: CustomScrollView(
            key: desktopResults ? const PageStorageKey('series-single-results') : null,
            controller: _singleScrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              ...buildSectionSlivers(
                context: context,
                source: source,
                section: ContentSection(
                  id: 'single_search',
                  title: '${source.name} · 共找到 ${_singleItems.length}+ 条',
                  layoutHint: LayoutHint.posterGrid,
                  items: _singleItems,
                ),
                availableWidth: width,
                openWindowsSeriesDetails: desktopResults,
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 22),
                  child: Center(
                    child: _singleLoadingMore
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.4),
                          )
                        : _singleHasMore
                        ? TextButton(
                            onPressed: _loadSingleMore,
                            child: const Text('加载更多结果'),
                          )
                        : Text(
                            '已显示全部搜索结果',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: context.appColors.subtleText,
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SearchInputBar extends StatelessWidget {
  const _SearchInputBar({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onClear,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: '搜索片名、演员、创作者或关键词...',
          prefixIcon: const Icon(Icons.search_rounded, size: 19),
          suffixIcon: controller.text.isNotEmpty
              ? IconButton(
                  tooltip: '清除搜索词',
                  onPressed: onClear,
                  icon: const Icon(Icons.close_rounded, size: 18),
                )
              : null,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    );
  }
}

class _ModeCapsule extends StatelessWidget {
  const _ModeCapsule({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;
    final radius = isDark ? 6.0 : 999.0;

    return Material(
      color: selected
          ? (isDark ? Colors.white : theme.colorScheme.primary)
          : colors.mutedSurface,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: selected
                  ? (isDark ? Colors.white : theme.colorScheme.primary)
                  : colors.cardBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected
                    ? (isDark ? Colors.black : theme.colorScheme.onPrimary)
                    : colors.subtleText,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? (isDark ? Colors.black : theme.colorScheme.onPrimary)
                      : theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AggregateStatusStrip extends StatelessWidget {
  const _AggregateStatusStrip({
    required this.slots,
    required this.totalHits,
    required this.selectedSourceId,
    required this.horizontalPadding,
    required this.onSelectSource,
  });

  final List<_AggregateSourceSlot> slots;
  final int totalHits;
  final String? selectedSourceId;
  final ValueChanged<String?> onSelectSource;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return SizedBox(
      height: 50,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: 8,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text('全部 ($totalHits)'),
              selected: selectedSourceId == null,
              onSelected: (_) => onSelectSource(null),
            ),
          ),
          for (final slot in slots)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                selected: selectedSourceId == slot.source.id,
                onSelected: (_) => onSelectSource(slot.source.id),
                avatar: slot.isPending
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        slot.error != null
                            ? Icons.error_outline_rounded
                            : Icons.check_circle_rounded,
                        size: 15,
                        color: slot.error != null
                            ? theme.colorScheme.error
                            : colors.success,
                      ),
                label: Text(
                  slot.isPending
                      ? '${slot.source.name}...'
                      : slot.error != null
                      ? '${slot.source.name} (异常)'
                      : '${slot.source.name} (${slot.items.length} · ${slot.elapsedMs}ms)',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SourceErrorBanner extends StatelessWidget {
  const _SourceErrorBanner({
    required this.sourceName,
    required this.error,
  });

  final String sourceName;
  final YspException error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: theme.colorScheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$sourceName：${error.userMessage}',
              style: TextStyle(
                fontSize: 12.5,
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

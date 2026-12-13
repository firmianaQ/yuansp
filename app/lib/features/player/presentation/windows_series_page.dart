import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/windows_series_navigation.dart';
import '../application/windows_series.dart';

const _rangeSize = 50;

/// Windows series details don't instantiate a player or start playback.
class WindowsSeriesPage extends ConsumerStatefulWidget {
  const WindowsSeriesPage({super.key, required this.args});

  final DetailRouteArgs args;

  @override
  ConsumerState<WindowsSeriesPage> createState() => _WindowsSeriesPageState();
}

class _WindowsSeriesPageState extends ConsumerState<WindowsSeriesPage> {
  VideoDetail? _detail;
  WatchHistory? _history;
  String? _error;
  int _routeIndex = 0;
  int? _selectedEpisode;
  // Browsing a range must not change the resume target or start playback.
  int _range = 0;
  bool _opening = false;
  final _detailsFocus = FocusNode(debugLabel: 'Windows series details');
  final _playFocus = FocusNode(debugLabel: 'Windows series play button');
  final _episodeFocus = List.generate(
    _rangeSize,
    (i) => FocusNode(debugLabel: 'Windows series cell $i'),
  );

  FocusNode _focusForEpisode(int index) => _episodeFocus[index % _rangeSize];

  void _locate(int? index, {bool focus = false}) {
    _range = (index ?? 0) ~/ _rangeSize;
    if (index == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _range != index ~/ _rangeSize) return;
      final node = _focusForEpisode(index);
      final target = node.context;
      if (target == null) return;
      Scrollable.ensureVisible(target, alignment: .5);
      if (focus && node.canRequestFocus) node.requestFocus();
    });
  }

  @override
  void dispose() {
    _detailsFocus.dispose();
    _playFocus.dispose();
    for (final node in _episodeFocus) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<WatchHistory?> _readHistory(VideoDetail detail) async {
    final db = ref.read(appDatabaseProvider);
    final sourceId = widget.args.source.id;
    final originalId = widget.args.item?.id ?? widget.args.target.id;
    final canonical = detail.id.isEmpty ? originalId : detail.id;
    final history = await db.getWatchHistory(sourceId, canonical);
    return history ??
        (canonical == originalId
            ? null
            : await db.getWatchHistory(sourceId, originalId));
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final detail = await ref
          .read(sourceExecutionServiceProvider)
          .loadVideoDetail(widget.args.source, widget.args.target);
      if (!mounted) return;
      final history = await _readHistory(detail);
      if (!mounted) return;
      final routes = windowsSeriesRoutes(detail, widget.args.item);
      final match = matchWindowsSeriesEpisode(
        routes,
        history?.episodeId,
        history?.routeIndex,
      );
      final firstRoute = routes.indexWhere((r) => r.episodes.isNotEmpty);
      setState(() {
        _detail = detail;
        _history = history;
        _routeIndex = match?.routeIndex ?? (firstRoute < 0 ? 0 : firstRoute);
        _selectedEpisode = match?.episodeIndex;
        _locate(_selectedEpisode);
      });
    } catch (_) {
      if (mounted) setState(() => _error = '暂时无法加载剧集详情。');
    }
  }

  Future<void> _play(int episodeIndex, FocusNode returnFocus) async {
    final detail = _detail;
    if (detail == null || _opening) return;
    final routes = windowsSeriesRoutes(detail, widget.args.item);
    if (routes.isEmpty) return;
    final route = routes[_routeIndex];
    if (episodeIndex < 0 || episodeIndex >= route.episodes.length) return;
    final episode = route.episodes[episodeIndex];
    final resume = _history?.episodeId == episode.id;
    setState(() {
      _opening = true;
      _selectedEpisode = episodeIndex;
    });
    try {
      await context.push(
        AppRoutePaths.detail,
        extra: DetailRouteArgs(
          source: widget.args.source,
          target: widget.args.target,
          item: widget.args.item,
          initialEpisodeId: episode.id,
          initialRouteIndex: _routeIndex,
          initialPositionMs: resume ? _history!.positionMs : null,
          windowsSeriesPlayback: true,
          preloadedSeries: detail,
        ),
      );
      if (!mounted) return;
      final history = await _readHistory(detail);
      final lastPlayed = matchWindowsSeriesEpisode(
        routes,
        history?.episodeId,
        history?.routeIndex,
      );
      if (mounted) {
        setState(() {
          _history = history;
          if (lastPlayed != null) {
            _routeIndex = lastPlayed.routeIndex;
            _selectedEpisode = lastPlayed.episodeIndex;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          _locate(_selectedEpisode);
        });
        // The focused episode was temporarily disabled during the push.
        // Reattach focus after it is enabled on the now-active route.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
          final target = returnFocus == _playFocus || _selectedEpisode == null
              ? _playFocus
              : _focusForEpisode(_selectedEpisode!);
          (target.context != null && target.canRequestFocus
                  ? target
                  : _detailsFocus)
              .requestFocus();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final routes = detail == null
        ? const <PlayRoute>[]
        : windowsSeriesRoutes(detail, widget.args.item);
    final episodes = routes.isEmpty
        ? const <EpisodeItem>[]
        : routes[_routeIndex].episodes;
    final matched = matchWindowsSeriesEpisode(
      routes,
      _history?.episodeId,
      _history?.routeIndex,
    );
    final historyMissing =
        (_history?.episodeId.isNotEmpty ?? false) && matched == null;
    final selected =
        _selectedEpisode ??
        (matched?.routeIndex == _routeIndex ? matched?.episodeIndex : null);
    final startIndex =
        selected ?? (historyMissing || episodes.isEmpty ? null : 0);
    final resumeHere =
        startIndex != null &&
        matched?.routeIndex == _routeIndex &&
        matched?.episodeIndex == startIndex;
    final title = detail?.title ?? widget.args.item?.title ?? '剧集详情';

    final theme = Theme.of(context);
    final heading = Row(
      children: [
        Flexible(
          child: Text(
            '选集 · 全部剧集',
            style: theme.textTheme.titleMedium,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 12),
        Text('共 ${episodes.length} 集', style: theme.textTheme.bodySmall),
        if (routes.length > 1) ...[
          const Spacer(),
          SizedBox(
            width: 190,
            child: DropdownButtonFormField<int>(
              key: ValueKey(_routeIndex),
              initialValue: _routeIndex,
              decoration: const InputDecoration(
                labelText: '播放线路',
                isDense: true,
              ),
              items: [
                for (var i = 0; i < routes.length; i++)
                  DropdownMenuItem(
                    value: i,
                    enabled: routes[i].episodes.isNotEmpty,
                    child: Text(
                      routes[i].name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              isExpanded: true,
              onChanged: _opening
                  ? null
                  : (value) {
                      if (value == null || value == _routeIndex) return;
                      setState(() {
                        _routeIndex = value;
                        _selectedEpisode = matched?.routeIndex == value
                            ? matched?.episodeIndex
                            : null;
                        _locate(_selectedEpisode);
                      });
                    },
            ),
          ),
        ],
      ],
    );

    final actions = Row(
      children: [
        Flexible(
          child: FilledButton.icon(
            focusNode: _playFocus,
            autofocus: true,
            onPressed: startIndex == null || _opening
                ? null
                : () => _play(startIndex, _playFocus),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              resumeHere ? '继续观看 · ${episodes[startIndex].title}' : '播放',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (resumeHere) ...[
          const SizedBox(width: 12),
          Tooltip(
            message: '定位到${episodes[startIndex].title}',
            child: TextButton.icon(
              onPressed: _opening
                  ? null
                  : () => setState(() => _locate(startIndex, focus: true)),
              icon: const Icon(Icons.my_location, size: 18),
              label: Text(
                '上次观看 · ${seriesPositionLabel(_history!.positionMs)}',
              ),
            ),
          ),
        ],
      ],
    );

    return WindowsSeriesNavigation(
      fallbackFocusNode: _detailsFocus,
      onFind: () => context.push(AppRoutePaths.search),
      onBack: () => Navigator.of(context).maybePop(),
      child: Scaffold(
        appBar: AppBar(title: const Text('剧集详情')),
        body: _error != null
            ? Center(
                child: TextButton(onPressed: _load, child: Text(_error!)),
              )
            : detail == null
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxHeight < 600;
                  final inset = compact ? 16.0 : 24.0;
                  final height = (constraints.maxHeight * .36).clamp(
                    150.0,
                    250.0,
                  );
                  return Padding(
                    padding: EdgeInsets.fromLTRB(inset, 8, inset, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _header(
                          detail,
                          title,
                          actions,
                          historyMissing,
                          height,
                          inset,
                        ),
                        Divider(height: inset * 1.5),
                        heading,
                        if (episodes.length > _rangeSize)
                          _RangeBar(
                            total: episodes.length,
                            current: _range,
                            onChanged: (range) =>
                                setState(() => _range = range),
                          ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: episodes.isEmpty
                              ? const Center(child: Text('没有可播放的剧集'))
                              : NotificationListener<
                                  SizeChangedLayoutNotification
                                >(
                                  onNotification: (_) {
                                    if (selected != null &&
                                        selected ~/ _rangeSize == _range) {
                                      _locate(selected);
                                    }
                                    return false;
                                  },
                                  child: SizeChangedLayoutNotifier(
                                    child: _episodeGrid(episodes, selected),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _header(
    VideoDetail detail,
    String title,
    Widget actions,
    bool historyMissing,
    double height,
    double gap,
  ) {
    final theme = Theme.of(context);
    final metadata = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '播放来源：${widget.args.source.name}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: context.appColors.subtleText,
          ),
        ),
        if (historyMissing)
          Text(
            '上次观看的剧集已不可用，请手动选择。原进度未改动。',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (detail.summary.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            detail.summary,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
          ),
        ],
      ],
    );
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MediaCoverImage(
            resource: detail.cover ?? widget.args.item?.cover,
            width: height * 2 / 3,
            height: height,
            borderRadius: BorderRadius.circular(12),
          ),
          SizedBox(width: gap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SingleChildScrollView(primary: false, child: metadata),
                ),
                const SizedBox(height: 8),
                actions,
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _episodeGrid(List<EpisodeItem> episodes, int? selected) {
    final start = _range * _rangeSize;
    final end = math.min(start + _rangeSize, episodes.length);
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final extent = MediaQuery.textScalerOf(context).scale(112);
        final columns = math.max(1, (constraints.maxWidth / extent).floor());
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        // Only one bounded group is mounted. Keeping its cells alive lets Tab,
        // arrow traversal and ensureVisible reach even the off-screen rows.
        return SingleChildScrollView(
          key: ValueKey((_routeIndex, _range)),
          primary: false,
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (var i = start; i < end; i++)
                SizedBox(
                  width: width,
                  child: Tooltip(
                    message: episodes[i].title,
                    child: Material(
                      color: selected == i
                          ? colors.primary
                          : context.appColors.mutedSurface,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        key: ValueKey('series-episode-${episodes[i].id}-$i'),
                        focusNode: _focusForEpisode(i),
                        selected: i == selected,
                        selectedColor: colors.onPrimary,
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        title: Text(
                          episodes[i].title,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: _opening
                            ? null
                            : () => _play(i, _focusForEpisode(i)),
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

class _RangeBar extends StatelessWidget {
  const _RangeBar({
    required this.total,
    required this.current,
    required this.onChanged,
  });

  final int total;
  final int current;
  final ValueChanged<int> onChanged;

  String _label(int i) {
    final first = i * _rangeSize + 1;
    final last = math.min(first + _rangeSize - 1, total);
    return first == last ? '$first' : '$first–$last';
  }

  @override
  Widget build(BuildContext context) {
    final count = (total + _rangeSize - 1) ~/ _rangeSize;
    return LayoutBuilder(
      builder: (context, constraints) {
        // A large range count must never push the episode grid off the screen.
        final width = MediaQuery.textScalerOf(context).scale(100);
        if (count * width > constraints.maxWidth) {
          return Row(
            children: [
              IconButton(
                tooltip: '上一段',
                icon: const Icon(Icons.chevron_left),
                onPressed: current == 0 ? null : () => onChanged(current - 1),
              ),
              DropdownButton<int>(
                value: current,
                items: [
                  for (var i = 0; i < count; i++)
                    DropdownMenuItem(value: i, child: Text(_label(i))),
                ],
                onChanged: (value) {
                  if (value != null) onChanged(value);
                },
              ),
              IconButton(
                tooltip: '下一段',
                icon: const Icon(Icons.chevron_right),
                onPressed: current == count - 1
                    ? null
                    : () => onChanged(current + 1),
              ),
            ],
          );
        }
        return Row(
          children: [
            for (var i = 0; i < count; i++)
              SizedBox(
                width: width,
                child: Semantics(
                  selected: current == i,
                  child: TextButton(
                    onPressed: () => onChanged(i),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      backgroundColor: i == current
                          ? context.appColors.mutedSurface
                          : null,
                      textStyle: TextStyle(
                        fontWeight: i == current
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(_label(i)),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

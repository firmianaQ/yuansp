import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../core/database/app_database.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/windows_series_navigation.dart';
import '../application/windows_series.dart';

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
  bool _opening = false;
  final _detailsFocus = FocusNode(debugLabel: 'Windows series details');
  final _playFocus = FocusNode(debugLabel: 'Windows series play button');
  final _episodeFocus = <(int, int), FocusNode>{};

  FocusNode _focusForEpisode(int index) => _episodeFocus.putIfAbsent((
    _routeIndex,
    index,
  ), () => FocusNode(debugLabel: 'Windows series episode $index'));

  @override
  void dispose() {
    _detailsFocus.dispose();
    _playFocus.dispose();
    for (final node in _episodeFocus.values) {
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
          if (lastPlayed?.routeIndex == _routeIndex) {
            _selectedEpisode = lastPlayed?.episodeIndex;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        // The focused episode was temporarily disabled during the push.
        // Reattach focus after it is enabled on the now-active route.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
          final target =
              returnFocus.context != null && returnFocus.canRequestFocus
              ? returnFocus
              : _detailsFocus;
          target.requestFocus();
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

    final selectedSeries = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if ((detail?.cover ?? widget.args.item?.cover) case final cover?)
          MediaCoverImage(
            resource: cover,
            height: 210,
            borderRadius: BorderRadius.circular(12),
          ),
        const SizedBox(height: 16),
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text('播放来源：${widget.args.source.name}'),
        if (detail != null && detail.summary.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(detail.summary),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          focusNode: _playFocus,
          autofocus: true,
          onPressed: startIndex == null || _opening
              ? null
              : () => _play(startIndex, _playFocus),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(
            resumeHere ? '继续观看 · ${episodes[startIndex].title}' : '播放',
          ),
        ),
        if (historyMissing) ...[
          const SizedBox(height: 12),
          const Text('上次观看的剧集已不可用，请手动选择。原进度未改动。'),
        ],
      ],
    );

    final episodeList = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('选集 · 全部剧集', style: Theme.of(context).textTheme.titleLarge),
        if (routes.length > 1) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<int>(
            initialValue: _routeIndex,
            decoration: const InputDecoration(labelText: '播放线路'),
            items: [
              for (var i = 0; i < routes.length; i++)
                DropdownMenuItem(
                  value: i,
                  enabled: routes[i].episodes.isNotEmpty,
                  child: Text(routes[i].name, overflow: TextOverflow.ellipsis),
                ),
            ],
            isExpanded: true,
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _routeIndex = value;
                _selectedEpisode = null;
              });
            },
          ),
        ],
        if (episodes.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('没有可播放的剧集'),
          ),
        for (var i = 0; i < episodes.length; i++)
          ListTile(
            key: ValueKey('series-episode-${episodes[i].id}-$i'),
            focusNode: _focusForEpisode(i),
            selected: i == selected,
            leading: Icon(
              i == selected ? Icons.play_circle : Icons.play_circle_outline,
            ),
            title: Text(episodes[i].title),
            subtitle:
                matched?.routeIndex == _routeIndex && matched?.episodeIndex == i
                ? Text('上次观看 · ${seriesPositionLabel(_history!.positionMs)}')
                : null,
            onTap: _opening ? null : () => _play(i, _focusForEpisode(i)),
          ),
      ],
    );

    return WindowsSeriesNavigation(
      fallbackFocusNode: _detailsFocus,
      onFind: () => context.push(AppRoutePaths.search),
      onBack: () => Navigator.of(context).maybePop(),
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: _error != null
            ? Center(
                child: TextButton(onPressed: _load, child: Text(_error!)),
              )
            : detail == null
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  return ListView(
                    key: const PageStorageKey('windows-series-details'),
                    padding: const EdgeInsets.all(24),
                    children: [
                      if (constraints.maxWidth >= 1050)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 2, child: selectedSeries),
                            const SizedBox(width: 28),
                            Expanded(flex: 3, child: episodeList),
                          ],
                        )
                      else ...[
                        selectedSeries,
                        const SizedBox(height: 24),
                        episodeList,
                      ],
                    ],
                  );
                },
              ),
      ),
    );
  }
}

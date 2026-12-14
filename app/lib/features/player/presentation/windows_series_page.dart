import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:drift/drift.dart' as drift;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/series_design_system.dart';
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

  String get _canonicalVideoId {
    final detailId = _detail?.id ?? '';
    if (detailId.isNotEmpty) return detailId;
    return widget.args.item?.id ?? widget.args.target.id;
  }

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

  Future<void> _toggleFavorite() async {
    final db = ref.read(appDatabaseProvider);
    final sourceId = widget.args.source.id;
    final videoId = _canonicalVideoId;
    final detail = _detail;
    final title = detail?.title ?? widget.args.item?.title ?? '剧集详情';
    final cover = detail?.cover ?? widget.args.item?.cover;
    final itemPayload =
        widget.args.item ??
        MediaItem(
          id: videoId,
          sourceId: sourceId,
          title: title,
          cover: cover,
          score: detail?.score,
          subtitle: detail?.remarks,
          detailTarget: widget.args.target,
        );
    await db.toggleFavorite(
      FavoritesCompanion(
        id: drift.Value('$sourceId::$videoId'),
        sourceId: drift.Value(sourceId),
        videoId: drift.Value(videoId),
        title: drift.Value(title),
        coverUrl: drift.Value(MediaCoverImage.encodeResource(cover)),
        subtitle: drift.Value(detail?.remarks ?? widget.args.item?.subtitle),
        score: drift.Value(detail?.score ?? widget.args.item?.score),
        isShortVideo: const drift.Value(false),
        pinned: const drift.Value(false),
        extraJson: drift.Value(jsonEncode(itemPayload.toJson())),
        createdAt: drift.Value(DateTime.now()),
      ),
    );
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
    final appColors = context.appColors;
    final db = ref.read(appDatabaseProvider);

    final heading = Row(
      children: [
        Flexible(
          child: Text(
            '选集 · 全部剧集',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 10),
        AppMetaPill(label: '共 ${episodes.length} 集'),
        if (routes.length > 1) ...[
          const Spacer(),
          Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: appColors.mutedSurface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: appColors.cardBorder, width: 0.9),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                key: ValueKey(_routeIndex),
                value: _routeIndex,
                isDense: true,
                borderRadius: BorderRadius.circular(14),
                icon: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: appColors.subtleText,
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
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
            icon: const Icon(Icons.play_arrow_rounded, size: 20),
            label: Text(
              resumeHere ? '继续观看 · ${episodes[startIndex].title}' : '播放',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (resumeHere) ...[
          const SizedBox(width: 10),
          Tooltip(
            message: '定位到${episodes[startIndex].title}',
            child: OutlinedButton.icon(
              onPressed: _opening
                  ? null
                  : () => setState(() => _locate(startIndex, focus: true)),
              icon: const Icon(Icons.my_location_rounded, size: 16),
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
        appBar: AppBar(
          toolbarHeight: 50,
          title: Text(
            '剧集详情',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          actions: [
            if (detail != null)
              StreamBuilder<bool>(
                stream: db.watchIsFavorite(
                  widget.args.source.id,
                  _canonicalVideoId,
                ),
                initialData: false,
                builder: (context, snap) {
                  final isFav = snap.data ?? false;
                  return Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: OutlinedButton.icon(
                      onPressed: _toggleFavorite,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        minimumSize: const Size(0, 34),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      icon: Icon(
                        isFav
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 16,
                        color: isFav ? appColors.accentRed : null,
                      ),
                      label: Text(
                        isFav ? '已追剧' : '追剧收藏',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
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
                    156.0,
                    248.0,
                  );
                  return Padding(
                    padding: EdgeInsets.fromLTRB(inset, 4, inset, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _header(
                          detail,
                          title,
                          actions,
                          historyMissing,
                          episodes.length,
                          height,
                          compact,
                        ),
                        SizedBox(height: compact ? 12 : 16),
                        Expanded(
                          child: AppSurfaceCard(
                            padding: EdgeInsets.fromLTRB(
                              compact ? 14 : 18,
                              compact ? 12 : 14,
                              compact ? 14 : 18,
                              compact ? 10 : 14,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                heading,
                                if (episodes.length > _rangeSize) ...[
                                  const SizedBox(height: 10),
                                  SeriesRangeBar(
                                    total: episodes.length,
                                    current: _range,
                                    onChanged: (range) =>
                                        setState(() => _range = range),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                Expanded(
                                  child: episodes.isEmpty
                                      ? const Center(child: Text('没有可播放的剧集'))
                                      : NotificationListener<
                                          SizeChangedLayoutNotification
                                        >(
                                          onNotification: (_) {
                                            if (selected != null &&
                                                selected ~/ _rangeSize ==
                                                    _range) {
                                              _locate(selected);
                                            }
                                            return false;
                                          },
                                          child: SizeChangedLayoutNotifier(
                                            child: _episodeGrid(
                                              episodes,
                                              selected,
                                            ),
                                          ),
                                        ),
                                ),
                              ],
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
    int episodeCount,
    double height,
    bool compact,
  ) {
    final theme = Theme.of(context);
    final appColors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;
    final cardBg =
        theme.cardTheme.color ?? theme.colorScheme.surfaceContainerLowest;
    final cover = detail.cover ?? widget.args.item?.cover;
    final pad = compact ? 14.0 : 18.0;
    final posterHeight = (height - pad * 2).clamp(112.0, 212.0);
    final posterWidth = posterHeight * 2 / 3;

    final badges = <String>[
      if (detail.year != null && detail.year!.trim().isNotEmpty)
        detail.year!.trim(),
      if (detail.region != null && detail.region!.trim().isNotEmpty)
        detail.region!.trim(),
      if (detail.remarks != null && detail.remarks!.trim().isNotEmpty)
        detail.remarks!.trim(),
    ];

    final metadata = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style:
              (compact
                      ? theme.textTheme.titleLarge
                      : theme.textTheme.headlineSmall)
                  ?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    height: 1.2,
                  ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppMetaPill(label: '播放来源：${widget.args.source.name}'),
            if (detail.score != null && detail.score!.trim().isNotEmpty)
              AppMetaPill(
                label: '★ ${detail.score!.trim()}',
                highlight: true,
              ),
            for (final badge in badges) AppMetaPill(label: badge),
            if (episodeCount > 0 &&
                !badges.any((b) => b.contains('$episodeCount')))
              AppMetaPill(label: '全 $episodeCount 集'),
          ],
        ),
        if (historyMissing) ...[
          const SizedBox(height: 8),
          Text(
            '上次观看的剧集已不可用，请手动选择。原进度未改动。',
            style: TextStyle(
              color: theme.colorScheme.error,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (detail.summary.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Text(
              detail.summary.trim(),
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.55,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.78),
              ),
            ),
          ),
        ],
      ],
    );

    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: appColors.cardBorder, width: 0.9),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Netflix-inspired ambient backdrop tint from the poster artwork.
              if (cover != null && cover.url.isNotEmpty)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: isDark ? 0.22 : 0.10,
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 38, sigmaY: 38),
                        child: MediaCoverImage(
                          resource: cover,
                          fit: BoxFit.cover,
                          borderRadius: BorderRadius.zero,
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          cardBg.withValues(alpha: isDark ? 0.72 : 0.88),
                          cardBg.withValues(alpha: isDark ? 0.56 : 0.76),
                          cardBg.withValues(alpha: isDark ? 0.42 : 0.62),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(pad),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.45 : 0.16,
                              ),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: MediaCoverImage(
                          resource: cover,
                          width: posterWidth,
                          height: posterHeight,
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    SizedBox(width: compact ? 16 : 22),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              primary: false,
                              child: metadata,
                            ),
                          ),
                          const SizedBox(height: 10),
                          actions,
                        ],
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

  Widget _episodeGrid(List<EpisodeItem> episodes, int? selected) {
    final start = _range * _rangeSize;
    final end = math.min(start + _rangeSize, episodes.length);
    final colors = Theme.of(context).colorScheme;
    final appColors = context.appColors;
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final extent = MediaQuery.textScalerOf(context).scale(128);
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
                          : appColors.mutedSurface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: selected == i
                              ? colors.primary
                              : appColors.cardBorder,
                          width: selected == i ? 1.1 : 0.85,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        key: ValueKey('series-episode-${episodes[i].id}-$i'),
                        focusNode: _focusForEpisode(i),
                        selected: i == selected,
                        selectedColor: colors.onPrimary,
                        dense: true,
                        visualDensity: const VisualDensity(vertical: -2),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                        ),
                        title: Text(
                          episodes[i].title,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: i == selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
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

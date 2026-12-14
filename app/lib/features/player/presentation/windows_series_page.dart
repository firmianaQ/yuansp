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
/// Styled as a full-bleed Netflix Obsidian Cinema detail view.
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
    final db = ref.read(appDatabaseProvider);

    final heading = Row(
      children: [
        const Flexible(
          child: Text(
            '选集 · 全部剧集',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 10),
        Text(
          '共 ${episodes.length} 集',
          style: const TextStyle(
            color: Color(0xFFA3A3A3),
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (routes.length > 1) ...[
          const Spacer(),
          Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF262626),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0x28FFFFFF), width: 0.9),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                key: ValueKey(_routeIndex),
                value: _routeIndex,
                dropdownColor: const Color(0xFF222222),
                isDense: true,
                borderRadius: BorderRadius.circular(8),
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: Colors.white70,
                ),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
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
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            onPressed: startIndex == null || _opening
                ? null
                : () => _play(startIndex, _playFocus),
            icon: const Icon(Icons.play_arrow_rounded, size: 22),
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
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.12),
                foregroundColor: Colors.white,
                side: const BorderSide(color: Color(0x44FFFFFF)),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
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

    return Theme(
      data: AppTheme.dark(),
      child: WindowsSeriesNavigation(
        fallbackFocusNode: _detailsFocus,
        onFind: () => context.push(AppRoutePaths.search),
        onBack: () => Navigator.of(context).maybePop(),
        child: Scaffold(
          backgroundColor: AppTheme.netflixSurface,
          body: _error != null
              ? Stack(
                  children: [
                    Center(
                      child: TextButton(onPressed: _load, child: Text(_error!)),
                    ),
                    const Positioned(
                      left: 16,
                      top: 14,
                      child: _FloatingBackButton(),
                    ),
                  ],
                )
              : detail == null
              ? const Stack(
                  children: [
                    Center(child: CircularProgressIndicator(color: AppTheme.netflixRed)),
                    Positioned(left: 16, top: 14, child: _FloatingBackButton()),
                  ],
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxHeight < 600;
                    final inset = compact ? 18.0 : 28.0;
                    final heroHeight = (constraints.maxHeight * (compact ? 0.42 : 0.40))
                        .clamp(192.0, 310.0);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _netflixHero(
                          detail: detail,
                          title: title,
                          actions: actions,
                          historyMissing: historyMissing,
                          episodeCount: episodes.length,
                          height: heroHeight,
                          compact: compact,
                          inset: inset,
                          db: db,
                        ),
                        Expanded(
                          child: Container(
                            color: AppTheme.netflixSurface,
                            padding: EdgeInsets.fromLTRB(
                              inset,
                              compact ? 8 : 14,
                              inset,
                              14,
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
                                const SizedBox(height: 12),
                                Expanded(
                                  child: episodes.isEmpty
                                      ? const Center(
                                          child: Text(
                                            '没有可播放的剧集',
                                            style: TextStyle(color: Colors.white60),
                                          ),
                                        )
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
                    );
                  },
                ),
        ),
      ),
    );
  }

  Widget _netflixHero({
    required VideoDetail detail,
    required String title,
    required Widget actions,
    required bool historyMissing,
    required int episodeCount,
    required double height,
    required bool compact,
    required double inset,
    required AppDatabase db,
  }) {
    final cover = detail.cover ?? widget.args.item?.cover;
    final hasSummary = detail.summary.trim().isNotEmpty;

    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, box) {
          final showSidePoster = box.maxWidth >= 740 && cover != null;
          final posterH = (height - (compact ? 68 : 78)).clamp(108.0, 206.0);
          final posterW = posterH * 2 / 3;

          return Stack(
            fit: StackFit.expand,
            children: [
              // Full-bleed blurred cinema backdrop
              if (cover != null && cover.url.isNotEmpty)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                      child: Opacity(
                        opacity: 0.56,
                        child: MediaCoverImage(
                          resource: cover,
                          fit: BoxFit.cover,
                          borderRadius: BorderRadius.zero,
                        ),
                      ),
                    ),
                  ),
                ),
              // Netflix left + bottom vignette melting seamlessly into #181818
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          Color(0xEE141414),
                          Color(0xB8141414),
                          Color(0x44141414),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          AppTheme.netflixSurface,
                          Color(0x70181818),
                          Color(0x28000000),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Top-left floating circular BackButton + top-right Favorite button
              // (Placed before body in widget tree so Tab from _playFocus still
              // traverses directly into SeriesRangeBar.)
              Positioned(
                left: inset,
                top: compact ? 10 : 14,
                child: const _FloatingBackButton(),
              ),
              Positioned(
                right: inset,
                top: compact ? 10 : 14,
                child: StreamBuilder<bool>(
                  stream: db.watchIsFavorite(
                    widget.args.source.id,
                    _canonicalVideoId,
                  ),
                  initialData: false,
                  builder: (context, snap) {
                    final isFav = snap.data ?? false;
                    return Tooltip(
                      message: isFav ? '取消追剧收藏' : '加入我的追剧',
                      child: InkWell(
                        onTap: _toggleFavorite,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.56),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: isFav
                                  ? AppTheme.netflixRed
                                  : const Color(0x44FFFFFF),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isFav
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 17,
                                color: isFav
                                    ? AppTheme.netflixRed
                                    : Colors.white,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isFav ? '已追剧' : '追剧收藏',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              // Right spotlight poster
              if (showSidePoster)
                Positioned(
                  right: inset,
                  bottom: compact ? 12 : 16,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0xCC000000),
                          blurRadius: 28,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: MediaCoverImage(
                      resource: cover,
                      width: posterW,
                      height: posterH,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              // Left editorial block
              Positioned(
                left: inset,
                right: showSidePoster ? inset + posterW + 24 : inset,
                top: compact ? 52 : 60,
                bottom: compact ? 10 : 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Metadata line
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (detail.score != null &&
                            detail.score!.trim().isNotEmpty)
                          Text(
                            '★ ${detail.score!.trim()}',
                            style: const TextStyle(
                              color: Color(0xFF46D369),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white38),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: const Text(
                            'HD',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          '播放来源：${widget.args.source.name}',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (episodeCount > 0)
                          Text(
                            '· 全 $episodeCount 集',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 21 : 27,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.4,
                        height: 1.15,
                      ),
                    ),
                    if (historyMissing)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          '上次观看的剧集已不可用，请手动选择。原进度未改动。',
                          style: TextStyle(
                            color: Color(0xFFF87171),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (hasSummary)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 680),
                            child: SingleChildScrollView(
                              primary: false,
                              child: Text(
                                detail.summary.trim(),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    const SizedBox(height: 10),
                    actions,
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _episodeGrid(List<EpisodeItem> episodes, int? selected) {
    final start = _range * _rangeSize;
    final end = math.min(start + _rangeSize, episodes.length);
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final extent = MediaQuery.textScalerOf(context).scale(132);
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
                          ? const Color(0xFF333333)
                          : const Color(0xFF242424),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(
                          color: selected == i
                              ? Colors.white.withValues(alpha: 0.72)
                              : const Color(0x14FFFFFF),
                          width: selected == i ? 1.2 : 0.85,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          ListTile(
                            key: ValueKey('series-episode-${episodes[i].id}-$i'),
                            focusNode: _focusForEpisode(i),
                            selected: i == selected,
                            selectedColor: Colors.white,
                            textColor: Colors.white70,
                            hoverColor: Colors.white.withValues(alpha: 0.08),
                            dense: true,
                            visualDensity: const VisualDensity(vertical: -1),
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
                                color: i == selected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.86),
                                fontWeight: i == selected
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                              ),
                            ),
                            onTap: _opening
                                ? null
                                : () => _play(i, _focusForEpisode(i)),
                          ),
                          if (i == selected)
                            const Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: SizedBox(
                                height: 3,
                                child: ColoredBox(color: AppTheme.netflixRed),
                              ),
                            ),
                        ],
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

class _FloatingBackButton extends StatelessWidget {
  const _FloatingBackButton();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.56),
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      alignment: Alignment.center,
      child: BackButton(
        color: Colors.white,
        style: IconButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size(40, 40),
          fixedSize: const Size(40, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

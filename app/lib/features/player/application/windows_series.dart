import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../core/database/app_database.dart';

/// Interaction mode, not a layout breakpoint. Tests can override it on Linux.
final windowsSeriesProvider = Provider<bool>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
);

PageTarget? windowsSeriesTarget(MediaItem item) =>
    item.isShortVideo || item.nextTarget != null ? null : item.detailTarget;

/// Older versions stored some long series through the short-feed route.
/// The saved card's own marker is authoritative when available.
MediaItem? windowsSeriesHistoryItem(WatchHistory history) {
  if (history.sourceId == 'local.device') return null;
  try {
    final raw = jsonDecode(history.extraJson);
    if (raw is Map<String, dynamic> &&
        (raw.containsKey('detailTarget') || raw.containsKey('isShortVideo'))) {
      final item = MediaItem.fromJson(raw, fallbackSourceId: history.sourceId);
      if (item.sourceId != history.sourceId ||
          item.isShortVideo ||
          item.nextTarget != null) {
        return null;
      }
      if (item.detailTarget != null) return item;
    }
  } catch (_) {
    // Fall back to data from the established long-video player only.
  }
  if (history.isShortVideo) return null;
  return MediaItem(
    id: history.videoId,
    sourceId: history.sourceId,
    title: history.title,
    detailTarget: PageTarget(
      type: 'detail',
      id: history.videoId,
      title: history.title,
    ),
  );
}

/// Resume by episode identity, not a changed route index or a display label.
/// If an index is stale, only an unambiguous cross-route match is safe.
({int routeIndex, int episodeIndex})? matchWindowsSeriesEpisode(
  List<PlayRoute> routes,
  String? episodeId,
  int? preferredRoute,
) {
  if (episodeId == null || episodeId.isEmpty) return null;
  final matches = <({int routeIndex, int episodeIndex})>[
    for (var route = 0; route < routes.length; route++)
      for (var episode = 0; episode < routes[route].episodes.length; episode++)
        if (routes[route].episodes[episode].id == episodeId)
          (routeIndex: route, episodeIndex: episode),
  ];
  final preferred = matches.where(
    (match) => match.routeIndex == preferredRoute,
  );
  if (preferred.length == 1) return preferred.single;
  return matches.length == 1 ? matches.single : null;
}

List<PlayRoute> windowsSeriesRoutes(VideoDetail detail, MediaItem? item) {
  final stream = item?.playStream;
  if (detail.routes.isNotEmpty || stream == null) return detail.routes;
  return [
    PlayRoute(
      id: 'default',
      name: '默认线路',
      episodes: [
        EpisodeItem(
          id: detail.id.isNotEmpty ? detail.id : item!.id,
          title: '正片',
          stream: stream,
        ),
      ],
    ),
  ];
}

String seriesPositionLabel(int milliseconds) {
  final seconds = (milliseconds ~/ 1000).clamp(0, 1 << 31);
  final minutes = (seconds ~/ 60).toString();
  return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
}

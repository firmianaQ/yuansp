import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:path/path.dart' as p;
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

import '../database/app_database.dart';
import 'lan_web_console_html.dart';

/// 局域网 Web 控制台与 JSON API 处理器（挂载在本地媒体代理端口上）。
///
/// 同局域网内的手机（含 iPhone Safari 添加到主屏幕）、平板、电视或电脑浏览器
/// 可直接访问 `http://<本机局域网IP>:<port>/` 完成选源、分类浏览、全源搜索、
/// 完整选集、透明解密播放以及观看记录双向同步。
class LanWebConsoleHandler {
  LanWebConsoleHandler({
    required this.database,
    required this.executionService,
    required this.proxyServer,
  });

  final AppDatabase database;
  final SourceExecutionService executionService;
  final LocalMediaProxyServer proxyServer;

  /// 处理传入 HTTP 请求；若路径属于 Web 控制台或 `/api/*` 则响应并返回 true。
  Future<bool> handleRequest(HttpRequest request) async {
    final path = request.uri.path;

    if (request.method == 'GET' && (path == '/' || path == '/index.html')) {
      await _sendText(
        request,
        lanWebConsoleHtml,
        contentType: 'text/html; charset=utf-8',
      );
      return true;
    }

    if (request.method == 'GET' && path == '/manifest.webmanifest') {
      await _sendText(
        request,
        lanWebConsoleManifestJson,
        contentType: 'application/manifest+json; charset=utf-8',
      );
      return true;
    }

    if (request.method == 'GET' && path == '/icon.svg') {
      await _sendText(
        request,
        lanWebConsoleIconSvg,
        contentType: 'image/svg+xml; charset=utf-8',
      );
      return true;
    }

    if (!path.startsWith('/api/')) {
      return false;
    }

    try {
      final origin = _resolveRequestOrigin(request);
      switch (path) {
        case '/api/sources':
          await _handleSources(request);
          return true;
        case '/api/tabs':
          await _handleTabs(request);
          return true;
        case '/api/page':
          await _handlePage(request, origin);
          return true;
        case '/api/search':
          await _handleSearch(request, origin);
          return true;
        case '/api/detail':
          await _handleDetail(request, origin);
          return true;
        case '/api/play':
          await _handlePlay(request, origin);
          return true;
        case '/api/history':
          if (request.method == 'POST') {
            await _handleSaveHistory(request);
          } else {
            await _handleGetHistory(request, origin);
          }
          return true;
        case '/api/favorites':
          if (request.method == 'POST') {
            await _handleToggleFavorite(request);
          } else {
            await _handleGetFavorites(request, origin);
          }
          return true;
        default:
          await _sendJson(
            request,
            {'error': '未知接口路径: $path'},
            statusCode: HttpStatus.notFound,
          );
          return true;
      }
    } catch (e) {
      await _sendJson(
        request,
        {'error': e.toString()},
        statusCode: HttpStatus.internalServerError,
      );
      return true;
    }
  }

  Future<List<SourceManifest>> _loadVisibleSources() async {
    final rows = await database.getAllInstalledSources();
    final result = <SourceManifest>[];
    for (final row in rows) {
      if (!row.enabled || row.isHidden) continue;
      try {
        final decoded = jsonDecode(row.manifestJson);
        if (decoded is Map<String, dynamic>) {
          result.add(SourceManifest.fromJson(decoded));
        }
      } catch (_) {}
    }
    return result;
  }

  Future<SourceManifest?> _findSourceById(String sourceId) async {
    if (sourceId.trim().isEmpty) return null;
    final sources = await _loadVisibleSources();
    for (final s in sources) {
      if (s.id == sourceId) return s;
    }
    return null;
  }

  Future<void> _handleSources(HttpRequest request) async {
    final sources = await _loadVisibleSources();
    await _sendJson(request, {
      'sources': sources
          .map(
            (s) => {
              'id': s.id,
              'name': s.name,
              'version': s.version,
              'engineType': s.engineType.name,
              'description': s.description,
              'capabilities': s.capabilities.map((c) => c.name).toList(),
            },
          )
          .toList(growable: false),
    });
  }

  Future<void> _handleTabs(HttpRequest request) async {
    final sourceId = request.uri.queryParameters['sourceId']?.trim() ?? '';
    final source = await _findSourceById(sourceId);
    if (source == null) {
      await _sendJson(
        request,
        {'error': '视频源不存在或未启用'},
        statusCode: HttpStatus.notFound,
      );
      return;
    }
    final tabs = await executionService.loadHomeTabs(source);
    await _sendJson(request, {
      'tabs': tabs.map((t) => t.toJson()).toList(growable: false),
    });
  }

  Future<void> _handlePage(HttpRequest request, String origin) async {
    final q = request.uri.queryParameters;
    final sourceId = q['sourceId']?.trim() ?? '';
    final source = await _findSourceById(sourceId);
    if (source == null) {
      await _sendJson(
        request,
        {'error': '视频源不存在或未启用'},
        statusCode: HttpStatus.notFound,
      );
      return;
    }

    Map<String, dynamic> extra = const {};
    final rawExtra = q['targetExtra'];
    if (rawExtra != null && rawExtra.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawExtra);
        if (decoded is Map) {
          extra = JsonHelpers.asMap(decoded);
        }
      } catch (_) {}
    }

    final target = PageTarget(
      type: (q['targetType']?.trim().isNotEmpty ?? false)
          ? q['targetType']!.trim()
          : 'home',
      id: q['targetId']?.trim() ?? '',
      title: q['targetTitle'],
      extra: extra,
    );
    final page = int.tryParse(q['page'] ?? '') ?? 1;
    final contentPage = await executionService.loadSectionPage(
      source,
      target,
      page: page,
    );

    await _sendJson(request, {
      'hasMore': contentPage.hasMore,
      'nextPage': contentPage.nextPage,
      'sections': contentPage.sections
          .map(
            (sec) => {
              'id': sec.id,
              'title': sec.title,
              'items': sec.items
                  .map((item) => _serializeMediaItem(item, origin))
                  .toList(growable: false),
            },
          )
          .toList(growable: false),
    });
  }

  Future<void> _handleSearch(HttpRequest request, String origin) async {
    final q = request.uri.queryParameters;
    final keyword = q['q']?.trim() ?? '';
    final sourceId = q['sourceId']?.trim() ?? '';
    final page = int.tryParse(q['page'] ?? '') ?? 1;

    if (keyword.isEmpty) {
      await _sendJson(request, {'groups': const []});
      return;
    }

    if (sourceId.isNotEmpty) {
      final source = await _findSourceById(sourceId);
      if (source == null) {
        await _sendJson(
          request,
          {'error': '视频源不存在或未启用'},
          statusCode: HttpStatus.notFound,
        );
        return;
      }
      final sw = Stopwatch()..start();
      final res = await executionService.search(source, keyword, page: page);
      sw.stop();
      final items = [
        for (final sec in res.sections)
          for (final item in sec.items) _serializeMediaItem(item, origin),
      ];
      await _sendJson(request, {
        'groups': [
          {
            'sourceId': source.id,
            'sourceName': source.name,
            'elapsedMs': sw.elapsedMilliseconds,
            'items': items,
          },
        ],
      });
      return;
    }

    final allSources = await _loadVisibleSources();
    final searchable = allSources
        .where(
          (s) =>
              s.capabilities.isEmpty ||
              s.capabilities.contains(SourceCapability.search),
        )
        .toList(growable: false);

    final groups = <Map<String, dynamic>>[];
    await for (final batch in executionService.aggregateSearch(
      searchable,
      keyword,
      page: page,
    )) {
      if (!batch.isSuccess || batch.items.isEmpty) continue;
      groups.add({
        'sourceId': batch.source.id,
        'sourceName': batch.source.name,
        'elapsedMs': batch.elapsedMs,
        'items': batch.items
            .map((item) => _serializeMediaItem(item, origin))
            .toList(growable: false),
      });
    }

    await _sendJson(request, {'groups': groups});
  }

  Future<void> _handleDetail(HttpRequest request, String origin) async {
    final q = request.uri.queryParameters;
    final sourceId = q['sourceId']?.trim() ?? '';
    final source = await _findSourceById(sourceId);
    if (source == null) {
      await _sendJson(
        request,
        {'error': '视频源不存在或未启用'},
        statusCode: HttpStatus.notFound,
      );
      return;
    }

    Map<String, dynamic> extra = const {};
    final rawExtra = q['extra'];
    if (rawExtra != null && rawExtra.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawExtra);
        if (decoded is Map) {
          extra = JsonHelpers.asMap(decoded);
        }
      } catch (_) {}
    }

    final target = PageTarget(
      type: (q['type']?.trim().isNotEmpty ?? false)
          ? q['type']!.trim()
          : 'detail',
      id: q['id']?.trim() ?? '',
      title: q['title'],
      extra: extra,
    );

    final detail = await executionService.loadVideoDetail(source, target);
    final history = await database.getWatchHistory(source.id, detail.id);
    final isFavorite = await database
        .watchIsFavorite(source.id, detail.id)
        .first;

    await _sendJson(request, {
      'isFavorite': isFavorite,
      'detail': {
        'id': detail.id,
        'sourceId': detail.sourceId.isNotEmpty ? detail.sourceId : source.id,
        'title': detail.title,
        'coverUrl': _resolveResourceUrl(detail.cover, origin),
        'rawCoverUrl': detail.cover?.url ?? '',
        'score': detail.score,
        'year': detail.year,
        'region': detail.region,
        'remarks': detail.remarks,
        'summary': detail.summary,
        'routes': detail.routes
            .map(
              (r) => {
                'id': r.id,
                'name': r.name,
                'episodes': r.episodes
                    .map(
                      (ep) => {
                        'id': ep.id,
                        'title': ep.title,
                        'index': ep.index,
                        'durationSec': ep.durationSec,
                        if (ep.stream != null)
                          'stream': ep.stream!.toJson(),
                      },
                    )
                    .toList(growable: false),
              },
            )
            .toList(growable: false),
      },
      if (history != null)
        'history': {
          'episodeId': history.episodeId,
          'episodeTitle': history.episodeTitle,
          'routeIndex': history.routeIndex,
          'positionMs': history.positionMs,
          'durationMs': history.durationMs,
        },
    });
  }

  Future<void> _handlePlay(HttpRequest request, String origin) async {
    String sourceId = request.uri.queryParameters['sourceId']?.trim() ?? '';
    String episodeId = request.uri.queryParameters['episodeId']?.trim() ?? '';
    PlayableStream? existing;

    if (request.method == 'POST') {
      final bodyText = await utf8.decodeStream(request);
      if (bodyText.trim().isNotEmpty) {
        final decoded = jsonDecode(bodyText);
        if (decoded is Map) {
          final map = JsonHelpers.asMap(decoded);
          sourceId = JsonHelpers.asString(map['sourceId'], fallback: sourceId);
          episodeId =
              JsonHelpers.asString(map['episodeId'], fallback: episodeId);
          if (map['existing'] != null) {
            existing = PlayableStream.fromJson(map['existing']);
          }
        }
      }
    }

    final source = await _findSourceById(sourceId);
    PlayableStream resolved;
    if (source != null) {
      resolved = await executionService.resolvePlayStream(
        source,
        episodeId: episodeId,
        existing: existing,
      );
    } else if (existing != null && existing.url.trim().isNotEmpty) {
      resolved = existing;
    } else {
      await _sendJson(
        request,
        {'error': '视频源不存在且未提供可播流'},
        statusCode: HttpStatus.notFound,
      );
      return;
    }

    final mainUrl = await _preparePlayableUrl(resolved, origin);
    final alternatives = <Map<String, dynamic>>[];
    for (final alt in resolved.alternatives) {
      final altUrl = await _preparePlayableUrl(alt, origin);
      if (altUrl.isNotEmpty) {
        alternatives.add({
          'url': altUrl,
          'quality': alt.quality ?? '备选线路',
          'format': alt.format.name,
        });
      }
    }

    await _sendJson(request, {
      'url': mainUrl,
      'quality': resolved.quality ?? '默认清晰度',
      'format': resolved.format.name,
      'alternatives': alternatives,
    });
  }

  Future<void> _handleGetHistory(HttpRequest request, String origin) async {
    final rows = await database.watchHistoriesStream().first;
    final items = rows
        .take(40)
        .map(
          (row) => {
            'id': row.id,
            'sourceId': row.sourceId,
            'videoId': row.videoId,
            'title': row.title,
            'coverUrl': _rewriteOriginIfOwnProxy(row.coverUrl ?? '', origin),
            'episodeId': row.episodeId,
            'episodeTitle': row.episodeTitle,
            'routeIndex': row.routeIndex,
            'positionMs': row.positionMs,
            'durationMs': row.durationMs,
            'updatedAt': row.updatedAt.toUtc().toIso8601String(),
          },
        )
        .toList(growable: false);
    await _sendJson(request, {'items': items});
  }

  Future<void> _handleSaveHistory(HttpRequest request) async {
    final bodyText = await utf8.decodeStream(request);
    if (bodyText.trim().isEmpty) {
      await _sendJson(request, {'ok': false}, statusCode: HttpStatus.badRequest);
      return;
    }
    final decoded = jsonDecode(bodyText);
    if (decoded is! Map) {
      await _sendJson(request, {'ok': false}, statusCode: HttpStatus.badRequest);
      return;
    }
    final map = JsonHelpers.asMap(decoded);
    final sourceId = JsonHelpers.asString(map['sourceId']).trim();
    final videoId = JsonHelpers.asString(map['videoId']).trim();
    final title = JsonHelpers.asString(map['title']).trim();
    if (sourceId.isEmpty || videoId.isEmpty || title.isEmpty) {
      await _sendJson(request, {'ok': false}, statusCode: HttpStatus.badRequest);
      return;
    }

    final key = '$sourceId::$videoId';
    await database.upsertWatchHistory(
      WatchHistoriesCompanion(
        id: drift.Value(key),
        sourceId: drift.Value(sourceId),
        videoId: drift.Value(videoId),
        title: drift.Value(title),
        coverUrl: drift.Value(JsonHelpers.asNullableString(map['coverUrl'])),
        episodeId: drift.Value(JsonHelpers.asString(map['episodeId'])),
        episodeTitle: drift.Value(JsonHelpers.asString(map['episodeTitle'])),
        routeIndex: drift.Value(JsonHelpers.asInt(map['routeIndex'])),
        positionMs: drift.Value(JsonHelpers.asInt(map['positionMs'])),
        durationMs: drift.Value(JsonHelpers.asInt(map['durationMs'])),
        updatedAt: drift.Value(DateTime.now()),
      ),
    );
    await _sendJson(request, {'ok': true});
  }

  Future<void> _handleGetFavorites(HttpRequest request, String origin) async {
    final rows = await database.watchFavoritesStream().first;
    final histories = await database.watchHistoriesStream().first;
    final historyByKey = <String, WatchHistory>{
      for (final h in histories) h.id: h,
    };
    final items = rows
        .map((row) {
          final h = historyByKey[row.id];
          return {
            'id': row.id,
            'sourceId': row.sourceId,
            'videoId': row.videoId,
            'title': row.title,
            'coverUrl': _rewriteOriginIfOwnProxy(row.coverUrl ?? '', origin),
            'subtitle': row.subtitle ?? '',
            'pinned': row.pinned,
            if (h != null) 'episodeId': h.episodeId,
            if (h != null) 'episodeTitle': h.episodeTitle,
            if (h != null) 'routeIndex': h.routeIndex,
            if (h != null) 'positionMs': h.positionMs,
          };
        })
        .toList(growable: false);
    await _sendJson(request, {'items': items});
  }

  Future<void> _handleToggleFavorite(HttpRequest request) async {
    final bodyText = await utf8.decodeStream(request);
    if (bodyText.trim().isEmpty) {
      await _sendJson(request, {'error': '请求体为空'}, statusCode: HttpStatus.badRequest);
      return;
    }
    final decoded = jsonDecode(bodyText);
    if (decoded is! Map) {
      await _sendJson(request, {'error': '参数格式无效'}, statusCode: HttpStatus.badRequest);
      return;
    }
    final map = JsonHelpers.asMap(decoded);
    final sourceId = JsonHelpers.asString(map['sourceId']).trim();
    final videoId = JsonHelpers.asString(map['videoId']).trim();
    final title = JsonHelpers.asString(map['title']).trim();
    if (sourceId.isEmpty || videoId.isEmpty || title.isEmpty) {
      await _sendJson(request, {'error': '缺少必要剧集信息'}, statusCode: HttpStatus.badRequest);
      return;
    }

    final key = '$sourceId::$videoId';
    final added = await database.toggleFavorite(
      FavoritesCompanion(
        id: drift.Value(key),
        sourceId: drift.Value(sourceId),
        videoId: drift.Value(videoId),
        title: drift.Value(title),
        coverUrl: drift.Value(JsonHelpers.asNullableString(map['coverUrl'])),
        subtitle: drift.Value(JsonHelpers.asNullableString(map['subtitle'])),
        isShortVideo: const drift.Value(true),
        pinned: const drift.Value(false),
        createdAt: drift.Value(DateTime.now()),
      ),
    );
    await _sendJson(request, {'isFavorite': added});
  }

  Map<String, dynamic> _serializeMediaItem(MediaItem item, String origin) {
    return {
      'id': item.id,
      'sourceId': item.sourceId,
      'title': item.title,
      if (item.subtitle != null) 'subtitle': item.subtitle,
      if (item.summary != null) 'summary': item.summary,
      'coverUrl': _resolveResourceUrl(item.cover, origin),
      if (item.badge != null) 'badge': item.badge,
      if (item.score != null) 'score': item.score,
      if (item.detailTarget != null) 'detailTarget': item.detailTarget!.toJson(),
      if (item.playStream != null) 'playStream': item.playStream!.toJson(),
    };
  }

  String _resolveResourceUrl(MediaResource? res, String origin) {
    if (res == null || res.url.trim().isEmpty) return '';
    final trimmed = res.url.trim();
    final needsProxy =
        res.headers.isNotEmpty || (res.decrypt?.isEnabled ?? false);
    if (needsProxy && proxyServer.isRunning) {
      final proxied = proxyServer.buildReverseProxyUrl(
        trimmed,
        headers: res.headers,
        decrypt: res.decrypt,
      );
      return _rewriteOriginIfOwnProxy(proxied, origin);
    }
    return _rewriteOriginIfOwnProxy(trimmed, origin);
  }

  Future<String> _preparePlayableUrl(
    PlayableStream stream,
    String origin,
  ) async {
    var url = stream.url.trim();
    if (url.isEmpty) return '';

    final lower = url.toLowerCase();
    final isHttp = lower.startsWith('http://') || lower.startsWith('https://');
    if (!isHttp) {
      final localFile = lower.startsWith('file://')
          ? File.fromUri(Uri.parse(url))
          : File(url);
      if (await localFile.exists() && proxyServer.isRunning) {
        final mountBase = proxyServer.registerLocalDirectory(localFile.parent);
        if (mountBase.isNotEmpty) {
          final fileName = Uri.encodeComponent(p.basename(localFile.path));
          return _rewriteOriginIfOwnProxy('$mountBase/$fileName', origin);
        }
      }
      return url;
    }

    final needsProxy =
        stream.headers.isNotEmpty || (stream.decrypt?.isEnabled ?? false);
    if (needsProxy && proxyServer.isRunning) {
      url = proxyServer.buildReverseProxyUrl(
        url,
        headers: stream.headers,
        decrypt: stream.decrypt,
      );
    }
    return _rewriteOriginIfOwnProxy(url, origin);
  }

  String _resolveRequestOrigin(HttpRequest request) {
    final host = request.headers.value(HttpHeaders.hostHeader)?.trim() ?? '';
    if (host.isNotEmpty) {
      return 'http://$host';
    }
    return proxyServer.baseUrl;
  }

  String _rewriteOriginIfOwnProxy(String url, String origin) {
    if (url.isEmpty || origin.isEmpty) return url;
    final proxyBase = proxyServer.baseUrl;
    if (proxyBase.isNotEmpty && url.startsWith(proxyBase)) {
      return '$origin${url.substring(proxyBase.length)}';
    }
    final uri = Uri.tryParse(url);
    final originUri = Uri.tryParse(origin);
    if (uri != null &&
        originUri != null &&
        proxyServer.port > 0 &&
        uri.port == proxyServer.port &&
        (uri.host == '127.0.0.1' || uri.host.toLowerCase() == 'localhost')) {
      return uri
          .replace(
            scheme: originUri.scheme,
            host: originUri.host,
            port: originUri.port,
          )
          .toString();
    }
    return url;
  }

  Future<void> _sendText(
    HttpRequest request,
    String text, {
    required String contentType,
    int statusCode = HttpStatus.ok,
  }) async {
    final bytes = utf8.encode(text);
    request.response.statusCode = statusCode;
    request.response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    request.response.headers.set(
      HttpHeaders.contentLengthHeader,
      bytes.length.toString(),
    );
    request.response.add(bytes);
    await request.response.close();
  }

  Future<void> _sendJson(
    HttpRequest request,
    Map<String, dynamic> data, {
    int statusCode = HttpStatus.ok,
  }) async {
    await _sendText(
      request,
      jsonEncode(data),
      contentType: 'application/json; charset=utf-8',
      statusCode: statusCode,
    );
  }
}

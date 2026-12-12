import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:ysp_protocol/ysp_protocol.dart';

import 'crypto/media_decryptor.dart';
import 'crypto/mp4_cenc_decryptor.dart';

/// 未命中静态文件/挂载/反代路径时的自定义 HTTP 扩展处理回调（返回 true 表示已响应请求）。
typedef ProxyFallbackHandler = Future<bool> Function(HttpRequest request);

/// 本地 HTTP 媒体代理服务器抽象契约（支持静态托管、Range 206、动态反代与局域网共享）。
abstract class LocalMediaProxyServer {
  /// 启动本地代理监听服务。
  ///
  /// [allowLan] 为 true 时绑定 `0.0.0.0` 允许同局域网设备（含 DLNA 电视、局域网播放器）访问；
  /// 为 false 时仅绑定 `127.0.0.1` 回环地址。
  Future<void> start({int preferredPort = 0, bool allowLan = false});

  /// 停止服务并释放端口与缓存。
  Future<void> stop();

  /// 当前代理服务本机回环根地址（例如 http://127.0.0.1:8801）。
  String get baseUrl;

  /// 当前是否允许局域网访问（绑定 `0.0.0.0`）。
  bool get lanAccessible;

  /// 动态切换局域网共享开关（尽量保持原端口及已签发代理令牌不失效）。
  Future<void> setLanAccessible(bool allowLan);

  /// 解析当前设备可供局域网其他设备访问的代理根地址（例如 http://192.168.1.100:8801）。
  ///
  /// 若服务未开启局域网监听或未检测到有效局域网 IPv4 地址，返回 null。
  /// 可传入 [peerHost]（如 DLNA 电视 IP）优先选择同一网段的本机网卡。
  Future<String?> resolveLanBaseUrl({String? peerHost});

  /// 将本机回环代理地址或本地文件路径转换为局域网可访问地址。
  ///
  /// - 远程普通直链原样返回；
  /// - `http://127.0.0.1:<port>/...` 会替换为局域网 IP；
  /// - 本地文件路径会自动挂载所属目录并返回局域网地址。
  Future<String> toLanUrl(String url, {String? peerHost});

  /// 当前绑定端口。
  int get port;

  /// 服务是否正在运行。
  bool get isRunning;

  /// 将内存字节写入本地代理沙箱目录，返回完整可访问地址。
  Future<String> registerLocalFile(String relativePath, Uint8List bytes);

  /// 拼接本地静态文件的代理访问地址。
  String buildLocalFileUrl(String relativePath);

  /// 将指定本地目录挂载到本地代理网关，返回挂载根地址（无尾部斜杠），供本地 HLS 清单播放使用。
  String registerLocalDirectory(Directory directory);

  /// 为需要请求头或解密的远程流生成本地反向代理地址。
  String buildReverseProxyUrl(
    String targetUrl, {
    Map<String, String> headers = const {},
    MediaDecryptSpec? decrypt,
  });

  /// 注册未命中核心媒体代理路由时的自定义 HTTP 处理器（如局域网 Web 控制台与 API）。
  void setFallbackHandler(ProxyFallbackHandler? handler);

  /// 清理本地代理目录中的过期临时文件。
  Future<void> cleanupTempFiles();

  /// 清理全部本地代理文件。
  Future<void> dispose();
}

/// 内存短期反代令牌条目，避免将敏感请求头暴露在 URL 查询参数中。
class _ProxyTokenEntry {
  _ProxyTokenEntry({
    required this.token,
    required this.signature,
    required this.targetUrl,
    required this.headers,
    required this.decrypt,
    required this.createdAt,
  });

  final String token;
  final String signature;
  final String targetUrl;
  final Map<String, String> headers;
  final MediaDecryptSpec? decrypt;
  final DateTime createdAt;
}

/// 单个 MP4 CENC 反代令牌的会话缓存（缓存已修补 `moov`、样本解密计划与首段明文前缀）。
class _Mp4CencStreamSession {
  _Mp4CencStreamSession({
    required this.totalLength,
    required this.contentType,
    required this.plan,
    required this.cachedHeadBytes,
  });

  final int totalLength;
  final String contentType;
  final Mp4CencPlan plan;
  final Uint8List cachedHeadBytes;
}

class _UpstreamStatusException implements Exception {
  const _UpstreamStatusException(this.statusCode);
  final int statusCode;
}

/// 本地 HTTP 媒体代理服务器生产实现。
class LocalMediaProxyServerImpl extends LocalMediaProxyServer {
  LocalMediaProxyServerImpl({
    required Directory rootDir,
    Dio? dio,
    Duration tokenTtl = const Duration(hours: 6),
    Duration tempFileMaxAge = const Duration(hours: 24),
  })  : _rootDir = rootDir,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                followRedirects: true,
                maxRedirects: 5,
                validateStatus: (_) => true,
              ),
            ),
        _ownsDio = dio == null,
        _tokenTtl = tokenTtl,
        _tempFileMaxAge = tempFileMaxAge;

  static final Random _random = Random.secure();
  static final RegExp _rangePattern = RegExp(r'^bytes=(\d*)-(\d*)$');
  static final RegExp _contentRangePattern = RegExp(
    r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
    caseSensitive: false,
  );
  static final RegExp _uriAttrPattern = RegExp(r'URI="([^"]+)"');
  static const int _maxTokenCount = 4096;
  static const int _maxCencSessionCount = 32;
  static const int _cencProbeChunkSize = 512 * 1024;

  final Directory _rootDir;
  final Dio _dio;
  final bool _ownsDio;
  final Duration _tokenTtl;
  final Duration _tempFileMaxAge;

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _serverSub;
  int _port = 0;
  bool _lanAccessible = false;
  ProxyFallbackHandler? _fallbackHandler;

  final Map<String, _ProxyTokenEntry> _tokens = {};
  final Map<String, String> _signatureIndex = {};
  final Map<String, _Mp4CencStreamSession> _cencSessions = {};
  final Map<String, Future<_Mp4CencStreamSession>> _cencInitInflight = {};
  final Map<String, Directory> _mountedDirs = {};
  final Map<String, String> _mountedDirIndex = {};

  @override
  String get baseUrl => _port > 0 ? 'http://127.0.0.1:$_port' : '';

  @override
  bool get lanAccessible => _server != null && _lanAccessible;

  @override
  int get port => _port;

  @override
  bool get isRunning => _server != null;

  @override
  Future<void> start({int preferredPort = 0, bool allowLan = false}) async {
    if (_server != null) {
      if (_lanAccessible != allowLan) {
        await setLanAccessible(allowLan);
      }
      return;
    }
    if (!await _rootDir.exists()) {
      await _rootDir.create(recursive: true);
    }

    await _bindServer(preferredPort: preferredPort, allowLan: allowLan);
  }

  Future<void> _bindServer({
    required int preferredPort,
    required bool allowLan,
  }) async {
    final targetAddr =
        allowLan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4;
    var boundLan = allowLan;

    Future<HttpServer> bindOn(InternetAddress addr, int port) async {
      if (port > 0) {
        try {
          return await HttpServer.bind(addr, port);
        } on SocketException {
          return await HttpServer.bind(addr, 0);
        }
      }
      return HttpServer.bind(addr, 0);
    }

    try {
      _server = await bindOn(targetAddr, preferredPort);
    } on SocketException {
      if (allowLan) {
        // 受限沙箱或防火墙无法绑定 0.0.0.0 时安全降级回环地址
        boundLan = false;
        _server = await bindOn(InternetAddress.loopbackIPv4, preferredPort);
      } else {
        rethrow;
      }
    }

    _lanAccessible = boundLan;
    _port = _server!.port;
    _serverSub = _server!.listen(
      (request) {
        // 为每次请求独立捕获异常，确保单次异常绝不影响监听循环与端口稳定性
        unawaited(_handleRequestSafely(request));
      },
      onError: (_) {},
      cancelOnError: false,
    );
  }

  @override
  Future<void> setLanAccessible(bool allowLan) async {
    if (_server == null) {
      await start(allowLan: allowLan);
      return;
    }
    if (_lanAccessible == allowLan) return;
    final previousPort = _port;
    await stop();
    await _bindServer(preferredPort: previousPort, allowLan: allowLan);
  }

  @override
  Future<void> stop() async {
    await _serverSub?.cancel();
    _serverSub = null;
    await _server?.close(force: true);
    _server = null;
    _port = 0;
    _lanAccessible = false;
  }

  /// 从本机非回环 IPv4 网卡候选中挑选最适合同局域网设备访问的地址。
  static String? selectBestLanIpv4(
    List<({String interfaceName, String address})> candidates, {
    String? peerHost,
  }) {
    final peerParts = _parseIpv4Octets(peerHost);
    String? bestIp;
    var bestScore = -100000;

    for (final item in candidates) {
      final octets = _parseIpv4Octets(item.address);
      if (octets == null) continue;
      final a = octets[0];
      final b = octets[1];
      // 跳过回环、未指定与 APIPA 链路本地地址
      if (a == 127 || a == 0 || (a == 169 && b == 254)) continue;

      var score = 0;
      if (peerParts != null) {
        if (octets[0] == peerParts[0] &&
            octets[1] == peerParts[1] &&
            octets[2] == peerParts[2]) {
          score += 1000;
        } else if (octets[0] == peerParts[0] && octets[1] == peerParts[1]) {
          score += 500;
        }
      }

      if (a == 192 && b == 168) {
        score += 200;
      } else if (a == 10) {
        score += 160;
      } else if (a == 172 && b >= 16 && b <= 31) {
        score += 120;
      } else if (a == 198 && (b == 18 || b == 19)) {
        // 常见代理 TUN 虚拟网段（Clash/Mihomo/sing-box）
        score -= 260;
      } else if (a == 100 && b >= 64 && b <= 127) {
        // CGNAT / Tailscale 等虚拟内网段
        score -= 200;
      } else {
        score += 40;
      }

      final lowerName = item.interfaceName.toLowerCase();
      if (_isVirtualInterfaceName(lowerName)) {
        score -= 300;
      } else if (_isPreferredLanInterfaceName(lowerName)) {
        score += 50;
      }

      if (score > bestScore) {
        bestScore = score;
        bestIp = item.address;
      }
    }

    return bestIp;
  }

  static List<int>? _parseIpv4Octets(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split('.');
    if (parts.length != 4) return null;
    final out = <int>[];
    for (final part in parts) {
      final n = int.tryParse(part);
      if (n == null || n < 0 || n > 255) return null;
      out.add(n);
    }
    return out;
  }

  static bool _isVirtualInterfaceName(String lowerName) {
    const virtualKeywords = [
      'vethernet',
      'wsl',
      'hyper-v',
      'vmware',
      'virtualbox',
      'vbox',
      'docker',
      'br-',
      'veth',
      'tailscale',
      'zerotier',
      'wireguard',
      'wg',
      'utun',
      'tun',
      'tap',
      'loopback',
      'npcap',
      'bluetooth',
      'clash',
      'mihomo',
      'sing-box',
      'flclash',
      'meta',
    ];
    for (final kw in virtualKeywords) {
      if (lowerName.contains(kw)) return true;
    }
    return false;
  }

  static bool _isPreferredLanInterfaceName(String lowerName) {
    const preferredKeywords = [
      'wi-fi',
      'wifi',
      'wlan',
      'ethernet',
      '以太网',
      'en0',
      'eth',
    ];
    for (final kw in preferredKeywords) {
      if (lowerName.contains(kw)) return true;
    }
    return false;
  }

  @override
  Future<String?> resolveLanBaseUrl({String? peerHost}) async {
    if (!lanAccessible || _port <= 0) return null;
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final candidates = <({String interfaceName, String address})>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4) {
            candidates.add((interfaceName: iface.name, address: addr.address));
          }
        }
      }
      final bestIp = selectBestLanIpv4(candidates, peerHost: peerHost);
      if (bestIp == null || bestIp.isEmpty) return null;
      return 'http://$bestIp:$_port';
    } on Object {
      return null;
    }
  }

  @override
  Future<String> toLanUrl(String url, {String? peerHost}) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    final lanBase = await resolveLanBaseUrl(peerHost: peerHost);
    if (lanBase == null || lanBase.isEmpty) return trimmed;

    final lower = trimmed.toLowerCase();
    // 本地文件（含离线缓存 MP4 / M3U8）挂载到本地代理并转为局域网地址
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      final localFile = lower.startsWith('file://')
          ? File.fromUri(Uri.parse(trimmed))
          : File(trimmed);
      if (await localFile.exists()) {
        final mountBase = registerLocalDirectory(localFile.parent);
        if (mountBase.isNotEmpty) {
          final fileName = Uri.encodeComponent(p.basename(localFile.path));
          final localUrl = '$mountBase/$fileName';
          if (baseUrl.isNotEmpty && localUrl.startsWith(baseUrl)) {
            return '$lanBase${localUrl.substring(baseUrl.length)}';
          }
          return localUrl;
        }
      }
      return trimmed;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return trimmed;
    final host = uri.host.toLowerCase();
    final isLoopbackProxy =
        (host == '127.0.0.1' || host == 'localhost') &&
        _port > 0 &&
        uri.port == _port;
    if (!isLoopbackProxy) return trimmed;

    final lanUri = Uri.parse(lanBase);
    return uri
        .replace(scheme: lanUri.scheme, host: lanUri.host, port: lanUri.port)
        .toString();
  }

  @override
  Future<String> registerLocalFile(String relativePath, Uint8List bytes) async {
    if (!await _rootDir.exists()) {
      await _rootDir.create(recursive: true);
    }
    final resolvedFile = _resolveSafeFile(relativePath);
    if (resolvedFile == null) {
      throw ArgumentError.value(
        relativePath,
        'relativePath',
        '非法相对路径，禁止目录穿越',
      );
    }
    final parent = resolvedFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    await resolvedFile.writeAsBytes(bytes, flush: true);
    return buildLocalFileUrl(relativePath);
  }

  @override
  String buildLocalFileUrl(String relativePath) {
    final segments = _sanitizeRelativeSegments(relativePath);
    if (segments == null || segments.isEmpty) {
      return '$baseUrl/files/';
    }
    final encoded = segments.map(Uri.encodeComponent).join('/');
    return '$baseUrl/files/$encoded';
  }

  @override
  String registerLocalDirectory(Directory directory) {
    if (_server == null || _port <= 0) {
      return '';
    }
    final normPath = p.normalize(directory.absolute.path);
    final existingToken = _mountedDirIndex[normPath];
    if (existingToken != null && _mountedDirs.containsKey(existingToken)) {
      return '$baseUrl/mount/$existingToken';
    }
    final token = _generateToken();
    _mountedDirs[token] = Directory(normPath);
    _mountedDirIndex[normPath] = token;
    return '$baseUrl/mount/$token';
  }

  @override
  String buildReverseProxyUrl(
    String targetUrl, {
    Map<String, String> headers = const {},
    MediaDecryptSpec? decrypt,
  }) {
    final trimmed = targetUrl.trim();
    if (trimmed.isEmpty) return trimmed;
    if (_server == null || _port <= 0) {
      return trimmed;
    }
    if (_isOwnProxyUrl(trimmed)) {
      return trimmed;
    }

    _purgeExpiredTokens();

    final normalizedHeaders = Map<String, String>.unmodifiable(headers);
    final signature = _computeSignature(trimmed, normalizedHeaders, decrypt);
    final existingToken = _signatureIndex[signature];
    if (existingToken != null && _tokens.containsKey(existingToken)) {
      return '$baseUrl/proxy?token=$existingToken';
    }

    if (_tokens.length >= _maxTokenCount) {
      final oldestKey = _tokens.keys.first;
      final removed = _tokens.remove(oldestKey);
      if (removed != null) {
        _signatureIndex.remove(removed.signature);
        _cencSessions.remove(oldestKey);
      }
    }

    final token = _generateToken();
    _tokens[token] = _ProxyTokenEntry(
      token: token,
      signature: signature,
      targetUrl: trimmed,
      headers: normalizedHeaders,
      decrypt: decrypt,
      createdAt: DateTime.now(),
    );
    _signatureIndex[signature] = token;
    return '$baseUrl/proxy?token=$token';
  }

  @override
  void setFallbackHandler(ProxyFallbackHandler? handler) {
    _fallbackHandler = handler;
  }

  @override
  Future<void> cleanupTempFiles() async {
    _purgeExpiredTokens();
    if (!await _rootDir.exists()) return;

    final now = DateTime.now();
    await for (final entity in _rootDir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          final isTempFile =
              entity.path.endsWith('.tmp') ||
              p.isWithin(p.join(_rootDir.path, 'temp'), entity.path);
          if (isTempFile) {
            final modified = await entity.lastModified();
            if (now.difference(modified) >= _tempFileMaxAge ||
                entity.path.endsWith('.tmp')) {
              await entity.delete();
            }
          } else {
            final modified = await entity.lastModified();
            if (now.difference(modified) >= _tempFileMaxAge) {
              await entity.delete();
            }
          }
        } on FileSystemException {
          // 忽略已被外部删除或占用的文件
        }
      }
    }

    // 清理遗留空目录
    await _pruneEmptyDirectories(_rootDir);
  }

  @override
  Future<void> dispose() async {
    await stop();
    _tokens.clear();
    _signatureIndex.clear();
    _cencSessions.clear();
    _cencInitInflight.clear();
    _mountedDirs.clear();
    _mountedDirIndex.clear();
    if (_ownsDio) {
      _dio.close(force: true);
    }
    if (await _rootDir.exists()) {
      try {
        await for (final entity in _rootDir.list(followLinks: false)) {
          await entity.delete(recursive: true);
        }
      } on FileSystemException {
        // 忽略释放阶段的磁盘清理异常
      }
    }
  }

  Future<void> _handleRequestSafely(HttpRequest request) async {
    try {
      await _handleRequest(request);
    } on Object {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } on Object {
        // 响应可能已关闭，静默忽略
      }
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set(
      'Access-Control-Allow-Methods',
      'GET, POST, HEAD, OPTIONS',
    );
    response.headers.set(
      'Access-Control-Allow-Headers',
      'Content-Type, Authorization',
    );

    if (request.method == 'OPTIONS') {
      response.statusCode = HttpStatus.noContent;
      await response.close();
      return;
    }

    final rawPath = request.uri.path;
    final isCoreProxyPath = rawPath.startsWith('/files/') ||
        rawPath.startsWith('/mount/') ||
        rawPath == '/proxy';

    if (!isCoreProxyPath && _fallbackHandler != null) {
      final handled = await _fallbackHandler!(request);
      if (handled) return;
    }

    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      await response.close();
      return;
    }

    if (rawPath.startsWith('/files/')) {
      await _serveDirectoryFile(
        request,
        _rootDir,
        rawPath.substring('/files/'.length),
      );
      return;
    }

    if (rawPath.startsWith('/mount/')) {
      await _serveMountedFile(request, rawPath.substring('/mount/'.length));
      return;
    }

    if (rawPath == '/proxy') {
      await _serveReverseProxy(request);
      return;
    }

    response.statusCode = HttpStatus.notFound;
    await response.close();
  }

  Future<void> _serveMountedFile(HttpRequest request, String tail) async {
    final slashIndex = tail.indexOf('/');
    if (slashIndex <= 0) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final token = tail.substring(0, slashIndex).trim();
    final mountedDir = _mountedDirs[token];
    if (mountedDir == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final relPath = tail.substring(slashIndex + 1);
    await _serveDirectoryFile(request, mountedDir, relPath);
  }

  Future<void> _serveDirectoryFile(
    HttpRequest request,
    Directory baseDir,
    String encodedRelPath,
  ) async {
    final response = request.response;

    // 检测原始请求路径中是否夹带潜在穿越片段（包括编码后的 %2e%2e 或反斜杠）
    final rawSegments = encodedRelPath.split('/');
    final decodedSegments = <String>[];
    for (final seg in rawSegments) {
      if (seg.isEmpty) continue;
      final String decoded;
      try {
        decoded = Uri.decodeComponent(seg);
      } on FormatException {
        response.statusCode = HttpStatus.badRequest;
        await response.close();
        return;
      }
      if (decoded == '.' ||
          decoded == '..' ||
          decoded.contains('..') ||
          decoded.contains('/') ||
          decoded.contains('\\') ||
          decoded.contains('\u0000')) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }
      decodedSegments.add(decoded);
    }

    if (decodedSegments.isEmpty) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }

    final file = _resolveSafeFileFromSegments(
      decodedSegments,
      baseDir: baseDir,
    );
    if (file == null) {
      response.statusCode = HttpStatus.forbidden;
      await response.close();
      return;
    }

    if (!await file.exists()) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }

    // 校验符号链接解析后的真实路径也必须位于指定沙箱目录之内
    try {
      final canonicalRoot = await baseDir.resolveSymbolicLinks();
      final canonicalFile = await file.resolveSymbolicLinks();
      if (!p.isWithin(canonicalRoot, canonicalFile)) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }
    } on FileSystemException {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }

    final totalLength = await file.length();
    final contentType = _detectMimeType(file.path);
    response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.trim().isNotEmpty) {
      final parsedRange = _parseRangeHeader(rangeHeader, totalLength);
      if (parsedRange == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalLength');
        await response.close();
        return;
      }

      final (start, end) = parsedRange;
      final contentLen = end - start + 1;
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$totalLength',
      );
      response.headers.set(HttpHeaders.contentLengthHeader, contentLen.toString());

      if (request.method != 'HEAD' && contentLen > 0) {
        await response.addStream(file.openRead(start, end + 1));
      }
      await response.close();
      return;
    }

    response.statusCode = HttpStatus.ok;
    response.headers.set(HttpHeaders.contentLengthHeader, totalLength.toString());
    if (request.method != 'HEAD' && totalLength > 0) {
      await response.addStream(file.openRead());
    }
    await response.close();
  }

  Future<void> _serveReverseProxy(HttpRequest request) async {
    final response = request.response;
    _purgeExpiredTokens();

    final token = request.uri.queryParameters['token']?.trim() ?? '';
    final entry = _tokens[token];
    if (token.isEmpty || entry == null) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }

    if (entry.decrypt?.algorithm == MediaDecryptAlgorithm.mp4Cenc) {
      await _serveMp4CencProxy(request, entry);
      return;
    }

    final forwardHeaders = <String, dynamic>{};
    entry.headers.forEach((key, value) {
      forwardHeaders[key] = value;
    });

    // 透传客户端 Range / If-Range 请求头以支持播放拖动和断点续传
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.isNotEmpty) {
      forwardHeaders[HttpHeaders.rangeHeader] = rangeHeader;
    }
    final ifRangeHeader = request.headers.value(HttpHeaders.ifRangeHeader);
    if (ifRangeHeader != null && ifRangeHeader.isNotEmpty) {
      forwardHeaders[HttpHeaders.ifRangeHeader] = ifRangeHeader;
    }

    final Response<ResponseBody> upstream;
    try {
      upstream = await _dio.request<ResponseBody>(
        entry.targetUrl,
        options: Options(
          method: request.method,
          headers: forwardHeaders,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (e) {
      response.statusCode =
          e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.receiveTimeout
          ? HttpStatus.gatewayTimeout
          : HttpStatus.badGateway;
      await response.close();
      return;
    }

    final upstreamStatus = upstream.statusCode ?? HttpStatus.badGateway;
    final upstreamBody = upstream.data;
    final upstreamContentType =
        upstream.headers.value(HttpHeaders.contentTypeHeader) ?? '';

    final isM3u8ByUrlOrType = _looksLikeM3u8(
      entry.targetUrl,
      upstreamContentType,
    );
    final hasDecrypt = entry.decrypt != null && entry.decrypt!.isEnabled;

    if (request.method == 'HEAD' || upstreamBody == null) {
      response.statusCode = upstreamStatus;
      _copyUpstreamHeaders(
        upstream.headers,
        response.headers,
        overrideLength: null,
      );
      await response.close();
      return;
    }

    // M3U8 列表需要读取文本并重写内部相对/绝对切片与密钥地址，使其继续经过本地代理
    if (isM3u8ByUrlOrType && upstreamStatus >= 200 && upstreamStatus < 300) {
      final rawBytes = await _collectBytes(upstreamBody.stream);
      var playlistBytes = rawBytes;
      if (!_startsWithExtM3u(rawBytes) && hasDecrypt) {
        playlistBytes = MediaDecryptor.decryptBytes(rawBytes, entry.decrypt);
      }

      final playlistText = utf8.decode(playlistBytes, allowMalformed: true);
      final rewritten = _rewriteM3u8Playlist(
        playlistText,
        entry,
        proxyBaseUrl: _resolveRequestBaseUrl(request),
      );
      final outBytes = Uint8List.fromList(utf8.encode(rewritten));

      response.statusCode = HttpStatus.ok;
      response.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/vnd.apple.mpegurl; charset=utf-8',
      );
      response.headers.set(
        HttpHeaders.contentLengthHeader,
        outBytes.length.toString(),
      );
      response.add(outBytes);
      await response.close();
      return;
    }

    // 若启用了载荷解密（如加密封面图或加密 TS 分片），在本地网关完成解密后返回
    if (hasDecrypt && upstreamStatus >= 200 && upstreamStatus < 300) {
      final rawBytes = await _collectBytes(upstreamBody.stream);
      final decrypted = MediaDecryptor.decryptBytes(rawBytes, entry.decrypt);

      response.statusCode = upstreamStatus;
      _copyUpstreamHeaders(
        upstream.headers,
        response.headers,
        overrideLength: decrypted.length,
      );
      response.add(decrypted);
      await response.close();
      return;
    }

    // 默认走零缓冲流式透传，保证大文件播放与拖动响应速度
    response.statusCode = upstreamStatus;
    _copyUpstreamHeaders(
      upstream.headers,
      response.headers,
      overrideLength: null,
    );
    await response.addStream(upstreamBody.stream);
    await response.close();
  }

  bool _isOwnProxyUrl(String url) {
    if (_port <= 0) return false;
    if (baseUrl.isNotEmpty && url.startsWith('$baseUrl/proxy')) {
      return true;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.port != _port || uri.path != '/proxy') {
      return false;
    }
    final token = uri.queryParameters['token'];
    return token != null && _tokens.containsKey(token);
  }

  String _resolveRequestBaseUrl(HttpRequest request) {
    final hostHeader = request.headers.value(HttpHeaders.hostHeader)?.trim();
    if (hostHeader != null && hostHeader.isNotEmpty) {
      return 'http://$hostHeader';
    }
    return baseUrl;
  }

  String _replaceBaseOrigin(String url, String effectiveBase) {
    if (effectiveBase.isEmpty ||
        baseUrl.isEmpty ||
        effectiveBase == baseUrl ||
        !url.startsWith(baseUrl)) {
      return url;
    }
    return '$effectiveBase${url.substring(baseUrl.length)}';
  }

  String _rewriteM3u8Playlist(
    String content,
    _ProxyTokenEntry entry, {
    String? proxyBaseUrl,
  }) {
    final effectiveBase =
        (proxyBaseUrl != null && proxyBaseUrl.isNotEmpty)
            ? proxyBaseUrl
            : baseUrl;
    final baseUri = Uri.parse(entry.targetUrl);
    final lines = const LineSplitter().convert(content);
    final buffer = StringBuffer();

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        buffer.writeln();
        continue;
      }

      if (trimmed.startsWith('#')) {
        // 改写 #EXT-X-KEY / #EXT-X-MAP / #EXT-X-MEDIA 等标签中的 URI="..."
        if (trimmed.contains('URI="')) {
          final isKeyTag = trimmed.startsWith('#EXT-X-KEY');
          final rewrittenLine = line.replaceAllMapped(_uriAttrPattern, (match) {
            final rawUri = match.group(1) ?? '';
            if (rawUri.isEmpty) return match.group(0)!;
            final resolved = baseUri.resolve(rawUri).toString();
            final proxied = _replaceBaseOrigin(
              buildReverseProxyUrl(
                resolved,
                headers: entry.headers,
                decrypt: isKeyTag ? null : entry.decrypt,
              ),
              effectiveBase,
            );
            return 'URI="$proxied"';
          });
          buffer.writeln(rewrittenLine);
        } else {
          buffer.writeln(line);
        }
        continue;
      }

      // 普通分片或子播放列表行
      final resolved = baseUri.resolve(trimmed).toString();
      final proxied = _replaceBaseOrigin(
        buildReverseProxyUrl(
          resolved,
          headers: entry.headers,
          decrypt: entry.decrypt,
        ),
        effectiveBase,
      );
      buffer.writeln(proxied);
    }

    return buffer.toString();
  }

  void _copyUpstreamHeaders(
    Headers source,
    HttpHeaders target, {
    required int? overrideLength,
  }) {
    const passthroughHeaders = [
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
      HttpHeaders.cacheControlHeader,
      HttpHeaders.etagHeader,
      HttpHeaders.lastModifiedHeader,
    ];
    for (final name in passthroughHeaders) {
      final val = source.value(name);
      if (val != null && val.isNotEmpty) {
        target.set(name, val);
      }
    }

    if (overrideLength != null) {
      target.set(HttpHeaders.contentLengthHeader, overrideLength.toString());
    } else {
      final upstreamLen = source.value(HttpHeaders.contentLengthHeader);
      if (upstreamLen != null && upstreamLen.isNotEmpty) {
        target.set(HttpHeaders.contentLengthHeader, upstreamLen);
      }
    }
  }

  Future<Uint8List> _collectBytes(Stream<Uint8List> stream) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  bool _looksLikeM3u8(String targetUrl, String contentType) {
    final lowerType = contentType.toLowerCase();
    if (lowerType.contains('mpegurl') || lowerType.contains('m3u8')) {
      return true;
    }
    final uri = Uri.tryParse(targetUrl);
    final path = (uri?.path ?? targetUrl).toLowerCase();
    return path.endsWith('.m3u8') || path.endsWith('.m3u');
  }

  bool _startsWithExtM3u(Uint8List bytes) {
    if (bytes.length < 7) return false;
    final prefix = utf8.decode(
      bytes.sublist(0, bytes.length < 16 ? bytes.length : 16),
      allowMalformed: true,
    );
    return prefix.trimLeft().startsWith('#EXTM3U');
  }

  File? _resolveSafeFile(String relativePath) {
    final segments = _sanitizeRelativeSegments(relativePath);
    if (segments == null || segments.isEmpty) return null;
    return _resolveSafeFileFromSegments(segments);
  }

  File? _resolveSafeFileFromSegments(
    List<String> segments, {
    Directory? baseDir,
  }) {
    final rootNorm = p.normalize((baseDir ?? _rootDir).absolute.path);
    final candidate = p.normalize(p.joinAll([rootNorm, ...segments]));
    if (!p.isWithin(rootNorm, candidate)) {
      return null;
    }
    return File(candidate);
  }

  List<String>? _sanitizeRelativeSegments(String relativePath) {
    final normalizedSlashes = relativePath.replaceAll('\\', '/').trim();
    if (normalizedSlashes.isEmpty) return null;
    final rawSegments = normalizedSlashes.split('/');
    final result = <String>[];
    for (final seg in rawSegments) {
      if (seg.isEmpty) continue;
      if (seg == '.' ||
          seg == '..' ||
          seg.contains('..') ||
          seg.contains('\u0000')) {
        return null;
      }
      result.add(seg);
    }
    return result;
  }

  (int, int)? _parseRangeHeader(String header, int totalLength) {
    if (totalLength <= 0) return null;
    final match = _rangePattern.firstMatch(header.trim().toLowerCase());
    if (match == null) return null;

    final startStr = match.group(1) ?? '';
    final endStr = match.group(2) ?? '';
    if (startStr.isEmpty && endStr.isEmpty) return null;

    if (startStr.isEmpty) {
      final suffixLen = int.tryParse(endStr);
      if (suffixLen == null || suffixLen <= 0) return null;
      final start = totalLength > suffixLen ? totalLength - suffixLen : 0;
      return (start, totalLength - 1);
    }

    final start = int.tryParse(startStr);
    if (start == null || start < 0 || start >= totalLength) return null;

    if (endStr.isEmpty) {
      return (start, totalLength - 1);
    }

    final end = int.tryParse(endStr);
    if (end == null || end < start) return null;
    final clampedEnd = end >= totalLength ? totalLength - 1 : end;
    return (start, clampedEnd);
  }

  String _detectMimeType(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return switch (ext) {
      '.m3u8' || '.m3u' => 'application/vnd.apple.mpegurl; charset=utf-8',
      '.ts' => 'video/mp2t',
      '.key' => 'application/octet-stream',
      '.mp4' => 'video/mp4',
      '.m4s' => 'video/iso.segment',
      '.webm' => 'video/webm',
      '.flv' => 'video/x-flv',
      '.vtt' => 'text/vtt; charset=utf-8',
      '.srt' => 'application/x-subrip; charset=utf-8',
      '.ass' || '.ssa' => 'text/plain; charset=utf-8',
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.gif' => 'image/gif',
      '.json' => 'application/json; charset=utf-8',
      _ => 'application/octet-stream',
    };
  }

  String _computeSignature(
    String targetUrl,
    Map<String, String> headers,
    MediaDecryptSpec? decrypt,
  ) {
    final sortedKeys = headers.keys.toList()..sort();
    final headerPart = sortedKeys.map((k) => '$k=${headers[k]}').join('&');
    final decryptPart = decrypt == null
        ? 'none'
        : '${decrypt.algorithm.name}:${decrypt.key ?? ''}:${decrypt.iv ?? ''}:${decrypt.byteLength}:${decrypt.headerMagicCheck}';
    return '$targetUrl|$headerPart|$decryptPart';
  }

  String _generateToken() {
    final bytes = List<int>.generate(12, (_) => _random.nextInt(256));
    final buffer = StringBuffer();
    for (final b in bytes) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  void _purgeExpiredTokens() {
    final now = DateTime.now();
    final expiredKeys = <String>[];
    _tokens.forEach((key, entry) {
      if (now.difference(entry.createdAt) > _tokenTtl) {
        expiredKeys.add(key);
      }
    });
    for (final key in expiredKeys) {
      final removed = _tokens.remove(key);
      if (removed != null) {
        _signatureIndex.remove(removed.signature);
        _cencSessions.remove(key);
      }
    }
  }

  /// 为 `mp4Cenc` 加密流提供原生 Range 206 随机访问解密代理（无需先下载完整 MP4）。
  Future<void> _serveMp4CencProxy(
    HttpRequest request,
    _ProxyTokenEntry entry,
  ) async {
    final response = request.response;
    final _Mp4CencStreamSession session;
    try {
      session = await _getOrInitCencSession(entry);
    } on _UpstreamStatusException catch (e) {
      response.statusCode = e.statusCode;
      await response.close();
      return;
    } on DioException catch (e) {
      response.statusCode =
          e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.receiveTimeout
          ? HttpStatus.gatewayTimeout
          : HttpStatus.badGateway;
      await response.close();
      return;
    } on FormatException {
      response.statusCode = HttpStatus.badGateway;
      await response.close();
      return;
    }

    final totalLength = session.totalLength;
    response.headers.set(HttpHeaders.contentTypeHeader, session.contentType);
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    final bool isRangeRequest =
        rangeHeader != null && rangeHeader.trim().isNotEmpty;

    int start = 0;
    int end = totalLength - 1;
    if (isRangeRequest) {
      final parsedRange = _parseRangeHeader(rangeHeader, totalLength);
      if (parsedRange == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */$totalLength',
        );
        await response.close();
        return;
      }
      start = parsedRange.$1;
      end = parsedRange.$2;
    }

    final contentLen = end - start + 1;
    if (isRangeRequest) {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$totalLength',
      );
    } else {
      response.statusCode = HttpStatus.ok;
    }
    response.headers.set(
      HttpHeaders.contentLengthHeader,
      contentLen.toString(),
    );

    if (request.method == 'HEAD' || contentLen <= 0) {
      await response.close();
      return;
    }

    // 1. 若请求的区间完全命中已解密缓存的前缀（常见于播放器头部探测与 moov 解析），直接零网络延迟返回
    final cachedLen = session.cachedHeadBytes.length;
    if (end < cachedLen) {
      response.add(Uint8List.sublistView(session.cachedHeadBytes, start, end + 1));
      await response.close();
      return;
    }

    var cursor = start;
    if (cursor < cachedLen) {
      try {
        response.add(
          Uint8List.sublistView(session.cachedHeadBytes, cursor, cachedLen),
        );
      } on Object {
        return;
      }
      cursor = cachedLen;
    }

    // 2. 剩余区间直接向上游发起 Range 流式拉取，边收边解密吐给播放器
    final forwardHeaders = <String, dynamic>{
      ...entry.headers,
      HttpHeaders.rangeHeader: 'bytes=$cursor-$end',
    };

    final Response<ResponseBody> upstream;
    try {
      upstream = await _dio.request<ResponseBody>(
        entry.targetUrl,
        options: Options(
          method: 'GET',
          headers: forwardHeaders,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
    } on DioException {
      try {
        await response.close();
      } on Object {
        // 忽略客户端提前断开
      }
      return;
    }

    final status = upstream.statusCode ?? HttpStatus.badGateway;
    final upstreamBody = upstream.data;
    if (upstreamBody == null || status < 200 || status >= 300) {
      try {
        await response.close();
      } on Object {
        // 忽略已写出响应头的关闭异常
      }
      return;
    }

    // 兼容部分上游忽略 Range 直接返回 200 全文件的情况
    var upstreamPos = status == HttpStatus.partialContent
        ? (_parseContentRangeStart(
              upstream.headers.value(HttpHeaders.contentRangeHeader),
            ) ??
            cursor)
        : 0;

    try {
      await for (final chunk in upstreamBody.stream) {
        if (chunk.isEmpty) continue;
        final chunkStart = upstreamPos;
        final chunkEnd = chunkStart + chunk.length;
        upstreamPos = chunkEnd;

        if (chunkEnd <= cursor) continue;
        if (chunkStart > end) break;

        final takeStart = cursor > chunkStart ? cursor - chunkStart : 0;
        final takeEnd = (end + 1) < chunkEnd ? (end + 1) - chunkStart : chunk.length;
        if (takeEnd <= takeStart) continue;

        final filePos = chunkStart + takeStart;
        final slice = (takeStart == 0 && takeEnd == chunk.length)
            ? chunk
            : Uint8List.sublistView(chunk, takeStart, takeEnd);
        final decrypted = session.plan.decryptSliceCopy(filePos, slice);
        response.add(decrypted);
        cursor = filePos + decrypted.length;
        if (cursor > end) break;
      }
      await response.close();
    } on Object {
      // 播放器 seek 或关闭时可能主动断开连接，静默结束即可
    }
  }

  Future<_Mp4CencStreamSession> _getOrInitCencSession(
    _ProxyTokenEntry entry,
  ) {
    final existing = _cencSessions[entry.token];
    if (existing != null) {
      return Future<_Mp4CencStreamSession>.value(existing);
    }
    final inflight = _cencInitInflight[entry.token];
    if (inflight != null) {
      return inflight;
    }

    final task = _initCencSession(entry).then((session) {
      if (_cencSessions.length >= _maxCencSessionCount) {
        _cencSessions.remove(_cencSessions.keys.first);
      }
      _cencSessions[entry.token] = session;
      return session;
    }).whenComplete(() {
      _cencInitInflight.remove(entry.token);
    });
    _cencInitInflight[entry.token] = task;
    return task;
  }

  Future<_Mp4CencStreamSession> _initCencSession(_ProxyTokenEntry entry) async {
    final key16 = Mp4CencDecryptor.parseKey(entry.decrypt?.key);

    // 1. 拉取首段探测块获取总文件长度与顶层盒布局
    final probe = await _fetchUpstreamRangeBytes(
      entry,
      start: 0,
      end: _cencProbeChunkSize - 1,
    );
    final probeBytes = probe.bytes;
    final totalLength = probe.totalLength;
    if (totalLength <= 0 || !Mp4CencDecryptor.isValidMp4Head(probeBytes)) {
      throw const FormatException('上游响应不是有效的 MP4 视频头');
    }

    // 2. 定位并提取完整 moov 盒（兼容 moov 前置、大 moov 以及 moov 后置三种布局）
    var loc = Mp4CencDecryptor.locateMoov(
      probeBytes,
      sliceFileOffset: 0,
      totalFileLength: totalLength,
    );

    Uint8List? moovBytes;
    int? moovOffset;

    if (loc.found && loc.moovOffset != null && loc.moovSize != null) {
      moovOffset = loc.moovOffset!;
      final moovEnd = moovOffset + loc.moovSize!;
      if (moovEnd <= probeBytes.length) {
        moovBytes = Uint8List.sublistView(probeBytes, moovOffset, moovEnd);
      } else {
        final fetched = await _fetchUpstreamRangeBytes(
          entry,
          start: moovOffset,
          end: moovEnd - 1,
        );
        moovBytes = fetched.bytes;
      }
    } else {
      var scanOffset = loc.nextScanOffset;
      for (var hop = 0; hop < 8 && scanOffset != null && scanOffset < totalLength; hop++) {
        final scanEnd = min(scanOffset + _cencProbeChunkSize - 1, totalLength - 1);
        final fetched = await _fetchUpstreamRangeBytes(
          entry,
          start: scanOffset,
          end: scanEnd,
        );
        loc = Mp4CencDecryptor.locateMoov(
          fetched.bytes,
          sliceFileOffset: scanOffset,
          totalFileLength: totalLength,
        );
        if (loc.found && loc.moovOffset != null && loc.moovSize != null) {
          moovOffset = loc.moovOffset!;
          final moovSize = loc.moovSize!;
          final localStart = moovOffset - scanOffset;
          if (localStart >= 0 && localStart + moovSize <= fetched.bytes.length) {
            moovBytes = Uint8List.sublistView(
              fetched.bytes,
              localStart,
              localStart + moovSize,
            );
          } else {
            final fullMoov = await _fetchUpstreamRangeBytes(
              entry,
              start: moovOffset,
              end: moovOffset + moovSize - 1,
            );
            moovBytes = fullMoov.bytes;
          }
          break;
        }
        if (loc.nextScanOffset == null || loc.nextScanOffset! <= scanOffset) {
          break;
        }
        scanOffset = loc.nextScanOffset;
      }
    }

    if (moovBytes == null || moovOffset == null) {
      throw const FormatException('未能从上游 MP4 定位到 moov 盒');
    }

    final isFullFile = probeBytes.length == totalLength;
    final plan = Mp4CencDecryptor.parseMoov(
      moovBytes: moovBytes,
      moovOffset: moovOffset,
      key16: key16,
      fullFileBytes: isFullFile ? probeBytes : null,
    );

    // 预解密首段缓存，确保播放器首帧探测零额外网络请求
    final cachedHeadBytes = plan.decryptSliceCopy(0, probeBytes);

    final rawType = probe.contentType.trim();
    final contentType =
        (rawType.isEmpty || rawType.toLowerCase() == 'application/octet-stream')
            ? 'video/mp4'
            : rawType;

    return _Mp4CencStreamSession(
      totalLength: totalLength,
      contentType: contentType,
      plan: plan,
      cachedHeadBytes: cachedHeadBytes,
    );
  }

  Future<({Uint8List bytes, int totalLength, String contentType})>
      _fetchUpstreamRangeBytes(
    _ProxyTokenEntry entry, {
    required int start,
    required int end,
  }) async {
    final forwardHeaders = <String, dynamic>{
      ...entry.headers,
      HttpHeaders.rangeHeader: 'bytes=$start-$end',
    };
    final resp = await _dio.request<ResponseBody>(
      entry.targetUrl,
      options: Options(
        method: 'GET',
        headers: forwardHeaders,
        responseType: ResponseType.stream,
        validateStatus: (_) => true,
      ),
    );
    final status = resp.statusCode ?? HttpStatus.badGateway;
    final body = resp.data;
    if (body == null || status < 200 || status >= 300) {
      throw _UpstreamStatusException(status);
    }
    final rawBytes = await _collectBytes(body.stream);
    final contentType = resp.headers.value(HttpHeaders.contentTypeHeader) ?? '';

    int totalLength;
    if (status == HttpStatus.partialContent) {
      totalLength =
          _parseContentRangeTotal(
            resp.headers.value(HttpHeaders.contentRangeHeader),
          ) ??
          rawBytes.length;
      return (bytes: rawBytes, totalLength: totalLength, contentType: contentType);
    }

    // 上游返回 200（忽略了 Range）时，裁剪出目标区间
    totalLength = rawBytes.length;
    final clampedStart = start.clamp(0, rawBytes.length);
    final clampedEnd = min(end + 1, rawBytes.length);
    final sliced = (clampedStart == 0 && clampedEnd == rawBytes.length)
        ? rawBytes
        : Uint8List.sublistView(rawBytes, clampedStart, clampedEnd);
    return (bytes: sliced, totalLength: totalLength, contentType: contentType);
  }

  int? _parseContentRangeTotal(String? header) {
    if (header == null || header.isEmpty) return null;
    final match = _contentRangePattern.firstMatch(header.trim());
    if (match == null) return null;
    final totalStr = match.group(3);
    if (totalStr == null || totalStr == '*') return null;
    return int.tryParse(totalStr);
  }

  int? _parseContentRangeStart(String? header) {
    if (header == null || header.isEmpty) return null;
    final match = _contentRangePattern.firstMatch(header.trim());
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }

  Future<void> _pruneEmptyDirectories(Directory dir) async {
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is Directory) {
        await _pruneEmptyDirectories(entity);
        try {
          if (await entity.list(followLinks: false).isEmpty) {
            await entity.delete();
          }
        } on FileSystemException {
          // 忽略并发删除竞争
        }
      }
    }
  }
}

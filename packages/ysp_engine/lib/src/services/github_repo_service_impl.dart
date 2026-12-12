import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../contracts/github_repo_service.dart';

/// GitHub 源仓库拉取、镜像加速容灾、SHA-256 校验与 Release 更新检查实现。
class GitHubRepoServiceImpl implements GitHubRepoService {
  GitHubRepoServiceImpl({
    Dio? dio,
    List<String> defaultMirrors = const [],
    String probeTargetUrl =
        'https://raw.githubusercontent.com/octocat/Spoon-Knife/main/README.md',
    String defaultUserAgent = 'YuanSP-Client/2.0',
    String? Function()? authTokenProvider,
    Set<String> extraTrustedAuthHosts = const {},
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 20),
                followRedirects: true,
                maxRedirects: 5,
              ),
            ),
        _ownsDio = dio == null,
        _defaultMirrors = defaultMirrors,
        _probeTargetUrl = probeTargetUrl,
        _defaultUserAgent = defaultUserAgent,
        _authTokenProvider = authTokenProvider,
        _extraTrustedAuthHosts = extraTrustedAuthHosts
            .map((h) => h.trim().toLowerCase())
            .where((h) => h.isNotEmpty)
            .toSet();

  static const Set<String> _githubHosts = {
    'raw.githubusercontent.com',
    'github.com',
    'gist.githubusercontent.com',
    'api.github.com',
    'codeload.github.com',
    'objects.githubusercontent.com',
  };

  final Dio _dio;
  final bool _ownsDio;
  final List<String> _defaultMirrors;
  final String _probeTargetUrl;
  final String _defaultUserAgent;
  final String? Function()? _authTokenProvider;
  final Set<String> _extraTrustedAuthHosts;

  /// 将 `github.com/<owner>/<repo>/blob/<ref>/<path>` 自动规范化为 raw 直链。
  static String normalizeGitHubRawUrl(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.toLowerCase() != 'github.com') {
      return trimmed;
    }
    final segments = uri.pathSegments;
    if (segments.length >= 5 && segments[2] == 'blob') {
      final owner = segments[0];
      final repo = segments[1];
      final rest = segments.sublist(3).join('/');
      return 'https://raw.githubusercontent.com/$owner/$repo/$rest';
    }
    return trimmed;
  }

  /// 判断目标 URL 是否为官方 GitHub HTTPS 域（仅官方域允许附带 GitHub PAT 令牌）。
  static bool isOfficialGitHubUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      return false;
    }
    return _githubHosts.contains(uri.host.toLowerCase());
  }

  bool _canAttachAuthToken(String candidateUrl) {
    if (isOfficialGitHubUrl(candidateUrl)) {
      return true;
    }
    if (_extraTrustedAuthHosts.isEmpty) {
      return false;
    }
    final uri = Uri.tryParse(candidateUrl.trim());
    final host = uri?.host.toLowerCase() ?? '';
    return host.isNotEmpty && _extraTrustedAuthHosts.contains(host);
  }

  /// 将 GitHub 原始 URL 转换为镜像加速地址。
  ///
  /// 支持以下镜像格式：
  /// 1. 含 `{url}` 占位符模板（直接替换为目标地址）；
  /// 2. 标准前缀模式（如 `https://mirror.ghproxy.com/`），对 GitHub 域拼接完整 URL。
  static String applyMirror(
    String targetUrl,
    String mirrorPrefix, {
    bool forceMirror = false,
  }) {
    final trimmedTarget = targetUrl.trim();
    final trimmedMirror = mirrorPrefix.trim();
    if (trimmedTarget.isEmpty || trimmedMirror.isEmpty) {
      return trimmedTarget;
    }

    if (trimmedMirror.contains('{url}')) {
      return trimmedMirror.replaceAll('{url}', trimmedTarget);
    }

    final uri = Uri.tryParse(trimmedTarget);
    final host = uri?.host.toLowerCase() ?? '';
    if (!forceMirror && !_githubHosts.contains(host)) {
      return trimmedTarget;
    }

    final prefix =
        trimmedMirror.endsWith('/') ? trimmedMirror : '$trimmedMirror/';
    return '$prefix$trimmedTarget';
  }

  /// 按镜像列表与直连兜底顺序构造去重后的候选访问 URL 列表。
  ///
  /// 当 [preferDirect] 为 true（例如已配置私有仓库访问令牌时），优先直连原地址，
  /// 避免公共镜像代理无法访问私有仓库或拖慢容灾。
  static List<String> buildCandidateUrls(
    String targetUrl,
    List<String> mirrors, {
    bool preferDirect = false,
  }) {
    final candidates = <String>[];
    final seen = <String>{};

    void addUrl(String candidate) {
      if (candidate.isNotEmpty && seen.add(candidate)) {
        candidates.add(candidate);
      }
    }

    if (preferDirect) {
      addUrl(targetUrl);
    }

    for (final mirror in mirrors) {
      final cleaned = mirror.trim();
      if (cleaned.isEmpty) {
        addUrl(targetUrl);
      } else {
        addUrl(applyMirror(targetUrl, cleaned));
      }
    }

    // 始终保留直连原地址作为最终容灾回退
    addUrl(targetUrl);
    return candidates;
  }

  @override
  Future<RepositoryManifest> fetchRepository(
    String url, {
    List<String> mirrors = const [],
    String? authToken,
  }) async {
    final normalizedUrl = normalizeGitHubRawUrl(url);
    final effectiveMirrors = mirrors.isNotEmpty ? mirrors : _defaultMirrors;
    final rawText = await _fetchWithFailover(
      normalizedUrl,
      mirrors: effectiveMirrors,
      authToken: authToken,
    );

    final dynamic decoded;
    try {
      decoded = jsonDecode(rawText);
    } on FormatException catch (e) {
      throw YspException(
        YspErrorCode.schemaInvalid,
        '仓库索引 JSON 格式无效: ${e.message}',
        cause: e,
      );
    }
    if (decoded is! Map) {
      throw const YspException(
        YspErrorCode.schemaInvalid,
        '仓库索引根节点必须为 JSON 对象',
      );
    }

    final parsed = RepositoryManifest.fromJson(JsonHelpers.asMap(decoded));
    final baseUri = Uri.tryParse(normalizedUrl);

    // 将相对源清单地址解析为基于索引文件的绝对 URL
    final normalizedSources = parsed.sources.map((entry) {
      final resolvedUrl = _resolveRelativeUrl(entry.url, baseUri);
      final resolvedIcon = entry.icon != null
          ? _resolveRelativeUrl(entry.icon!, baseUri)
          : null;
      return RepositorySourceEntry(
        id: entry.id,
        name: entry.name,
        version: entry.version,
        engineType: entry.engineType,
        url: resolvedUrl,
        sha256: entry.sha256,
        icon: resolvedIcon,
        description: entry.description,
        tags: entry.tags,
        nsfw: entry.nsfw,
        capabilities: entry.capabilities,
        minAppVersion: entry.minAppVersion,
      );
    }).toList(growable: false);

    final normalizedRepo = RepositoryManifest(
      id: parsed.id,
      name: parsed.name,
      description: parsed.description,
      author: parsed.author,
      homepage: parsed.homepage,
      updatedAt: parsed.updatedAt,
      mirrors: parsed.mirrors,
      sources: normalizedSources,
    );

    final validation = ManifestValidator.validateRepository(normalizedRepo);
    if (!validation.isValid) {
      throw YspException(
        YspErrorCode.schemaInvalid,
        validation.errors.join('；'),
      );
    }

    return normalizedRepo;
  }

  @override
  Future<SourceManifest> fetchSourceContent(
    RepositorySourceEntry entry, {
    String? baseRepoUrl,
    List<String> mirrors = const [],
    bool verifySha256 = true,
    String? authToken,
  }) async {
    final baseUri = baseRepoUrl != null
        ? Uri.tryParse(normalizeGitHubRawUrl(baseRepoUrl))
        : null;
    final targetUrl =
        normalizeGitHubRawUrl(_resolveRelativeUrl(entry.url, baseUri));
    final effectiveMirrors = mirrors.isNotEmpty ? mirrors : _defaultMirrors;

    final rawText = await _fetchWithFailover(
      targetUrl,
      mirrors: effectiveMirrors,
      authToken: authToken,
    );

    final expectedSha = entry.sha256?.trim();
    if (verifySha256 && expectedSha != null && expectedSha.isNotEmpty) {
      if (!ManifestValidator.verifySha256Text(
        content: rawText,
        expectedSha256: expectedSha,
      )) {
        throw YspException(
          YspErrorCode.checksumMismatch,
          '源 ${entry.name} (${entry.id}) SHA-256 校验未通过',
          sourceId: entry.id,
        );
      }
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(rawText);
    } on FormatException catch (e) {
      throw YspException(
        YspErrorCode.schemaInvalid,
        '源清单 JSON 解析失败: ${e.message}',
        sourceId: entry.id,
        cause: e,
      );
    }
    if (decoded is! Map) {
      throw YspException(
        YspErrorCode.schemaInvalid,
        '源清单必须是 JSON 对象',
        sourceId: entry.id,
      );
    }

    final manifest = SourceManifest.fromJson(JsonHelpers.asMap(decoded));
    final validation = ManifestValidator.validateSource(manifest);
    if (!validation.isValid) {
      throw YspException(
        YspErrorCode.schemaInvalid,
        validation.errors.join('；'),
        sourceId: manifest.id.isEmpty ? entry.id : manifest.id,
      );
    }

    return manifest;
  }

  @override
  Future<GitHubReleaseInfo?> checkLatestRelease(
    String ownerRepo,
    String currentVersion, {
    List<String> mirrors = const [],
    String? authToken,
  }) async {
    final cleanedRepo = ownerRepo.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    if (cleanedRepo.isEmpty || !cleanedRepo.contains('/')) {
      return null;
    }

    final apiUrl = 'https://api.github.com/repos/$cleanedRepo/releases/latest';
    final effectiveMirrors = mirrors.isNotEmpty ? mirrors : _defaultMirrors;
    final String rawText;
    try {
      rawText = await _fetchWithFailover(
        apiUrl,
        mirrors: effectiveMirrors,
        extraHeaders: const {'Accept': 'application/vnd.github+json'},
        allowNotFoundNull: true,
        authToken: authToken,
      );
    } on YspException catch (e) {
      if (e.code == YspErrorCode.notFound) return null;
      rethrow;
    }

    if (rawText.trim().isEmpty) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(rawText);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;

    final map = JsonHelpers.asMap(decoded);
    final tagName = JsonHelpers.asString(map['tag_name']);
    if (tagName.isEmpty) return null;

    final normalizedVer =
        tagName.startsWith('v') || tagName.startsWith('V')
            ? tagName.substring(1)
            : tagName;
    if (!SemVer.hasUpdate(current: currentVersion, candidate: normalizedVer)) {
      return null;
    }

    final assets = <GitHubReleaseAsset>[];
    final rawAssets = map['assets'];
    if (rawAssets is List) {
      for (final asset in rawAssets) {
        if (asset is! Map) continue;
        final am = JsonHelpers.asMap(asset);
        final dlUrl = JsonHelpers.asString(am['browser_download_url']);
        if (dlUrl.isEmpty) continue;
        assets.add(
          GitHubReleaseAsset(
            name: JsonHelpers.asString(am['name'], fallback: 'package'),
            downloadUrl: dlUrl,
            sizeBytes: JsonHelpers.asInt(am['size']),
          ),
        );
      }
    }

    return GitHubReleaseInfo(
      tagName: tagName,
      version: normalizedVer,
      htmlUrl: JsonHelpers.asString(map['html_url']),
      title: JsonHelpers.asString(map['name'], fallback: tagName),
      releaseNotes: JsonHelpers.asString(map['body']),
      publishedAt: JsonHelpers.asNullableString(map['published_at']),
      assets: assets,
    );
  }

  @override
  Future<int?> probeMirrorLatency(String mirrorPrefix) async {
    final target = mirrorPrefix.trim().isEmpty
        ? _probeTargetUrl
        : applyMirror(_probeTargetUrl, mirrorPrefix, forceMirror: true);
    final sw = Stopwatch()..start();
    try {
      final resp = await _dio.get<List<int>>(
        target,
        options: Options(
          headers: {'User-Agent': _defaultUserAgent},
          sendTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
          responseType: ResponseType.bytes,
          validateStatus: (_) => true,
        ),
      );
      sw.stop();
      final status = resp.statusCode ?? 0;
      if (status >= 200 && status < 500) {
        return sw.elapsedMilliseconds;
      }
      return null;
    } on Object {
      return null;
    }
  }

  /// 释放内部持有的 HTTP 客户端。
  void dispose() {
    if (_ownsDio) {
      _dio.close(force: true);
    }
  }

  Future<String> _fetchWithFailover(
    String targetUrl, {
    required List<String> mirrors,
    Map<String, String> extraHeaders = const {},
    bool allowNotFoundNull = false,
    String? authToken,
  }) async {
    final resolvedToken = (authToken ?? _authTokenProvider?.call() ?? '').trim();
    final preferDirect =
        resolvedToken.isNotEmpty && _canAttachAuthToken(targetUrl);
    final candidates = buildCandidateUrls(
      targetUrl,
      mirrors,
      preferDirect: preferDirect,
    );
    Object? lastError;
    var hasTimeout = false;
    var lastStatusCode = 0;

    for (final candidate in candidates) {
      try {
        final headers = <String, String>{
          'User-Agent': _defaultUserAgent,
          ...extraHeaders,
        };
        // 安全约束：绝不向第三方公开镜像站发送 GitHub PAT，仅对直连可信 GitHub 域附带认证头
        if (resolvedToken.isNotEmpty &&
            candidate == targetUrl &&
            _canAttachAuthToken(candidate)) {
          headers['Authorization'] = 'Bearer $resolvedToken';
        }
        final resp = await _dio.get<String>(
          candidate,
          options: Options(
            headers: headers,
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
          ),
        );
        final status = resp.statusCode ?? 0;
        lastStatusCode = status;
        if (status >= 200 && status < 300) {
          return resp.data ?? '';
        }
        if (allowNotFoundNull && status == 404) {
          throw const YspException(YspErrorCode.notFound, '目标资源不存在 (404)');
        }
      } on YspException catch (e) {
        if (allowNotFoundNull && e.code == YspErrorCode.notFound) {
          rethrow;
        }
        lastError = e;
      } on DioException catch (e) {
        lastError = e;
        if (e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.sendTimeout) {
          hasTimeout = true;
        }
      } on Object catch (e) {
        lastError = e;
      }
    }

    if (hasTimeout) {
      throw YspException(
        YspErrorCode.networkTimeout,
        '请求 GitHub 资源超时，所有候选镜像均未响应: $targetUrl',
        cause: lastError,
      );
    }
    if (lastStatusCode == 401 || lastStatusCode == 403) {
      throw YspException(
        YspErrorCode.networkUnreachable,
        '访问远程资源鉴权失败 (HTTP $lastStatusCode)，请检查 GitHub Token 权限: $targetUrl',
        cause: lastError,
      );
    }
    throw YspException(
      YspErrorCode.networkUnreachable,
      '无法获取远程资源 (HTTP $lastStatusCode): $targetUrl',
      cause: lastError,
    );
  }

  String _resolveRelativeUrl(String rawUrl, Uri? baseUri) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (baseUri == null) return trimmed;
    return baseUri.resolve(trimmed).toString();
  }
}

import 'package:ysp_protocol/ysp_protocol.dart';

/// GitHub Release 更新信息模型。
class GitHubReleaseInfo {
  const GitHubReleaseInfo({
    required this.tagName,
    required this.version,
    required this.htmlUrl,
    this.title = '',
    this.releaseNotes = '',
    this.publishedAt,
    this.assets = const [],
  });

  /// 标签名（如 v2.0.1）。
  final String tagName;

  /// 规范化版本号（如 2.0.1）。
  final String version;

  /// Release 网页链接。
  final String htmlUrl;

  /// 发布标题。
  final String title;

  /// Markdown 更新说明。
  final String releaseNotes;

  /// 发布时间。
  final String? publishedAt;

  /// 附带的安装包资产列表。
  final List<GitHubReleaseAsset> assets;
}

/// GitHub Release 单个附件资产。
class GitHubReleaseAsset {
  const GitHubReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });

  /// 文件名（如 app-arm64-v8a-release.apk）。
  final String name;

  /// 原始下载地址。
  final String downloadUrl;

  /// 文件大小（字节）。
  final int sizeBytes;
}

/// GitHub 源仓库拉取、镜像容灾与软件更新检查服务契约。
abstract class GitHubRepoService {
  /// 拉取并解析远程源仓库索引文件（自动使用镜像列表轮询容灾，支持可选 GitHub 私有仓库令牌）。
  Future<RepositoryManifest> fetchRepository(
    String url, {
    List<String> mirrors = const [],
    String? authToken,
  });

  /// 拉取单个源完整清单并执行可选的 SHA-256 完整性校验。
  Future<SourceManifest> fetchSourceContent(
    RepositorySourceEntry entry, {
    String? baseRepoUrl,
    List<String> mirrors = const [],
    bool verifySha256 = true,
    String? authToken,
  });

  /// 查询指定 GitHub 仓库（如 owner/repo）的最新 Release 并与当前版本比较。
  Future<GitHubReleaseInfo?> checkLatestRelease(
    String ownerRepo,
    String currentVersion, {
    List<String> mirrors = const [],
    String? authToken,
  });

  /// 探测单个镜像加速前缀的往返延迟（毫秒）；失败返回 null。
  Future<int?> probeMirrorLatency(String mirrorPrefix);
}

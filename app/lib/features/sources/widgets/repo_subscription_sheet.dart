import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/series_design_system.dart';

/// 弹出远程源仓库订阅管理面板（支持公开与私有 GitHub 源仓库）。
Future<void> showRepoSubscriptionSheet(BuildContext context) {
  return showAdaptiveSheetOrDialog<void>(
    context: context,
    maxWidth: 620,
    transparentMobileSheet: true,
    builder: (_) => const RepoSubscriptionSheet(),
  );
}

/// 远程 YSP-v2 源仓库订阅、令牌配置与一键安装/更新面板。
class RepoSubscriptionSheet extends ConsumerStatefulWidget {
  const RepoSubscriptionSheet({super.key});

  @override
  ConsumerState<RepoSubscriptionSheet> createState() =>
      _RepoSubscriptionSheetState();
}

class _RepoSubscriptionSheetState extends ConsumerState<RepoSubscriptionSheet> {
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();

  bool _tokenInitialized = false;
  bool _obscureToken = true;
  bool _showTokenEditor = false;
  bool _subscribing = false;
  bool _installingAll = false;
  String? _syncingRepoUrl;
  String? _installingSourceId;
  String? _errorText;
  String? _statusText;

  /// 已拉取到内存中的仓库清单缓存（key 为规范化后的仓库索引 URL）。
  final Map<String, RepositoryManifest> _loadedRepos = {};
  String? _selectedRepoUrl;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  List<String> _effectiveMirrors(List<String> repoMirrors) {
    final settings = ref.read(appSettingsProvider).value;
    final list = <String>[];
    if (settings != null) {
      if (settings.githubMirrorPrefix.trim().isNotEmpty) {
        list.add(settings.githubMirrorPrefix.trim());
      }
      list.addAll(settings.customMirrors);
    }
    list.addAll(repoMirrors);
    return list.where((e) => e.trim().isNotEmpty).toList(growable: false);
  }

  Future<void> _saveToken() async {
    final token = _tokenCtrl.text.trim();
    await ref.read(appSettingsProvider.notifier).updateSettings(
          (s) => s.copyWith(githubToken: token),
        );
    if (!mounted) return;
    setState(() {
      _showTokenEditor = false;
      _errorText = null;
      _statusText = token.isEmpty ? '已清除 GitHub 访问令牌' : 'GitHub 访问令牌已保存到本地';
    });
  }

  Future<void> _subscribeAndSync(String rawUrl) async {
    final normalized = GitHubRepoServiceImpl.normalizeGitHubRawUrl(rawUrl);
    if (normalized.isEmpty ||
        (!normalized.startsWith('http://') &&
            !normalized.startsWith('https://'))) {
      setState(() {
        _errorText = '请输入有效的仓库索引地址（https://.../registry/index.json）';
      });
      return;
    }

    setState(() {
      _errorText = null;
      _statusText = null;
      _subscribing = true;
      _syncingRepoUrl = normalized;
    });

    try {
      final service = ref.read(githubRepoServiceProvider);
      final manifest = await service.fetchRepository(
        normalized,
        mirrors: _effectiveMirrors(const []),
      );
      final db = ref.read(appDatabaseProvider);
      await db.upsertSubscribedRepo(
        SubscribedReposCompanion(
          url: drift.Value(normalized),
          repoId: drift.Value(manifest.id),
          name: drift.Value(manifest.name),
          description: drift.Value(manifest.description),
          mirrorsJson: drift.Value(jsonEncode(manifest.mirrors)),
          sourceCount: drift.Value(manifest.sources.length),
          enabled: const drift.Value(true),
          lastSyncedAt: drift.Value(DateTime.now()),
        ),
      );
      if (!mounted) return;
      setState(() {
        _loadedRepos[normalized] = manifest;
        _selectedRepoUrl = normalized;
        _urlCtrl.clear();
        _statusText =
            '已同步「${manifest.name}」（共 ${manifest.sources.length} 个视频源）';
      });
    } catch (e) {
      if (!mounted) return;
      final hasToken =
          (ref.read(appSettingsProvider).value?.githubToken ?? '')
              .trim()
              .isNotEmpty;
      final hint = !hasToken &&
              GitHubRepoServiceImpl.isOfficialGitHubUrl(normalized)
          ? '\n若这是私有仓库，请先在上方填写 GitHub Token（PAT）后重试。'
          : '';
      setState(() {
        _errorText = '同步仓库失败：$e$hint';
      });
    } finally {
      if (mounted) {
        setState(() {
          _subscribing = false;
          _syncingRepoUrl = null;
        });
      }
    }
  }

  Future<void> _installOrUpdateSource(
    String repoUrl,
    RepositoryManifest repo,
    RepositorySourceEntry entry, {
    bool silentSuccess = false,
  }) async {
    setState(() {
      _errorText = null;
      _installingSourceId = entry.id;
    });
    try {
      final service = ref.read(githubRepoServiceProvider);
      final manifest = await service.fetchSourceContent(
        entry,
        baseRepoUrl: repoUrl,
        mirrors: _effectiveMirrors(repo.mirrors),
        verifySha256: true,
      );
      final rawJson = jsonEncode(manifest.toJson());
      final sha = ManifestValidator.computeSha256Text(rawJson);
      final db = ref.read(appDatabaseProvider);
      final existing = await db.getAllInstalledSources();
      InstalledSource? prev;
      for (final s in existing) {
        if (s.id == manifest.id) {
          prev = s;
          break;
        }
      }
      final now = DateTime.now();
      await db.upsertInstalledSource(
        InstalledSourcesCompanion(
          id: drift.Value(manifest.id),
          name: drift.Value(manifest.name),
          version: drift.Value(manifest.version),
          engineType: drift.Value(manifest.engineType.name),
          manifestJson: drift.Value(rawJson),
          repoUrl: drift.Value(repoUrl),
          sha256: drift.Value(entry.sha256 ?? sha),
          enabled: drift.Value(prev?.enabled ?? true),
          isHidden: drift.Value(prev?.isHidden ?? false),
          sortOrder: drift.Value(prev?.sortOrder ?? 0),
          installedAt: drift.Value(prev?.installedAt ?? now),
          updatedAt: drift.Value(now),
        ),
      );
      if (ref.read(activeSourceIdProvider) == null) {
        ref.read(activeSourceIdProvider.notifier).select(manifest.id);
      }
      if (!mounted) return;
      if (!silentSuccess) {
        setState(() {
          _statusText =
              '已${prev == null ? '安装' : '更新'}「${manifest.name}」v${manifest.version}';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = '安装「${entry.name}」失败：$e';
      });
      rethrow;
    } finally {
      if (mounted) {
        setState(() => _installingSourceId = null);
      }
    }
  }

  Future<void> _installAllInRepo(
    String repoUrl,
    RepositoryManifest repo,
  ) async {
    setState(() {
      _installingAll = true;
      _errorText = null;
      _statusText = null;
    });
    var ok = 0;
    try {
      for (final entry in repo.sources) {
        await _installOrUpdateSource(
          repoUrl,
          repo,
          entry,
          silentSuccess: true,
        );
        ok++;
      }
      if (!mounted) return;
      setState(() {
        _statusText = '已完成同步，共同步安装/更新 $ok 个视频源';
      });
    } catch (_) {
      // 错误信息已由 _installOrUpdateSource 展示
    } finally {
      if (mounted) {
        setState(() => _installingAll = false);
      }
    }
  }

  Future<void> _deleteRepo(SubscribedRepo repo) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除仓库订阅'),
        content: Text('确定移除仓库「${repo.name}」吗？（不会删除已安装的视频源）'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(appDatabaseProvider).deleteSubscribedRepo(repo.url);
    if (!mounted) return;
    setState(() {
      _loadedRepos.remove(repo.url);
      if (_selectedRepoUrl == repo.url) {
        _selectedRepoUrl = null;
      }
      _statusText = '已移除订阅「${repo.name}」';
    });
  }

  String _formatSyncTime(DateTime dt) {
    final local = dt.toLocal();
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final settings = ref.watch(appSettingsProvider).value;
    final savedToken = (settings?.githubToken ?? '').trim();
    if (!_tokenInitialized && settings != null) {
      _tokenInitialized = true;
      _tokenCtrl.text = savedToken;
    }

    final repos = ref.watch(subscribedReposProvider).value ?? const [];
    final installedList =
        ref.watch(allInstalledSourcesProvider).value ?? const [];
    final installedById = {
      for (final item in installedList) item.manifest.id: item,
    };
    final activeRepo =
        _selectedRepoUrl != null ? _loadedRepos[_selectedRepoUrl!] : null;

    final desktop = isDesktopViewport(context);
    final isDark = theme.brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(bottom: desktop ? 0 : bottomInset),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        decoration: BoxDecoration(
          color: isDark
              ? AppTheme.netflixSurface
              : theme.colorScheme.surfaceContainerLowest,
          borderRadius: desktop
              ? BorderRadius.zero
              : const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!desktop) ...[
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colors.mutedSurface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.cloud_sync_rounded,
                        size: 20,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '订阅源仓库',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '拉取 YSP-v2 索引并校验 SHA-256（支持私有仓库）',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.subtleText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.cardBorder),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                  children: [
                    // 1. GitHub 私有仓库令牌折叠卡
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.mutedSurface.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: colors.cardBorder,
                          width: 0.75,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                savedToken.isNotEmpty
                                    ? Icons.verified_user_outlined
                                    : Icons.key_outlined,
                                size: 17,
                                color: savedToken.isNotEmpty
                                    ? const Color(0xFF16A34A)
                                    : colors.subtleText,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  savedToken.isNotEmpty
                                      ? 'GitHub 私有仓库令牌：已配置'
                                      : 'GitHub 私有仓库令牌（可选）',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () {
                                  setState(
                                    () => _showTokenEditor = !_showTokenEditor,
                                  );
                                },
                                child: Text(
                                  _showTokenEditor
                                      ? '收起'
                                      : (savedToken.isNotEmpty ? '修改' : '配置'),
                                ),
                              ),
                            ],
                          ),
                          if (_showTokenEditor) ...[
                            const SizedBox(height: 8),
                            TextField(
                              controller: _tokenCtrl,
                              obscureText: _obscureToken,
                              decoration: InputDecoration(
                                labelText: 'GitHub Token (PAT)',
                                hintText: 'github_pat_... 或 ghp_...',
                                isDense: true,
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                  onPressed: () {
                                    setState(
                                      () => _obscureToken = !_obscureToken,
                                    );
                                  },
                                  icon: Icon(
                                    _obscureToken
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    size: 18,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '仅在直连官方 GitHub 域名时通过 Authorization 请求头发送，绝不传给第三方镜像代理。建议创建 Fine-grained PAT（仅授予目标仓库 Contents: Read-only 权限）。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.subtleText,
                                fontSize: 11.5,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (savedToken.isNotEmpty)
                                  TextButton(
                                    onPressed: () {
                                      _tokenCtrl.clear();
                                      _saveToken();
                                    },
                                    child: const Text('清除令牌'),
                                  ),
                                const SizedBox(width: 8),
                                FilledButton.tonal(
                                  onPressed: _saveToken,
                                  child: const Text('保存令牌'),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // 2. 订阅新仓库地址输入
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _urlCtrl,
                            decoration: const InputDecoration(
                              labelText: '仓库索引地址',
                              hintText:
                                  'https://raw.githubusercontent.com/.../registry/index.json',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: (_) {
                              if (!_subscribing) {
                                _subscribeAndSync(_urlCtrl.text);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 48,
                          child: FilledButton(
                            onPressed: _subscribing
                                ? null
                                : () => _subscribeAndSync(_urlCtrl.text),
                            child: _subscribing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text('订阅'),
                          ),
                        ),
                      ],
                    ),

                    if (_errorText != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _errorText!,
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],

                    if (_statusText != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer
                              .withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _statusText!,
                          style: TextStyle(
                            color: theme.colorScheme.onSurface,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],

                    // 3. 已订阅仓库列表
                    if (repos.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      Text(
                        '已订阅仓库',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: colors.subtleText,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final repo in repos) ...[
                        _SubscribedRepoCard(
                          repo: repo,
                          isSelected: _selectedRepoUrl == repo.url,
                          isSyncing: _syncingRepoUrl == repo.url,
                          lastSyncedLabel: _formatSyncTime(repo.lastSyncedAt),
                          onSync: () => _subscribeAndSync(repo.url),
                          onSelect: () {
                            if (_loadedRepos.containsKey(repo.url)) {
                              setState(() => _selectedRepoUrl = repo.url);
                            } else {
                              _subscribeAndSync(repo.url);
                            }
                          },
                          onDelete: () => _deleteRepo(repo),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],

                    // 4. 当前选中仓库的视频源清单
                    if (activeRepo != null && _selectedRepoUrl != null) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${activeRepo.name}（${activeRepo.sources.length} 个源）',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (activeRepo.sources.isNotEmpty)
                            FilledButton.tonalIcon(
                              onPressed: _installingAll
                                  ? null
                                  : () => _installAllInRepo(
                                        _selectedRepoUrl!,
                                        activeRepo,
                                      ),
                              icon: _installingAll
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.download_for_offline_outlined,
                                      size: 16,
                                    ),
                              label: const Text('一键全部同步'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      for (final entry in activeRepo.sources) ...[
                        _RepoSourceRow(
                          entry: entry,
                          installed: installedById[entry.id],
                          isInstalling: _installingSourceId == entry.id,
                          onInstall: () => _installOrUpdateSource(
                            _selectedRepoUrl!,
                            activeRepo,
                            entry,
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubscribedRepoCard extends StatelessWidget {
  const _SubscribedRepoCard({
    required this.repo,
    required this.isSelected,
    required this.isSyncing,
    required this.lastSyncedLabel,
    required this.onSync,
    required this.onSelect,
    required this.onDelete,
  });

  final SubscribedRepo repo;
  final bool isSelected;
  final bool isSyncing;
  final String lastSyncedLabel;
  final VoidCallback onSync;
  final VoidCallback onSelect;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return Material(
      color: isSelected
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
          : colors.mutedSurface.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isSelected
              ? theme.colorScheme.primary.withValues(alpha: 0.5)
              : colors.cardBorder,
          width: 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      repo.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${repo.sourceCount} 个源 · 上次同步 $lastSyncedLabel',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.subtleText,
                        fontSize: 11.5,
                      ),
                    ),
                    Text(
                      repo.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.subtleText,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新同步',
                onPressed: isSyncing ? null : onSync,
                icon: isSyncing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 19),
              ),
              IconButton(
                tooltip: '移除订阅',
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 19,
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RepoSourceRow extends StatelessWidget {
  const _RepoSourceRow({
    required this.entry,
    required this.installed,
    required this.isInstalling,
    required this.onInstall,
  });

  final RepositorySourceEntry entry;
  final InstalledSourceEntry? installed;
  final bool isInstalling;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final hasUpdate = installed != null &&
        SemVer.hasUpdate(
          current: installed!.manifest.version,
          candidate: entry.version,
        );
    final actionLabel = installed == null
        ? '安装'
        : hasUpdate
            ? '更新'
            : '重装';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.cardBorder, width: 0.75),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colors.mutedSurface,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'v${entry.version}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: colors.subtleText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (installed != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        hasUpdate
                            ? '当前 v${installed!.manifest.version}'
                            : '已安装',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: hasUpdate
                              ? theme.colorScheme.primary
                              : const Color(0xFF16A34A),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
                if (entry.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    entry.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.subtleText,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.tonal(
            onPressed: isInstalling ? null : onInstall,
            child: isInstalling
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

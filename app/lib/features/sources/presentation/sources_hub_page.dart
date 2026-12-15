import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/series_design_system.dart';
import '../widgets/add_network_source_sheet.dart';
import '../widgets/download_source_scanner_sheet.dart';
import '../widgets/repo_subscription_sheet.dart';

/// 二级「视频源」中心：优先展示 NAS / WebDAV / SMB / FTP / Emby / Jellyfin / Plex / M3U 等正规协议，
/// 将 JS 脚本与 JSON 解析置于底部「高级扩展」中提高使用门槛。
class SourcesHubPage extends ConsumerWidget {
  const SourcesHubPage({super.key});

  Future<void> _openScanner(BuildContext context) async {
    await showAdaptiveSheetOrDialog<String?>(
      context: context,
      maxWidth: 560,
      transparentMobileSheet: true,
      builder: (_) => const DownloadSourceScannerSheet(),
    );
  }

  Future<void> _pickScriptOrJsonFile(
    BuildContext context,
    WidgetRef ref, {
    required List<String> allowedExtensions,
    required String dialogTitle,
  }) async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: dialogTitle,
        type: FileType.custom,
        allowedExtensions: allowedExtensions,
      );
      if (files.isEmpty) return;
      final path = files.first.path;
      if (path == null || path.isEmpty) return;

      final parsed = await ref
          .read(deviceStorageServiceProvider)
          .parseLocalSourceFile(path);
      if (!context.mounted) return;
      await context.push(
        AppRoutePaths.sourcePreview,
        extra: SourceImportPreviewArgs(
          manifest: parsed.manifest,
          rawContent: parsed.rawContent,
          filePath: path,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取配置失败：$e')),
      );
    }
  }

  /// 点击底部高级扩展（JS 脚本 / JSON 解析）时，弹出简洁的本地方式选择面板。
  Future<void> _openAdvancedExtensionSheet(
    BuildContext context,
    WidgetRef ref, {
    required String title,
    required String subtitle,
    required IconData icon,
    required List<String> extensions,
  }) async {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final desktop = isDesktopViewport(context);

    await showAdaptiveSheetOrDialog<void>(
      context: context,
      maxWidth: 440,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!desktop) ...[
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Row(
                mainAxisAlignment:
                    desktop ? MainAxisAlignment.start : MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (desktop)
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.subtleText,
                ),
              ),
              const SizedBox(height: 14),
              ListTile(
                leading: const Icon(Icons.qr_code_scanner_rounded),
                title: const Text('扫描视频源'),
                subtitle: const Text('自动检索本机可用配置'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openScanner(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.folder_open_rounded),
                title: const Text('从本地选择文件'),
                subtitle: Text('支持 ${extensions.map((e) => '.$e').join(' / ')}'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickScriptOrJsonFile(
                    context,
                    ref,
                    allowedExtensions: extensions,
                    dialogTitle: '选择 $title 文件',
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSourceActions(
    BuildContext context,
    WidgetRef ref,
    InstalledSourceEntry entry,
  ) async {
    final db = ref.read(appDatabaseProvider);
    final isHidden = entry.record.isHidden;
    final theme = Theme.of(context);
    final colors = context.appColors;
    final desktop = isDesktopViewport(context);

    await showAdaptiveSheetOrDialog<void>(
      context: context,
      maxWidth: 420,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
                desktop ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
            children: [
              if (!desktop) ...[
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Row(
                mainAxisAlignment:
                    desktop ? MainAxisAlignment.start : MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      entry.manifest.name,
                      textAlign: desktop ? TextAlign.left : TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (desktop)
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                ],
              ),
              if (entry.manifest.description.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  entry.manifest.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.subtleText,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              ListTile(
                leading: const Icon(Icons.play_circle_outline_rounded),
                title: const Text('在首页查看'),
                onTap: () {
                  Navigator.pop(ctx);
                  ref
                      .read(activeSourceIdProvider.notifier)
                      .select(entry.manifest.id);
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go(AppRoutePaths.home);
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.code_rounded),
                title: const Text('查看与编辑配置'),
                onTap: () {
                  Navigator.pop(ctx);
                  context.push(
                    AppRoutePaths.sourcePreview,
                    extra: SourceImportPreviewArgs(
                      manifest: entry.manifest,
                      rawContent: entry.manifest.scriptCode ??
                          entry.record.manifestJson,
                      isExistingSource: true,
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.terminal_rounded),
                title: const Text('运行日志'),
                onTap: () {
                  Navigator.pop(ctx);
                  context.push(AppRoutePaths.sourceLogs);
                },
              ),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('清除缓存'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(sourceExecutionServiceProvider)
                      .clearSourceCache(entry.manifest.id);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已清空该视频源缓存')),
                  );
                },
              ),
              ListTile(
                leading: Icon(
                  isHidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                title: Text(isHidden ? '取消隐藏' : '隐藏此视频源'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await db.setSourceHidden(entry.manifest.id, !isHidden);
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: theme.colorScheme.error,
                ),
                title: Text(
                  '移除此视频源',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (dCtx) => AlertDialog(
                      title: const Text('移除视频源'),
                      content: Text('确定移除「${entry.manifest.name}」吗？'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dCtx, false),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dCtx, true),
                          child: const Text('移除'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true) {
                    if (ref.read(activeSourceIdProvider) ==
                        entry.manifest.id) {
                      ref.read(activeSourceIdProvider.notifier).select(null);
                    }
                    await db.deleteInstalledSource(entry.manifest.id);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final showHidden =
        ref.watch(appSettingsProvider).value?.showHiddenSources ?? false;
    final activeSourceId = ref.watch(activeSourceIdProvider);
    final allSources = ref.watch(allInstalledSourcesProvider).value ?? const [];
    final visible = allSources
        .where((e) => showHidden || !e.record.isHidden)
        .toList(growable: false);
    final wide = MediaQuery.sizeOf(context).width >= 760;

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onLongPress: () {
            ref
                .read(appSettingsProvider.notifier)
                .toggleHiddenSourcesVisible();
            final next = !(ref
                    .read(appSettingsProvider)
                    .value
                    ?.showHiddenSources ??
                false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(next ? '已显示全部隐藏来源' : '已隐藏私密来源'),
              ),
            );
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('视频源'),
              if (showHidden) ...[
                const SizedBox(width: 8),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: colors.accentRed,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      body: NetflixCenteredBody(
        maxWidth: YspTokens.layoutHubMaxWidth,
        child: ListView(
          padding: EdgeInsets.fromLTRB(wide ? 28 : 20, 14, wide ? 28 : 20, 44),
          children: [
            // 已添加的视频源列表（存在时展示）
            if (visible.isNotEmpty) ...[
              NetflixSectionTitle(
                title: '已添加片源',
                subtitle: '共 ${visible.length} 个片源 · 点击切换到首页浏览',
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (ctx, box) {
                  final cols = box.maxWidth >= 720 ? 2 : 1;
                  final itemWidth = cols == 2
                      ? (box.maxWidth - 12) / 2
                      : box.maxWidth;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final entry in visible)
                        SizedBox(
                          width: itemWidth,
                          child: _InstalledSourceCard(
                            entry: entry,
                            isActive: activeSourceId == entry.manifest.id,
                            onTap: () {
                              ref
                                  .read(activeSourceIdProvider.notifier)
                                  .select(entry.manifest.id);
                              if (context.canPop()) {
                                context.pop();
                              } else {
                                context.go(AppRoutePaths.home);
                              }
                            },
                            onLongPress: () =>
                                _showSourceActions(context, ref, entry),
                            onMoreTap: () =>
                                _showSourceActions(context, ref, entry),
                            onSearchTap: (entry.manifest.capabilities.isEmpty ||
                                    entry.manifest.capabilities
                                        .contains(SourceCapability.search))
                                ? () {
                                    context.push(
                                      AppRoutePaths.search,
                                      extra: SearchRouteArgs(
                                        initialSourceId: entry.manifest.id,
                                      ),
                                    );
                                  }
                                : null,
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 26),
            ],

            // 正规合法合规网络存储与媒体库协议列表
            const NetflixSectionTitle(
              title: '网络存储与媒体库',
              subtitle: '连接个人 NAS、家庭影院服务器或标准 M3U 播放列表',
            ),
            const SizedBox(height: 12),
            _ProtocolGridOrList(
              items: [
                for (final proto in NetworkSourceProtocol.values)
                  _ProtocolEntryItem(
                    icon: proto.icon,
                    title: proto.title,
                    subtitle: proto.subtitle,
                    onTap: () async {
                      final addedId = await showAddNetworkSourceSheet(
                        context,
                        proto,
                      );
                      if (addedId != null && context.mounted) {
                        if (context.canPop()) {
                          context.pop();
                        }
                      }
                    },
                  ),
              ],
            ),

            const SizedBox(height: 26),

            // 高级扩展放置在最底部，克制低调
            const NetflixSectionTitle(
              title: '高级扩展',
              subtitle: '远程源仓库订阅与本地自定义规则文件',
            ),
            const SizedBox(height: 12),
            _ProtocolGridOrList(
              items: [
                _ProtocolEntryItem(
                  icon: Icons.cloud_sync_rounded,
                  title: '订阅源仓库',
                  subtitle: '拉取远程索引并一键更新（支持私有仓库）',
                  onTap: () => showRepoSubscriptionSheet(context),
                ),
                _ProtocolEntryItem(
                  icon: Icons.javascript_rounded,
                  title: 'JS 脚本',
                  subtitle: '本地自定义脚本解析扩展',
                  onTap: () => _openAdvancedExtensionSheet(
                    context,
                    ref,
                    title: 'JS 脚本',
                    subtitle: '通过本地标准 JS 脚本扩展媒体解析能力',
                    icon: Icons.javascript_rounded,
                    extensions: const ['js'],
                  ),
                ),
                _ProtocolEntryItem(
                  icon: Icons.data_object_rounded,
                  title: 'JSON 解析',
                  subtitle: '本地结构化媒体规则配置文件',
                  onTap: () => _openAdvancedExtensionSheet(
                    context,
                    ref,
                    title: 'JSON 解析',
                    subtitle: '通过标准 JSON 规则配置扩展媒体库',
                    icon: Icons.data_object_rounded,
                    extensions: const ['json'],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ProtocolEntryItem {
  const _ProtocolEntryItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
}

class _ProtocolGridOrList extends StatelessWidget {
  const _ProtocolGridOrList({required this.items});

  final List<_ProtocolEntryItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final radius = colors.radiusCard;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 680) {
          final cols = constraints.maxWidth >= 900 ? 3 : 2;
          final tileWidth = (constraints.maxWidth - (cols - 1) * 12) / cols;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final item in items)
                SizedBox(
                  width: tileWidth,
                  child: Material(
                    color: colors.cardSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(radius),
                      side: BorderSide(color: colors.cardBorder, width: 0.75),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: item.onTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: colors.mutedSurface,
                                borderRadius:
                                    BorderRadius.circular(colors.radiusControl),
                              ),
                              child: Icon(
                                item.icon,
                                size: 19,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.subtleText,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: colors.subtleText,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        }

        return Material(
          color: colors.cardSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
            side: BorderSide(color: colors.cardBorder, width: 0.75),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: 62,
                    endIndent: 16,
                    color: colors.cardBorder,
                  ),
                InkWell(
                  onTap: items[i].onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: colors.mutedSurface,
                            borderRadius:
                                BorderRadius.circular(colors.radiusControl),
                          ),
                          child: Icon(
                            items[i].icon,
                            size: 19,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                items[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                items[i].subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.subtleText,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: colors.subtleText,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _InstalledSourceCard extends StatelessWidget {
  const _InstalledSourceCard({
    required this.entry,
    required this.isActive,
    required this.onTap,
    required this.onLongPress,
    required this.onMoreTap,
    this.onSearchTap,
  });

  final InstalledSourceEntry entry;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMoreTap;
  final VoidCallback? onSearchTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;
    final m = entry.manifest;
    final (icon, tagLabel) = _resolveProtocolBadge(m);

    return Material(
      color: colors.cardSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(colors.radiusCard),
        side: BorderSide(
          color: isActive
              ? (isDark ? colors.accentRed : theme.colorScheme.primary)
              : colors.cardBorder,
          width: isActive ? 1.2 : 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isActive && isDark
                      ? colors.accentRed.withValues(alpha: 0.16)
                      : colors.mutedSurface,
                  borderRadius: BorderRadius.circular(colors.radiusControl),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 22,
                  color: isActive && isDark
                      ? AppTheme.netflixRed
                      : theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppTheme.netflixRed
                                  : theme.colorScheme.primary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '当前',
                              style: TextStyle(
                                color: isDark
                                    ? Colors.white
                                    : theme.colorScheme.onPrimary,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.mutedSurface,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            tagLabel,
                            style: TextStyle(
                              color: colors.subtleText,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (entry.record.isHidden) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.accentRed.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '隐藏',
                              style: TextStyle(
                                color: colors.accentRed,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      m.description.trim().isNotEmpty
                          ? m.description
                          : '点击切换到首页浏览播放',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.subtleText,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (onSearchTap != null)
                IconButton(
                  tooltip: '搜索',
                  onPressed: onSearchTap,
                  icon: Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: colors.subtleText,
                  ),
                ),
              IconButton(
                tooltip: '操作菜单',
                onPressed: onMoreTap,
                icon: Icon(
                  Icons.more_horiz_rounded,
                  size: 20,
                  color: colors.subtleText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  (IconData, String) _resolveProtocolBadge(SourceManifest m) {
    final proto = m.config['protocol']?.toString().toLowerCase() ?? '';
    return switch (proto) {
      'webdav' => (Icons.cloud_queue_rounded, 'WebDAV'),
      'smb' => (Icons.dns_outlined, 'SMB / NAS'),
      'ftp' => (Icons.folder_shared_outlined, 'FTP'),
      'emby' => (Icons.video_library_outlined, 'Emby'),
      'jellyfin' => (Icons.live_tv_outlined, 'Jellyfin'),
      'plex' => (Icons.movie_filter_outlined, 'Plex'),
      'm3u' => (Icons.playlist_play_rounded, 'M3U'),
      _ => switch (m.engineType) {
        SourceEngineType.js || SourceEngineType.legacyJsV1 => (
          Icons.javascript_rounded,
          'JS 脚本',
        ),
        _ => (Icons.data_object_rounded, 'JSON 解析'),
      },
    };
  }
}

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/backup/backup_restore_service.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../shared/widgets/series_design_system.dart';
import '../../player/application/windows_series.dart';

/// 二级极简「设置」页：支持亮暗外观主题实时切换、播放偏好、直链播放、诊断日志及本地备份恢复。
class MinePage extends ConsumerStatefulWidget {
  const MinePage({super.key});

  @override
  ConsumerState<MinePage> createState() => _MinePageState();
}

class _MinePageState extends ConsumerState<MinePage> {
  String _versionLabel = 'v3.1';
  bool _backingUp = false;
  String? _lanBaseUrl;

  @override
  void initState() {
    super.initState();
    _loadPackageVersion();
    _refreshLanAddress();
  }

  Future<void> _refreshLanAddress() async {
    try {
      final url = await ref.read(mediaProxyProvider).resolveLanBaseUrl();
      if (mounted) {
        setState(() => _lanBaseUrl = url);
      }
    } catch (_) {}
  }

  Future<void> _toggleLanProxy(bool enabled) async {
    await _update((s) => s.copyWith(allowLanProxy: enabled));
    try {
      final proxy = ref.read(mediaProxyProvider);
      await proxy.setLanAccessible(enabled);
      await _refreshLanAddress();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('切换局域网共享失败：$e')),
        );
      }
    }
  }

  Future<void> _loadPackageVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted && info.version.isNotEmpty) {
        setState(() => _versionLabel = 'v${info.version}');
      }
    } catch (_) {}
  }

  Future<void> _update(AppSettings Function(AppSettings s) updater) async {
    await ref.read(appSettingsProvider.notifier).updateSettings(updater);
  }

  Future<void> _clearCaches() async {
    try {
      await ref.read(mediaProxyProvider).cleanupTempFiles();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已清理图片与代理临时缓存')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('清理失败：$e')),
        );
      }
    }
  }

  BackupRestoreService _createBackupService() {
    return BackupRestoreService(
      database: ref.read(appDatabaseProvider),
      settingsNotifier: ref.read(appSettingsProvider.notifier),
      readSettings: () => ref.read(appSettingsProvider).value,
      appVersion: _versionLabel.replaceFirst('v', ''),
    );
  }

  Future<void> _exportBackup(AppSettings settings) async {
    setState(() => _backingUp = true);
    try {
      final jsonStr =
          await _createBackupService().exportToJsonString(settings: settings);
      final bytes = Uint8List.fromList(utf8.encode(jsonStr));
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final saved = await FilePicker.saveFile(
        dialogTitle: '保存本地备份文件',
        fileName: 'kinox_backup_$stamp.json',
        bytes: bytes,
        mimeType: 'application/json',
      );
      if (saved != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('配置与观看记录备份已保存')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  Future<void> _importBackup() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: '选择备份文件',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (files.isEmpty) return;
      final bytes = await files.first.readAsBytes();
      final raw = utf8.decode(bytes, allowMalformed: true);
      final report = await _createBackupService().restoreFromJsonString(
        raw,
        mode: BackupRestoreMode.merge,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '恢复完成：视频源 ${report.sourcesCount} 个，历史 ${report.historiesCount} 条',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复备份失败：$e')),
      );
    }
  }

  Future<void> _openDirectUrlDialog() async {
    final urlCtrl = TextEditingController();
    final titleCtrl = TextEditingController(text: '网络媒体直链');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('直链播放'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(
                labelText: '标题（可选）',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: urlCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '媒体链接（MP4 / M3U8）',
                hintText: 'https://...',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final url = urlCtrl.text.trim();
              if (url.isEmpty) return;
              Navigator.pop(ctx);
              context.push(
                AppRoutePaths.directPlay,
                extra: DirectPlayRouteArgs(
                  title: titleCtrl.text.trim().isEmpty
                      ? '直链播放'
                      : titleCtrl.text.trim(),
                  stream: PlayableStream(url: url),
                ),
              );
            },
            child: const Text('立即播放'),
          ),
        ],
      ),
    );
    urlCtrl.dispose();
    titleCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final activeSpeed = [1.5, 2.0, 3.0].contains(settings.longPressSpeed)
        ? settings.longPressSpeed
        : 2.0;

    final isDark = theme.brightness == Brightness.dark;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final isWindowsCinema = ref.watch(windowsSeriesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
      ),
      body: NetflixCenteredBody(
        maxWidth: YspTokens.layoutSettingsMaxWidth,
        child: ListView(
          padding: EdgeInsets.fromLTRB(wide ? 28 : 20, 12, wide ? 28 : 20, 48),
          children: [
            // 桌面宽屏展示 Netflix 影院品牌概览横幅，移动端保持首屏紧凑
            if (wide) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                decoration: BoxDecoration(
                  color: colors.cardSurface,
                  borderRadius: BorderRadius.circular(colors.radiusCard),
                  border: Border.all(color: colors.cardBorder, width: 0.75),
                  gradient: isDark
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            colors.accentRed.withValues(alpha: 0.14),
                            colors.cardSurface,
                            colors.cardSurface,
                          ],
                        )
                      : null,
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppTheme.netflixRed
                            : theme.colorScheme.primary,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'KINOX',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.8,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '影曜 · 个人影院设置',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '当前版本 $_versionLabel · 黑曜影院深色主题',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.subtleText,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
            ],

            // 亮暗外观三段切换卡（Windows 桌面端锁定 Netflix 纯暗黑影院，不显示浅色切换）
            if (!isWindowsCinema) ...[
              if (wide) ...[
                const NetflixSectionTitle(title: '外观与显示'),
                const SizedBox(height: 10),
              ],
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppTheme.netflixSurface
                      : theme.colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(isDark ? 8 : 20),
                  border: Border.all(color: colors.cardBorder, width: 0.75),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.contrast_rounded, size: 18),
                        const SizedBox(width: 8),
                        Text(
                          '外观主题',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          AppTheme.themeModeLabel(settings.themeMode),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.subtleText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: colors.mutedSurface,
                        borderRadius: BorderRadius.circular(isDark ? 8 : 14),
                      ),
                      child: Row(
                        children: [
                          _SegmentOptionPill(
                            label: '跟随系统',
                            icon: Icons.brightness_auto_rounded,
                            selected: settings.themeMode == ThemeMode.system,
                            onTap: () => _update(
                              (s) => s.copyWith(themeMode: ThemeMode.system),
                            ),
                          ),
                          _SegmentOptionPill(
                            label: '浅色',
                            icon: Icons.light_mode_rounded,
                            selected: settings.themeMode == ThemeMode.light,
                            onTap: () => _update(
                              (s) => s.copyWith(themeMode: ThemeMode.light),
                            ),
                          ),
                          _SegmentOptionPill(
                            label: '深色',
                            icon: Icons.dark_mode_rounded,
                            selected: settings.themeMode == ThemeMode.dark,
                            onTap: () => _update(
                              (s) => s.copyWith(themeMode: ThemeMode.dark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
            ],

            // 播放与手势体验分组（文案精炼、绝无孤字折行与文字截断）
            const NetflixSectionTitle(title: '播放体验'),
            const SizedBox(height: 10),
          _GroupedCard(
            children: [
              SwitchListTile.adaptive(
                title: const Text(
                  '默认铺满画面',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '自动裁切黑边填满屏幕',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.subtleText, fontSize: 12.5),
                ),
                value: settings.preferShortCoverFit,
                onChanged: (v) => _update(
                  (s) => s.copyWith(preferShortCoverFit: v),
                ),
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              SwitchListTile.adaptive(
                title: const Text(
                  '自动连播下一集',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '分集视频播完后无缝续播',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.subtleText, fontSize: 12.5),
                ),
                value: settings.autoPlayNext,
                onChanged: (v) => _update(
                  (s) => s.copyWith(autoPlayNext: v),
                ),
              ),
              if (ref.watch(windowsSeriesProvider)) ...[
                const Divider(height: 1, indent: 16, endIndent: 16),
                SwitchListTile.adaptive(
                  title: const Text('Windows 长剧：使用旧版快捷键'),
                  subtitle: const Text('保留五秒跳转和旧版按键；默认使用十秒跳转'),
                  value: settings.windowsSeriesLegacyKeys,
                  onChanged: (v) => _update(
                    (s) => s.copyWith(windowsSeriesLegacyKeys: v),
                  ),
                ),
              ],
              const Divider(height: 1, indent: 16, endIndent: 16),
              SwitchListTile.adaptive(
                title: const Text(
                  '局域网 Web 控制台与媒体共享',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  settings.allowLanProxy
                      ? (_lanBaseUrl != null
                          ? '同 Wi-Fi 浏览器打开可搜索/选集播放：$_lanBaseUrl'
                          : '已开启，允许同 Wi-Fi 浏览器与 DLNA 投屏访问')
                      : '仅本机回环（127.0.0.1），关闭局域网访问',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.subtleText, fontSize: 12.5),
                ),
                value: settings.allowLanProxy,
                onChanged: _toggleLanProxy,
              ),
              if (settings.allowLanProxy && _lanBaseUrl != null) ...[
                const Divider(height: 1, indent: 16, endIndent: 16),
                ListTile(
                  leading: const Icon(Icons.language_rounded),
                  title: const Text(
                    '局域网 Web 控制台地址',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '$_lanBaseUrl（iPhone Safari 可添加到主屏幕当 App 用）',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.subtleText, fontSize: 12),
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _lanBaseUrl!));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('已复制控制台地址：$_lanBaseUrl')),
                      );
                    },
                    child: const Text('复制'),
                  ),
                ),
              ],
              const Divider(height: 1, indent: 16, endIndent: 16),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '长按快进倍速',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 15.5,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${activeSpeed}x',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.subtleText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: colors.mutedSurface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          for (final speed in const [1.5, 2.0, 3.0])
                            _SegmentOptionPill(
                              label: '${speed}x',
                              selected: activeSpeed == speed,
                              verticalPadding: 7,
                              onTap: () => _update(
                                (s) => s.copyWith(longPressSpeed: speed),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          // 工具与数据分组
          const NetflixSectionTitle(title: '工具与数据'),
          const SizedBox(height: 10),
          _GroupedCard(
            children: [
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text(
                  '直链播放',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '打开单条 MP4 或 M3U8 链接',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.subtleText, fontSize: 12.5),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: _openDirectUrlDialog,
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.terminal_rounded),
                title: const Text(
                  '运行日志',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '查看连接与播放诊断记录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.subtleText, fontSize: 12.5),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => context.push(AppRoutePaths.sourceLogs),
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.upload_file_outlined),
                title: const Text(
                  '导出备份',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '保存当前配置与观看记录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.subtleText, fontSize: 12.5),
                ),
                trailing: _backingUp
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: _backingUp ? null : () => _exportBackup(settings),
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.restore_rounded),
                title: const Text(
                  '恢复备份',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '从本地备份文件导入还原',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.subtleText, fontSize: 12.5),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: _importBackup,
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text(
                  '清理缓存',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '释放图片与临时缓存空间',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.subtleText, fontSize: 12.5),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: _clearCaches,
              ),
            ],
          ),

          const SizedBox(height: 22),

          // 极简关于信息
          Center(
            child: Text(
              '影曜 KINOX $_versionLabel · 本地与局域网多媒体播放器',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.subtleText,
                fontSize: 11.5,
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }
}

class _SegmentOptionPill extends StatelessWidget {
  const _SegmentOptionPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.verticalPadding = 9,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;
    final selectedBg = isDark
        ? Colors.white
        : theme.colorScheme.surfaceContainerLowest;
    final selectedFg = isDark ? Colors.black : theme.colorScheme.onSurface;

    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: EdgeInsets.symmetric(vertical: verticalPadding),
          decoration: BoxDecoration(
            color: selected ? selectedBg : Colors.transparent,
            borderRadius: BorderRadius.circular(isDark ? 6 : 10),
            boxShadow: selected && !isDark
                ? [
                    BoxShadow(
                      color: theme.colorScheme.shadow,
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 16,
                  color: selected ? selectedFg : colors.subtleText,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? selectedFg : colors.subtleText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupedCard extends StatelessWidget {
  const _GroupedCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Material(
      color: colors.cardSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(colors.radiusCard),
        side: BorderSide(color: colors.cardBorder, width: 0.75),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

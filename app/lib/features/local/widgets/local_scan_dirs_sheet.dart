import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/series_design_system.dart';

/// 弹出本地视频扫描目录管理弹窗；返回 true 表示目录有变更需要重新扫描。
Future<bool> showLocalScanDirsSheet(BuildContext context) async {
  final changed = await showAdaptiveSheetOrDialog<bool>(
    context: context,
    maxWidth: 560,
    transparentMobileSheet: true,
    builder: (_) => const LocalScanDirsSheet(),
  );
  return changed == true;
}

/// 本地视频自定义扫描目录管理底部面板。
class LocalScanDirsSheet extends ConsumerStatefulWidget {
  const LocalScanDirsSheet({super.key});

  @override
  ConsumerState<LocalScanDirsSheet> createState() => _LocalScanDirsSheetState();
}

class _LocalScanDirsSheetState extends ConsumerState<LocalScanDirsSheet> {
  final _pathCtrl = TextEditingController();

  bool _loading = true;
  bool _changed = false;
  String? _message;
  List<String> _customDirs = const [];
  List<String> _defaultDirs = const [];

  @override
  void initState() {
    super.initState();
    _loadDirs();
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDirs() async {
    final storage = ref.read(deviceStorageServiceProvider);
    final custom = await storage.getCustomScanDirectories();
    final defaults = await storage.getDefaultScanDirectories();
    if (!mounted) return;
    setState(() {
      _customDirs = custom;
      _defaultDirs = defaults;
      _loading = false;
    });
  }

  Future<void> _pickFolder() async {
    try {
      final uri = await FilePicker.pickDirectory(
        dialogTitle: '选择本地视频扫描目录',
      );
      if (uri == null) return;
      final dirPath = uri.isScheme('file') ? uri.toFilePath() : uri.path;
      await _addPath(dirPath);
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '打开文件夹选择器失败：$e');
    }
  }

  Future<void> _addPath(String rawPath) async {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return;

    if (!await Directory(trimmed).exists()) {
      if (!mounted) return;
      setState(() => _message = '目录不存在或无访问权限：$trimmed');
      return;
    }

    final storage = ref.read(deviceStorageServiceProvider);
    final added = await storage.addCustomScanDirectory(trimmed);
    _pathCtrl.clear();
    await _loadDirs();
    if (!mounted) return;
    setState(() {
      if (added) _changed = true;
      _message = added ? '已添加扫描目录：$trimmed' : '该目录已在扫描列表中';
    });
  }

  Future<void> _removeDir(String dirPath) async {
    final storage = ref.read(deviceStorageServiceProvider);
    await storage.removeCustomScanDirectory(dirPath);
    await _loadDirs();
    if (!mounted) return;
    setState(() {
      _changed = true;
      _message = '已移除扫描目录：$dirPath';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final desktop = isDesktopViewport(context);
    final isDark = theme.brightness == Brightness.dark;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_changed);
        }
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: desktop ? 0 : bottomInset),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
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
                          Icons.folder_copy_outlined,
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
                              '本地视频扫描目录',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '支持任意盘符与最多 6 层子文件夹递归扫描',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.subtleText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(_changed),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: colors.cardBorder),
                Flexible(
                  child: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      : ListView(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                          children: [
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _pickFolder,
                                icon: const Icon(
                                  Icons.create_new_folder_outlined,
                                  size: 18,
                                ),
                                label: const Text('选择文件夹添加到扫描列表'),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _pathCtrl,
                                    decoration: const InputDecoration(
                                      labelText: '或手动输入目录路径',
                                      hintText: r'例如 D:\Videos 或 E:\Movies',
                                      isDense: true,
                                    ),
                                    onSubmitted: _addPath,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton.tonal(
                                  onPressed: () => _addPath(_pathCtrl.text),
                                  child: const Text('添加'),
                                ),
                              ],
                            ),
                            if (_message != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.mutedSurface,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _message!,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            Text(
                              '自定义扫描目录（${_customDirs.length}）',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: colors.subtleText,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (_customDirs.isEmpty)
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: colors.mutedSurface
                                      .withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '暂未添加自定义目录。点上方按钮即可添加 D 盘、移动硬盘或任意存放影片的文件夹。',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.subtleText,
                                  ),
                                ),
                              )
                            else
                              for (final dir in _customDirs) ...[
                                Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    8,
                                    6,
                                    8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.mutedSurface
                                        .withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: colors.cardBorder,
                                      width: 0.75,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.folder_rounded,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          dir,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: '移除该目录',
                                        onPressed: () => _removeDir(dir),
                                        icon: Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: theme.colorScheme.error,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            if (_defaultDirs.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              Text(
                                '系统默认扫描目录',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: colors.subtleText,
                                ),
                              ),
                              const SizedBox(height: 8),
                              for (final dir in _defaultDirs)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.folder_outlined,
                                        size: 16,
                                        color: colors.subtleText,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          dir,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: colors.subtleText,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

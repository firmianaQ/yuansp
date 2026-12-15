import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/storage/device_storage_service.dart';
import '../../../shared/widgets/series_design_system.dart';

/// 扫描设备本地目录读取合规视频源配置文件的极简底部面板（无直白路径指引与 YSP 标识）。
class DownloadSourceScannerSheet extends ConsumerStatefulWidget {
  const DownloadSourceScannerSheet({super.key});

  @override
  ConsumerState<DownloadSourceScannerSheet> createState() =>
      _DownloadSourceScannerSheetState();
}

class _DownloadSourceScannerSheetState
    extends ConsumerState<DownloadSourceScannerSheet>
    with WidgetsBindingObserver {
  bool _scanning = true;
  bool _importing = false;
  DownloadScanResult? _scanResult;
  final Set<String> _selectedPaths = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _runScan();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统文件访问权限设置页返回后自动重新扫描
    if (state == AppLifecycleState.resumed) {
      _runScan();
    }
  }

  Future<void> _runScan() async {
    if (mounted) {
      setState(() => _scanning = true);
    }
    final storage = ref.read(deviceStorageServiceProvider);
    final res = await storage.scanDownloadDirectorySources();
    if (!mounted) return;

    final installedIds =
        (ref.read(allInstalledSourcesProvider).value ?? const [])
            .map((e) => e.manifest.id)
            .toSet();

    // 默认自动勾选识别为可用配置且尚未添加的条目
    final autoSelected = <String>{};
    for (final f in res.files) {
      if (f.isLikelyYspSource &&
          (f.detectedSourceId == null ||
              !installedIds.contains(f.detectedSourceId))) {
        autoSelected.add(f.path);
      }
    }

    setState(() {
      _scanning = false;
      _scanResult = res;
      _selectedPaths
        ..clear()
        ..addAll(autoSelected);
    });
  }

  Future<void> _openPreview(ScannedSourceFile file) async {
    final storage = ref.read(deviceStorageServiceProvider);
    try {
      final parsed = await storage.parseLocalSourceFile(file.path);
      if (!mounted) return;
      Navigator.of(context).pop();
      context.push(
        AppRoutePaths.sourcePreview,
        extra: SourceImportPreviewArgs(
          manifest: parsed.manifest,
          rawContent: parsed.rawContent,
          filePath: file.path,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取配置失败：$e')),
      );
    }
  }

  Future<void> _importSelected() async {
    final files = _scanResult?.files
            .where((f) => _selectedPaths.contains(f.path))
            .toList() ??
        const [];
    if (files.isEmpty) return;

    setState(() => _importing = true);
    final storage = ref.read(deviceStorageServiceProvider);
    final db = ref.read(appDatabaseProvider);
    var successCount = 0;
    String? lastAddedSourceId;
    String? firstError;

    for (final file in files) {
      try {
        final parsed = await storage.parseLocalSourceFile(file.path);
        if (!parsed.validation.isValid) {
          firstError ??= parsed.validation.errors.first;
          continue;
        }
        final now = DateTime.now();
        await db.upsertInstalledSource(
          InstalledSourcesCompanion(
            id: drift.Value(parsed.manifest.id),
            name: drift.Value(parsed.manifest.name),
            version: drift.Value(parsed.manifest.version),
            engineType: drift.Value(parsed.manifest.engineType.name),
            manifestJson: drift.Value(jsonEncode(parsed.manifest.toJson())),
            repoUrl: const drift.Value(null),
            sha256: drift.Value(parsed.sha256),
            enabled: const drift.Value(true),
            isHidden: const drift.Value(false),
            sortOrder: const drift.Value(0),
            installedAt: drift.Value(now),
            updatedAt: drift.Value(now),
          ),
        );
        lastAddedSourceId = parsed.manifest.id;
        successCount++;
      } catch (e) {
        firstError ??= e.toString();
      }
    }

    if (!mounted) return;
    setState(() => _importing = false);
    if (lastAddedSourceId != null) {
      ref.read(activeSourceIdProvider.notifier).select(lastAddedSourceId);
    }
    Navigator.of(context).pop(lastAddedSourceId);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          successCount > 0
              ? '已添加 $successCount 个视频源'
              : '添加未成功：${firstError ?? "请检查配置格式"}',
        ),
      ),
    );
  }

  Future<void> _pickManualSourceFile() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: '选择本地视频源配置文件',
        type: FileType.custom,
        allowedExtensions: const ['json', 'js'],
      );
      if (files.isEmpty) return;
      final pickedPath = files.first.path;
      if (pickedPath == null || pickedPath.isEmpty) return;

      final storage = ref.read(deviceStorageServiceProvider);
      final parsed = await storage.parseLocalSourceFile(pickedPath);
      if (!mounted) return;
      Navigator.of(context).pop();
      context.push(
        AppRoutePaths.sourcePreview,
        extra: SourceImportPreviewArgs(
          manifest: parsed.manifest,
          rawContent: parsed.rawContent,
          filePath: pickedPath,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取配置失败：$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final installedIds =
        (ref.watch(allInstalledSourcesProvider).value ?? const [])
            .map((e) => e.manifest.id)
            .toSet();
    final res = _scanResult;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.80,
      ),
      decoration: BoxDecoration(
        color: theme.brightness == Brightness.dark
            ? AppTheme.netflixSurface
            : theme.colorScheme.surfaceContainerLowest,
        borderRadius: isDesktopViewport(context)
            ? BorderRadius.zero
            : const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isDesktopViewport(context)) ...[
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
            // 顶部简洁标题与刷新按钮（不暴露路径指引）
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 14, 10),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: colors.mutedSurface,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.qr_code_scanner_rounded,
                      size: 19,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '扫描视频源',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '重新扫描',
                    onPressed: _scanning ? null : _runScan,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),

            // Android 11+ 若无所有文件访问权限时的简洁引导条
            if (!Platform.isIOS &&
                res != null &&
                !res.hasAllFilesAccess &&
                Platform.isAndroid)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.mutedSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colors.cardBorder, width: 0.75),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_special_outlined,
                        size: 18,
                        color: colors.warning,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '需要文件访问权限以扫描本机配置',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12,
                            color: colors.subtleText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () {
                          ref
                              .read(deviceStorageServiceProvider)
                              .openAllFilesAccessSettings();
                        },
                        child: const Text('去授权'),
                      ),
                    ],
                  ),
                ),
              ),

            const Divider(height: 1),

            // 扫描结果列表
            Flexible(
              child: _scanning
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(strokeWidth: 2.2),
                          SizedBox(height: 14),
                          Text('正在扫描本地配置…'),
                        ],
                      ),
                    )
                  : (res == null || res.files.isEmpty)
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(28, 36, 28, 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.find_in_page_outlined,
                            size: 40,
                            color: colors.subtleText,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '未发现可用配置文件',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '请确认本机已存有合法配置文件，或点击左下角手动选择',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.subtleText,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                      itemCount: res.files.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (ctx, idx) {
                        final file = res.files[idx];
                        final selected = _selectedPaths.contains(file.path);
                        final isInstalled = file.detectedSourceId != null &&
                            installedIds.contains(file.detectedSourceId);

                        return InkWell(
                          onTap: () => _openPreview(file),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                            decoration: BoxDecoration(
                              color: selected
                                  ? theme.colorScheme.primary
                                      .withValues(alpha: 0.05)
                                  : colors.mutedSurface.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: selected
                                    ? theme.colorScheme.primary
                                    : colors.cardBorder,
                                width: selected ? 1.2 : 0.75,
                              ),
                            ),
                            child: Row(
                              children: [
                                GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      if (selected) {
                                        _selectedPaths.remove(file.path);
                                      } else {
                                        _selectedPaths.add(file.path);
                                      }
                                    });
                                  },
                                  child: Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? theme.colorScheme.primary
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(7),
                                      border: Border.all(
                                        color: selected
                                            ? theme.colorScheme.primary
                                            : colors.subtleText,
                                        width: 1.4,
                                      ),
                                    ),
                                    child: selected
                                        ? Icon(
                                            Icons.check_rounded,
                                            size: 15,
                                            color: theme.colorScheme.onPrimary,
                                          )
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              file.detectedName ?? file.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          if (isInstalled) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: colors.success
                                                    .withValues(alpha: 0.14),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                '已添加',
                                                style: TextStyle(
                                                  color: colors.success,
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
                                        '${file.name} · ${_formatSize(file.sizeBytes)}${file.detectedEngine != null ? " · ${file.detectedEngine!.toUpperCase()}" : ""}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          color: colors.subtleText,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Tooltip(
                                  message: '查看与预览配置',
                                  child: Icon(
                                    Icons.chevron_right_rounded,
                                    color: colors.subtleText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),

            const Divider(height: 1),
            // 底部操作栏
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _importing ? null : _pickManualSourceFile,
                    icon: const Icon(Icons.folder_open_rounded, size: 17),
                    label: const Text('选择文件'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: (_importing || _selectedPaths.isEmpty)
                        ? null
                        : _importSelected,
                    child: _importing
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: theme.colorScheme.onPrimary,
                            ),
                          )
                        : Text(
                            _selectedPaths.isEmpty
                                ? '请选择配置'
                                : '确认添加 (${_selectedPaths.length})',
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
}

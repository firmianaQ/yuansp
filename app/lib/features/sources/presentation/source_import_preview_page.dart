import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/series_design_system.dart';

/// 本地解析源预览、代码检查、免保存试运行与确认导入页面（参考旧版 ModuleImportCodeActivity 重构）。
class SourceImportPreviewPage extends ConsumerStatefulWidget {
  const SourceImportPreviewPage({super.key, required this.args});

  /// 预解析传参。
  final SourceImportPreviewArgs args;

  @override
  ConsumerState<SourceImportPreviewPage> createState() =>
      _SourceImportPreviewPageState();
}

class _SourceImportPreviewPageState
    extends ConsumerState<SourceImportPreviewPage> {
  late final TextEditingController _codeController;
  Timer? _debounce;

  late SourceManifest _currentManifest;
  List<String> _errors = const [];
  bool _showCodeEditor = false;
  bool _testing = false;
  bool _saving = false;
  String? _testSummary;

  @override
  void initState() {
    super.initState();
    _currentManifest = widget.args.manifest;
    _codeController = TextEditingController(text: widget.args.rawContent);
    _codeController.addListener(_onCodeChanged);
    _validateCurrent();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _codeController.removeListener(_onCodeChanged);
    _codeController.dispose();
    super.dispose();
  }

  void _onCodeChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _reparseCode);
  }

  Future<void> _reparseCode() async {
    final raw = _codeController.text.trim();
    if (raw.isEmpty) {
      if (!mounted) return;
      setState(() => _errors = const ['源配置内容不能为空']);
      return;
    }
    try {
      final parsed = await ref
          .read(deviceStorageServiceProvider)
          .parseLocalSourceFile(
            widget.args.filePath ?? '${_currentManifest.id}.ysp.json',
            overrideContent: raw,
          );
      if (!mounted) return;
      setState(() {
        _currentManifest = parsed.manifest;
        _errors = parsed.validation.errors;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errors = ['解析失败：$e']);
    }
  }

  void _validateCurrent() {
    final res = ManifestValidator.validateSource(_currentManifest);
    _errors = res.errors;
  }

  Future<void> _dryRunTest() async {
    if (_errors.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('请先修复格式问题：${_errors.first}')),
      );
      return;
    }

    setState(() {
      _testing = true;
      _testSummary = null;
    });
    final exec = ref.read(sourceExecutionServiceProvider);
    try {
      final tabs = await exec.loadHomeTabs(_currentManifest);
      if (!mounted) return;
      if (tabs.isEmpty) {
        setState(() {
          _testing = false;
          _testSummary = '试运行完成：未返回分类 Tab，请检查脚本或规则';
        });
        return;
      }
      final firstPage = await exec.loadSectionPage(
        _currentManifest,
        tabs.first.target,
        page: 1,
      );
      if (!mounted) return;
      final itemCount = firstPage.allItems.length;
      setState(() {
        _testing = false;
        _testSummary =
            '试运行成功：共 ${tabs.length} 个频道，首屏「${tabs.first.title}」返回 $itemCount 条内容';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testSummary =
            '试运行失败：${e is YspException ? e.userMessage : e.toString()}';
      });
    }
  }

  Future<void> _saveAndImport() async {
    await _reparseCode();
    if (_errors.isNotEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('源校验未通过：${_errors.first}')),
      );
      return;
    }

    setState(() => _saving = true);
    final db = ref.read(appDatabaseProvider);
    final sha = ManifestValidator.computeSha256Text(_codeController.text);
    final now = DateTime.now();

    await db.upsertInstalledSource(
      InstalledSourcesCompanion(
        id: drift.Value(_currentManifest.id),
        name: drift.Value(_currentManifest.name),
        version: drift.Value(_currentManifest.version),
        engineType: drift.Value(_currentManifest.engineType.name),
        manifestJson: drift.Value(jsonEncode(_currentManifest.toJson())),
        repoUrl: const drift.Value(null),
        sha256: drift.Value(sha),
        enabled: const drift.Value(true),
        isHidden: const drift.Value(false),
        sortOrder: const drift.Value(0),
        installedAt: drift.Value(now),
        updatedAt: drift.Value(now),
      ),
    );

    if (!mounted) return;
    setState(() => _saving = false);
    if (!widget.args.isExistingSource) {
      ref.read(activeSourceIdProvider.notifier).select(_currentManifest.id);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已添加视频源：${_currentManifest.name}')),
    );
    context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isDark = theme.brightness == Brightness.dark;
    final isValid = _errors.isEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.args.isExistingSource ? '编辑视频源' : '配置预览'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: FilledButton(
              onPressed: _saving ? null : _saveAndImport,
              style: FilledButton.styleFrom(
                backgroundColor: isDark ? AppTheme.netflixRed : null,
                foregroundColor: isDark ? Colors.white : null,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
              ),
              child: Text(
                _saving
                    ? '保存中…'
                    : (widget.args.isExistingSource ? '保存修改' : '确认添加'),
              ),
            ),
          ),
        ],
      ),
      body: NetflixCenteredBody(
        maxWidth: 960,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
          children: [
            // 源元信息卡
            Container(
              padding: const EdgeInsets.all(18),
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
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppTheme.netflixRed
                              : theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(isDark ? 6 : 14),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          _currentManifest.name.isNotEmpty
                              ? _currentManifest.name.substring(0, 1)
                              : '源',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white
                                : theme.colorScheme.onPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _currentManifest.name,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'ID: ${_currentManifest.id} · v${_currentManifest.version} · ${_currentManifest.engineType.name.toUpperCase()}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.subtleText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: (isValid ? colors.success : theme.colorScheme.error)
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        isValid ? '校验通过' : '格式待检查',
                        style: TextStyle(
                          color:
                              isValid ? colors.success : theme.colorScheme.error,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_currentManifest.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    _currentManifest.description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.subtleText,
                      height: 1.5,
                    ),
                  ),
                ],
                if (widget.args.filePath != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    '来源文件：${widget.args.filePath}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.subtleText,
                    ),
                  ),
                ],
                if (!isValid) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _errors.join('\n'),
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 14),

          // 免保存实时试运行按钮与反馈区
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.cardBorder, width: 0.75),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '免保存沙盒试运行',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '在不入库的前提下实时抓取一次频道与列表验证可用性',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.subtleText,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: _testing ? null : _dryRunTest,
                      icon: _testing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_circle_outline_rounded,
                              size: 18),
                      label: Text(_testing ? '试运行中…' : '试运行'),
                    ),
                  ],
                ),
                if (_testSummary != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.mutedSurface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _testSummary!,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            context.push(
                              AppRoutePaths.sourceFeed,
                              extra: SourceFeedRouteArgs(
                                source: _currentManifest,
                              ),
                            );
                          },
                          child: const Text('预览内容 →'),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 14),

          // 折叠/展开查看与编辑源码
          InkWell(
            onTap: () => setState(() => _showCodeEditor = !_showCodeEditor),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colors.cardBorder, width: 0.75),
              ),
              child: Row(
                children: [
                  const Icon(Icons.code_rounded, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(
                        _showCodeEditor ? '收起配置源码' : '查看 / 编辑配置源码',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ),
                  if (_showCodeEditor)
                    IconButton(
                      tooltip: '复制代码',
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: _codeController.text),
                        );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已复制配置代码')),
                          );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                    ),
                  Icon(
                    _showCodeEditor
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: colors.subtleText,
                  ),
                ],
              ),
            ),
          ),

          if (_showCodeEditor) ...[
            const SizedBox(height: 10),
            Container(
              height: 360,
              decoration: BoxDecoration(
                color: const Color(0xFF0E1016),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colors.cardBorder, width: 0.75),
              ),
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: _codeController,
                maxLines: null,
                expands: true,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  height: 1.45,
                  color: Color(0xFFE5E9F0),
                ),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ],
        ],
        ),
      ),
    );
  }
}

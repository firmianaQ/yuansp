import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ysp_engine/ysp_engine.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/series_design_system.dart';

/// 极简实时运行日志控制台：支持高对比度级别胶囊、来源胶囊弹窗筛选与关键词过滤。
class SourceLogsPage extends ConsumerWidget {
  const SourceLogsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logsAsync = ref.watch(sourceLogsProvider);
    return _SourceLogsView(logs: logsAsync.value ?? const []);
  }
}

class _SourceLogsView extends StatefulWidget {
  const _SourceLogsView({required this.logs});

  final List<SourceLogEntry> logs;

  @override
  State<_SourceLogsView> createState() => _SourceLogsViewState();
}

class _SourceLogsViewState extends State<_SourceLogsView> {
  final ScrollController _scrollController = ScrollController();

  String _selectedSourceId = '';
  SourceLogLevel? _selectedLevel;
  String _keyword = '';
  bool _autoScroll = true;

  @override
  void didUpdateWidget(covariant _SourceLogsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_autoScroll && widget.logs.length > oldWidget.logs.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<SourceLogEntry> get _filteredLogs {
    return widget.logs.where((entry) {
      if (_selectedSourceId.isNotEmpty &&
          entry.sourceId != _selectedSourceId) {
        return false;
      }
      if (_selectedLevel != null && entry.level != _selectedLevel) {
        return false;
      }
      if (_keyword.trim().isNotEmpty) {
        final q = _keyword.trim().toLowerCase();
        return entry.message.toLowerCase().contains(q) ||
            entry.sourceId.toLowerCase().contains(q);
      }
      return true;
    }).toList();
  }

  String _formatTimestamp(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    final ms = dt.millisecond.toString().padLeft(3, '0');
    return '$hh:$mm:$ss.$ms';
  }

  Future<void> _copyFilteredLogs(List<SourceLogEntry> entries) async {
    if (entries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前筛选下暂无日志可复制')),
      );
      return;
    }
    final buffer = StringBuffer();
    for (final e in entries) {
      buffer.writeln(
        '[${_formatTimestamp(e.timestamp)}] [${e.level.name.toUpperCase()}] [${e.sourceId}] ${e.message}',
      );
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 ${entries.length} 条日志到剪贴板')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final sourceIds = widget.logs.map((e) => e.sourceId).toSet().toList()
      ..sort();
    final activeSource = sourceIds.contains(_selectedSourceId)
        ? _selectedSourceId
        : '';
    final filtered = _filteredLogs;

    return Scaffold(
      appBar: AppBar(
        title: const Text('运行日志'),
        actions: [
          IconButton(
            tooltip: _autoScroll ? '关闭自动滚动' : '开启自动滚动',
            onPressed: () => setState(() => _autoScroll = !_autoScroll),
            icon: Icon(
              _autoScroll
                  ? Icons.vertical_align_bottom_rounded
                  : Icons.pause_circle_outline_rounded,
            ),
          ),
          IconButton(
            tooltip: '复制全部日志',
            onPressed: () => _copyFilteredLogs(filtered),
            icon: const Icon(Icons.copy_all_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: NetflixCenteredBody(
        maxWidth: 1120,
        child: Column(
          children: [
            // 顶部圆角搜索栏与来源筛选胶囊
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: colors.mutedSurface,
                        borderRadius: BorderRadius.circular(
                          theme.brightness == Brightness.dark ? 6 : 14,
                        ),
                        border: Border.all(color: colors.cardBorder, width: 0.75),
                      ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: colors.subtleText,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            decoration: InputDecoration(
                              hintText: '搜索日志关键字',
                              hintStyle: TextStyle(
                                fontSize: 13.5,
                                color: colors.subtleText,
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                            style: const TextStyle(fontSize: 13.5),
                            onChanged: (v) => setState(() => _keyword = v),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                PopupMenuButton<String>(
                  tooltip: '筛选来源',
                  onSelected: (v) => setState(() => _selectedSourceId = v),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  position: PopupMenuPosition.under,
                  itemBuilder: (ctx) => [
                    PopupMenuItem(
                      value: '',
                      child: Row(
                        children: [
                          Icon(
                            activeSource.isEmpty
                                ? Icons.check_rounded
                                : Icons.layers_outlined,
                            size: 17,
                          ),
                          const SizedBox(width: 8),
                          const Text('全部来源'),
                        ],
                      ),
                    ),
                    for (final id in sourceIds)
                      PopupMenuItem(
                        value: id,
                        child: Row(
                          children: [
                            Icon(
                              activeSource == id
                                  ? Icons.check_rounded
                                  : Icons.dns_outlined,
                              size: 17,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(id, overflow: TextOverflow.ellipsis),
                            ),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    height: 40,
                    constraints: const BoxConstraints(maxWidth: 140),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: colors.mutedSurface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: colors.cardBorder, width: 0.75),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            activeSource.isEmpty ? '全部来源' : activeSource,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: colors.subtleText,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 高对比度日志级别胶囊条（淘汰黑底黑字的 Material FilterChip）
          SizedBox(
            height: 42,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              scrollDirection: Axis.horizontal,
              children: [
                _LogFilterCapsule(
                  label: '全部 (${widget.logs.length})',
                  selected: _selectedLevel == null,
                  onTap: () => setState(() => _selectedLevel = null),
                ),
                for (final lvl in SourceLogLevel.values) ...[
                  const SizedBox(width: 8),
                  _LogFilterCapsule(
                    label: _levelLabel(lvl),
                    selected: _selectedLevel == lvl,
                    onTap: () => setState(
                      () => _selectedLevel = _selectedLevel == lvl ? null : lvl,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Divider(height: 1, color: colors.cardBorder),

          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 62,
                            height: 62,
                            decoration: BoxDecoration(
                              color: colors.mutedSurface,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Icon(
                              Icons.receipt_long_outlined,
                              size: 28,
                              color: colors.subtleText,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            widget.logs.isEmpty ? '暂无运行日志' : '无匹配日志',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            widget.logs.isEmpty
                                ? '连接视频源或播放网络媒体后将在此记录诊断信息'
                                : '请尝试调整筛选条件或搜索关键词',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.subtleText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(14),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, idx) {
                      final entry = filtered[idx];
                      final color = _levelColor(entry.level, theme);
                      return Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: color.withValues(alpha: 0.28),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    _levelLabel(entry.level),
                                    style: TextStyle(
                                      color: color,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    entry.sourceId,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Text(
                                  _formatTimestamp(entry.timestamp),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontFamily: 'monospace',
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SelectableText(
                              entry.message,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12.5,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
        ),
      ),
    );
  }

  String _levelLabel(SourceLogLevel level) {
    return switch (level) {
      SourceLogLevel.debug => 'DEBUG',
      SourceLogLevel.info => 'INFO',
      SourceLogLevel.warn => 'WARN',
      SourceLogLevel.error => 'ERROR',
    };
  }

  Color _levelColor(SourceLogLevel level, ThemeData theme) {
    return switch (level) {
      SourceLogLevel.debug => theme.colorScheme.onSurfaceVariant,
      SourceLogLevel.info => Colors.blue,
      SourceLogLevel.warn => Colors.orange,
      SourceLogLevel.error => Colors.red,
    };
  }
}

class _LogFilterCapsule extends StatelessWidget {
  const _LogFilterCapsule({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? theme.colorScheme.primary : colors.mutedSurface,
          borderRadius: BorderRadius.circular(18),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: selected ? theme.colorScheme.onPrimary : colors.subtleText,
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

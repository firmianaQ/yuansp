import 'package:material_ui/material_ui.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../app/theme/app_theme.dart';

/// 通用多维筛选胶囊条（适配首页分类筛选与二级专题筛选）。
class FilterGroupBar extends StatelessWidget {
  const FilterGroupBar({
    super.key,
    required this.groups,
    required this.selectedFilters,
    required this.onChanged,
    this.horizontalPadding = 16.0,
  });

  /// 可用的筛选分组列表。
  final List<FilterGroup> groups;

  /// 当前已选筛选字典（键为 group.key，值为 option.value）。
  final Map<String, String> selectedFilters;

  /// 选中某个筛选项后的回调。
  final void Function(String groupKey, String value) onChanged;

  /// 左右水平边距。
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final visibleGroups =
        groups.where((g) => g.options.isNotEmpty).toList(growable: false);
    if (visibleGroups.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = context.appColors;

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final group in visibleGroups)
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
                itemCount: group.options.length + (group.label.isNotEmpty ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, index) {
                  if (group.label.isNotEmpty && index == 0) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Text(
                          '${group.label}:',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: colors.subtleText,
                          ),
                        ),
                      ),
                    );
                  }
                  final optionIndex =
                      group.label.isNotEmpty ? index - 1 : index;
                  final option = group.options[optionIndex];
                  final activeValue =
                      selectedFilters[group.key] ?? group.defaultValue;
                  final isSelected = activeValue == option.value;

                  final isDark = theme.brightness == Brightness.dark;
                  final radius = isDark ? 6.0 : 999.0;
                  return Center(
                    child: Material(
                      color: isSelected
                          ? (isDark
                              ? AppTheme.netflixRed.withValues(alpha: 0.2)
                              : theme.colorScheme.primary.withValues(alpha: 0.14))
                          : colors.mutedSurface,
                      borderRadius: BorderRadius.circular(radius),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(radius),
                        onTap: () => onChanged(group.key, option.value),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(radius),
                            border: Border.all(
                              color: isSelected
                                  ? (isDark
                                      ? AppTheme.netflixRed
                                      : theme.colorScheme.primary
                                          .withValues(alpha: 0.45))
                                  : colors.cardBorder,
                            ),
                          ),
                          child: Text(
                            option.label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isSelected
                                  ? (isDark
                                      ? Colors.white
                                      : theme.colorScheme.primary)
                                  : theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// 引擎类型中文标签映射工具。
String sourceEngineLabel(SourceEngineType engineType) {
  return switch (engineType) {
    SourceEngineType.catalog => '片单目录',
    SourceEngineType.cms => '苹果 CMS',
    SourceEngineType.rule => '通用规则',
    SourceEngineType.js => 'JS 沙盒',
    SourceEngineType.legacyJsV1 => '兼容 V1',
  };
}

/// 源功能能力中文标签映射工具。
String sourceCapabilityLabel(SourceCapability cap) {
  return switch (cap) {
    SourceCapability.home => '首页',
    SourceCapability.search => '搜索',
    SourceCapability.filter => '筛选',
    SourceCapability.detail => '详情',
    SourceCapability.play => '播放',
    SourceCapability.shortFeed => '短视频',
    SourceCapability.danmaku => '弹幕',
    SourceCapability.creator => '创作者',
    SourceCapability.download => '缓存',
    SourceCapability.sniff => '嗅探',
  };
}

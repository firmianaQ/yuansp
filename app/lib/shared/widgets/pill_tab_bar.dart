import 'package:material_ui/material_ui.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../app/theme/app_theme.dart';

/// 圆角药丸分类指示条（延续旧版 SlidingTabLayout 的直觉交互并演进为现代胶囊样式）。
class PillCategoryTabBar extends StatelessWidget {
  const PillCategoryTabBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
    this.horizontalPadding = 16.0,
  });

  /// 分类 Tab 列表。
  final List<CategoryTab> tabs;

  /// 当前选中的索引。
  final int selectedIndex;

  /// 切换选中回调。
  final ValueChanged<int> onSelected;

  /// 水平边距。
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    if (tabs.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = context.appColors;

    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 5),
        itemCount: tabs.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final tab = tabs[index];
          final isSelected = index == selectedIndex;

          return Material(
            color: isSelected
                ? theme.colorScheme.primary
                : colors.mutedSurface,
            borderRadius: BorderRadius.circular(999),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => onSelected(index),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isSelected
                        ? theme.colorScheme.primary
                        : colors.cardBorder,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  tab.title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? theme.colorScheme.onPrimary
                        : theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

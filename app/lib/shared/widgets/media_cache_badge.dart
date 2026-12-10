import 'package:material_ui/material_ui.dart';

import '../../core/downloads/download_models.dart';

/// 封面列表专用的「已缓存 / 缓存中」轻量标识角标。
class MediaCacheBadge extends StatelessWidget {
  const MediaCacheBadge({
    super.key,
    required this.group,
    this.compact = false,
  });

  /// 关联剧集的离线缓存汇总信息。
  final MediaDownloadGroup? group;

  /// 是否为紧凑小号卡片（如观看历史缩略图）。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final g = group;
    if (g == null) return const SizedBox.shrink();
    final label = g.badgeLabel;
    if (label.isEmpty) return const SizedBox.shrink();

    final Color bgColor;
    final IconData icon;
    if (g.isAllCompleted || (!g.isActive && g.hasCompleted && !g.hasFailed)) {
      bgColor = const Color(0xE016A34A);
      icon = Icons.offline_pin_rounded;
    } else if (g.isActive) {
      bgColor = const Color(0xD90284C7);
      icon = Icons.downloading_rounded;
    } else if (g.hasFailed) {
      bgColor = const Color(0xD9DC2626);
      icon = Icons.error_outline_rounded;
    } else {
      bgColor = const Color(0xCC4B5563);
      icon = Icons.pause_circle_outline_rounded;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 7,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(compact ? 6 : 8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            color: Colors.white,
            size: compact ? 10.5 : 12,
          ),
          SizedBox(width: compact ? 2.5 : 3.5),
          Flexible(
            child: Text(
              compact && g.isAllCompleted ? '已缓存' : label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 9.5 : 10.5,
                fontWeight: FontWeight.w700,
                height: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

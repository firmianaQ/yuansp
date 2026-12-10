import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

/// 设备屏幕形态分类。
enum DeviceFormFactor {
  /// 手机端（宽度 < 600dp）。
  mobile,

  /// 平板端（600dp <= 宽度 < 1100dp）。
  tablet,

  /// 桌面端（宽度 >= 1100dp）。
  desktop,
}

/// 响应式网格布局计算参数。
class ResponsiveGridSpec {
  const ResponsiveGridSpec({
    required this.crossAxisCount,
    required this.coverAspectRatio,
    required this.metadataHeight,
    required this.crossAxisSpacing,
    required this.mainAxisSpacing,
    required this.horizontalPadding,
    this.isCompactRow = false,
  });

  /// 网格列数。
  final int crossAxisCount;

  /// 封面区域宽高比（宽 / 高）。
  final double coverAspectRatio;

  /// 封面下方文本信息区预留高度（像素）。
  final double metadataHeight;

  /// 水平间距。
  final double crossAxisSpacing;

  /// 垂直间距。
  final double mainAxisSpacing;

  /// 左右页面边距。
  final double horizontalPadding;

  /// 是否为横向紧凑列表项。
  final bool isCompactRow;

  /// 根据可用内容宽度与系统文字缩放倍数构造防溢出的网格代理。
  SliverGridDelegateWithFixedCrossAxisCount buildSliverDelegate(
    double availableWidth, {
    double textScale = 1.0,
    bool includeHorizontalPadding = true,
  }) {
    final safeScale = textScale.clamp(1.0, 1.45);
    final usableWidth = math.max(
      120.0,
      availableWidth -
          (includeHorizontalPadding ? horizontalPadding * 2 : 0) -
          crossAxisSpacing * (crossAxisCount - 1),
    );
    final itemWidth = usableWidth / crossAxisCount;

    final double mainAxisExtent;
    if (isCompactRow) {
      mainAxisExtent = 96.0 * safeScale;
    } else {
      final coverHeight = itemWidth / coverAspectRatio;
      mainAxisExtent = coverHeight + (metadataHeight * safeScale);
    }

    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: crossAxisCount,
      crossAxisSpacing: crossAxisSpacing,
      mainAxisSpacing: mainAxisSpacing,
      mainAxisExtent: mainAxisExtent,
    );
  }
}

/// 响应式断点与语义化网格算法工具集。
abstract final class ResponsiveBreakpoints {
  /// 手机端最大宽度阈值。
  static const double mobileMaxWidth = 600.0;

  /// 平板端最大宽度阈值。
  static const double tabletMaxWidth = 1100.0;

  /// 根据逻辑像素宽度计算设备形态。
  static DeviceFormFactor formFactorForWidth(double width) {
    if (width < mobileMaxWidth) return DeviceFormFactor.mobile;
    if (width < tabletMaxWidth) return DeviceFormFactor.tablet;
    return DeviceFormFactor.desktop;
  }

  /// 获取当前上下文设备形态。
  static DeviceFormFactor of(BuildContext context) {
    return formFactorForWidth(MediaQuery.sizeOf(context).width);
  }

  /// 是否为手机端。
  static bool isMobile(BuildContext context) =>
      of(context) == DeviceFormFactor.mobile;

  /// 是否为平板端。
  static bool isTablet(BuildContext context) =>
      of(context) == DeviceFormFactor.tablet;

  /// 是否为桌面端。
  static bool isDesktop(BuildContext context) =>
      of(context) == DeviceFormFactor.desktop;

  /// 获取当前屏幕推荐水平留白。
  static double pagePaddingForWidth(double width) {
    if (width < mobileMaxWidth) return 14.0;
    if (width < tabletMaxWidth) return 20.0;
    return 28.0;
  }

  /// 根据 LayoutHint 与容器宽度动态计算列数、比例和间距。
  static ResponsiveGridSpec gridSpecFor(
    LayoutHint hint,
    double width, {
    bool hasMetadata = true,
  }) {
    final padding = pagePaddingForWidth(width);
    final spacing = width < mobileMaxWidth ? 10.0 : 14.0;

    return switch (hint) {
      LayoutHint.posterGrid => ResponsiveGridSpec(
        crossAxisCount: _posterColumns(width),
        coverAspectRatio: 0.67,
        metadataHeight: hasMetadata ? 58.0 : 0.0,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing + 4,
        horizontalPadding: padding,
      ),
      LayoutHint.landscapeGrid => ResponsiveGridSpec(
        crossAxisCount: _landscapeColumns(width),
        coverAspectRatio: 16 / 9,
        metadataHeight: hasMetadata ? 56.0 : 0.0,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing + 4,
        horizontalPadding: padding,
      ),
      LayoutHint.waterfall => ResponsiveGridSpec(
        crossAxisCount: _waterfallColumns(width),
        coverAspectRatio: 0.75,
        metadataHeight: hasMetadata ? 60.0 : 0.0,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing + 2,
        horizontalPadding: padding,
      ),
      LayoutHint.shortFeed => ResponsiveGridSpec(
        crossAxisCount: _shortFeedColumns(width),
        coverAspectRatio: 0.64,
        metadataHeight: 0.0,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing,
        horizontalPadding: padding,
      ),
      LayoutHint.compactList => ResponsiveGridSpec(
        crossAxisCount: width < 700 ? 1 : (width < 1220 ? 2 : 3),
        coverAspectRatio: 16 / 10,
        metadataHeight: 0.0,
        crossAxisSpacing: spacing,
        mainAxisSpacing: 10.0,
        horizontalPadding: padding,
        isCompactRow: true,
      ),
      LayoutHint.horizontalRail => ResponsiveGridSpec(
        crossAxisCount: _posterColumns(width),
        coverAspectRatio: 0.67,
        metadataHeight: hasMetadata ? 58.0 : 0.0,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing + 4,
        horizontalPadding: padding,
      ),
      LayoutHint.bannerCarousel => ResponsiveGridSpec(
        crossAxisCount: _landscapeColumns(width),
        coverAspectRatio: 16 / 9,
        metadataHeight: 0.0,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing,
        horizontalPadding: padding,
      ),
    };
  }

  /// 计算横向推荐栏单卡宽度。
  static double horizontalRailCardWidth(double width) {
    if (width < mobileMaxWidth) return 132.0;
    if (width < tabletMaxWidth) return 156.0;
    return 172.0;
  }

  /// 计算顶部轮播焦点横幅高度。
  static double bannerHeight(double width) {
    if (width < mobileMaxWidth) return 184.0;
    if (width < tabletMaxWidth) return 220.0;
    return 250.0;
  }

  /// 计算顶部轮播视口占用比例（平板/桌面支持左右预览相邻焦点图）。
  static double bannerViewportFraction(double width) {
    if (width < mobileMaxWidth) return 0.92;
    if (width < tabletMaxWidth) return 0.68;
    return 0.48;
  }

  static int _posterColumns(double width) {
    if (width < 360) return 2;
    if (width < mobileMaxWidth) return 3;
    if (width < 840) return 4;
    if (width < tabletMaxWidth) return 5;
    if (width < 1440) return 6;
    return 7;
  }

  static int _landscapeColumns(double width) {
    if (width < 360) return 1;
    if (width < mobileMaxWidth) return 2;
    if (width < 900) return 3;
    if (width < 1280) return 4;
    return 5;
  }

  static int _waterfallColumns(double width) {
    if (width < mobileMaxWidth) return 2;
    if (width < 880) return 3;
    if (width < 1180) return 4;
    if (width < 1480) return 5;
    return 6;
  }

  static int _shortFeedColumns(double width) {
    if (width < mobileMaxWidth) return 2;
    if (width < 880) return 3;
    if (width < 1200) return 4;
    if (width < 1500) return 5;
    return 6;
  }
}

/// 挂载在 BuildContext 上的便捷响应式判断扩展。
extension ResponsiveBuildContextX on BuildContext {
  /// 设备形态。
  DeviceFormFactor get formFactor => ResponsiveBreakpoints.of(this);

  /// 是否手机宽度。
  bool get isMobile => ResponsiveBreakpoints.isMobile(this);

  /// 是否平板宽度。
  bool get isTablet => ResponsiveBreakpoints.isTablet(this);

  /// 是否桌面宽度。
  bool get isDesktop => ResponsiveBreakpoints.isDesktop(this);
}

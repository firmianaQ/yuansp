import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// 猿视频全局语义扩展配色（通过 `Theme.of(context).extension<AppSemanticColors>()` 读取）。
@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  const AppSemanticColors({
    required this.cardBorder,
    required this.subtleText,
    required this.mutedSurface,
    required this.pillBackground,
    required this.skeletonBase,
    required this.skeletonHighlight,
    required this.success,
    required this.warning,
    required this.badgeBackground,
    required this.accentRed,
    required this.glassSurface,
  });

  /// 卡片发丝级微边框颜色。
  final Color cardBorder;

  /// 次级辅助文本颜色。
  final Color subtleText;

  /// 轻量容器底色。
  final Color mutedSurface;

  /// 胶囊标签背景色。
  final Color pillBackground;

  /// 骨架屏底色。
  final Color skeletonBase;

  /// 骨架屏流光高光色。
  final Color skeletonHighlight;

  /// 成功状态色。
  final Color success;

  /// 提示警告色。
  final Color warning;

  /// 封面角标半透明底色。
  final Color badgeBackground;

  /// 短视频红心收藏与焦点强调色。
  final Color accentRed;

  /// 毛玻璃轻浮层底色。
  final Color glassSurface;

  /// Pure Studio Light 极简工作室浅色语义色板。
  static const light = AppSemanticColors(
    cardBorder: Color(0xFFEAECEF),
    subtleText: Color(0xFF6C7280),
    mutedSurface: Color(0xFFF0F2F5),
    pillBackground: Color(0xFFECEEF2),
    skeletonBase: Color(0xFFECEEF3),
    skeletonHighlight: Color(0xFFF7F8FB),
    success: Color(0xFF10B981),
    warning: Color(0xFFF59E0B),
    badgeBackground: Color(0xB8111318),
    accentRed: Color(0xFFFF2E54),
    glassSurface: Color(0xE0FFFFFF),
  );

  /// Obsidian Cinema Dark 极简黑曜影院深色语义色板（对标 Netflix #141414 / #E50914）。
  static const dark = AppSemanticColors(
    cardBorder: Color(0xFF2A2A2A),
    subtleText: Color(0xFFA3A3A3),
    mutedSurface: Color(0xFF222222),
    pillBackground: Color(0xFF262626),
    skeletonBase: Color(0xFF1F1F1F),
    skeletonHighlight: Color(0xFF2C2C2C),
    success: Color(0xFF46D369),
    warning: Color(0xFFFBBF24),
    badgeBackground: Color(0xCC0A0A0A),
    accentRed: Color(0xFFE50914),
    glassSurface: Color(0xD9141414),
  );

  @override
  AppSemanticColors copyWith({
    Color? cardBorder,
    Color? subtleText,
    Color? mutedSurface,
    Color? pillBackground,
    Color? skeletonBase,
    Color? skeletonHighlight,
    Color? success,
    Color? warning,
    Color? badgeBackground,
    Color? accentRed,
    Color? glassSurface,
  }) {
    return AppSemanticColors(
      cardBorder: cardBorder ?? this.cardBorder,
      subtleText: subtleText ?? this.subtleText,
      mutedSurface: mutedSurface ?? this.mutedSurface,
      pillBackground: pillBackground ?? this.pillBackground,
      skeletonBase: skeletonBase ?? this.skeletonBase,
      skeletonHighlight: skeletonHighlight ?? this.skeletonHighlight,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      badgeBackground: badgeBackground ?? this.badgeBackground,
      accentRed: accentRed ?? this.accentRed,
      glassSurface: glassSurface ?? this.glassSurface,
    );
  }

  @override
  AppSemanticColors lerp(
    covariant ThemeExtension<AppSemanticColors>? other,
    double t,
  ) {
    if (other is! AppSemanticColors) return this;
    return AppSemanticColors(
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t) ?? cardBorder,
      subtleText: Color.lerp(subtleText, other.subtleText, t) ?? subtleText,
      mutedSurface:
          Color.lerp(mutedSurface, other.mutedSurface, t) ?? mutedSurface,
      pillBackground:
          Color.lerp(pillBackground, other.pillBackground, t) ?? pillBackground,
      skeletonBase:
          Color.lerp(skeletonBase, other.skeletonBase, t) ?? skeletonBase,
      skeletonHighlight:
          Color.lerp(skeletonHighlight, other.skeletonHighlight, t) ??
          skeletonHighlight,
      success: Color.lerp(success, other.success, t) ?? success,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      badgeBackground:
          Color.lerp(badgeBackground, other.badgeBackground, t) ??
          badgeBackground,
      accentRed: Color.lerp(accentRed, other.accentRed, t) ?? accentRed,
      glassSurface:
          Color.lerp(glassSurface, other.glassSurface, t) ?? glassSurface,
    );
  }
}

/// 便捷上下文读取主题语义色板扩展。
extension AppThemeContextX on BuildContext {
  /// 读取当前亮度对应的语义扩展色板。
  AppSemanticColors get appColors {
    final ext = Theme.of(this).extension<AppSemanticColors>();
    if (ext != null) return ext;
    final isDark = Theme.of(this).brightness == Brightness.dark;
    return isDark ? AppSemanticColors.dark : AppSemanticColors.light;
  }
}

/// 猿视频极简 Studio / Cinema Material 3 主题体系。
abstract final class AppTheme {
  /// 亮色高对比主色调（墨黑）。
  static const Color lightPrimaryInk = Color(0xFF14161D);

  /// 暗色高对比主色调（纯白）。
  static const Color darkPrimaryInk = Color(0xFFFFFFFF);

  /// 品牌点缀与 Netflix 影院红。
  static const Color accentCoral = Color(0xFFE50914);
  static const Color netflixRed = Color(0xFFE50914);
  static const Color netflixBlack = Color(0xFF141414);
  static const Color netflixSurface = Color(0xFF181818);
  static const Color netflixCard = Color(0xFF1F1F1F);

  /// 兼容旧引用保留的品牌辅色。
  static const Color primaryIndigo = lightPrimaryInk;
  static const Color legacyIndigo = Color(0xFF3F51B5);
  static const Color accentCobalt = Color(0xFF2563EB);

  /// 浅色主题极简冷白画布与纯白卡片。
  static const Color lightBackground = Color(0xFFF7F8FA);
  static const Color lightCard = Color(0xFFFFFFFF);

  /// 深色主题黑曜影院画布（Netflix #141414 / #181818）。
  static const Color darkBackground = netflixBlack;
  static const Color darkCard = netflixSurface;

  /// 影院播放器纯黑沉浸背景与控件渐变常量。
  static const Color cinemaBlack = Color(0xFF000000);
  static const Color cinemaOverlay = Color(0xCC11131B);
  static const Color cinemaScrim = Color(0xB8000000);

  /// 构建 Pure Studio Light 浅色主题。
  static ThemeData light() {
    const colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: lightPrimaryInk,
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFECEEF2),
      onPrimaryContainer: Color(0xFF111318),
      secondary: Color(0xFF525866),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFF0F2F5),
      onSecondaryContainer: Color(0xFF1F232B),
      tertiary: accentCoral,
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFFFE4EA),
      onTertiaryContainer: Color(0xFF7F1D32),
      error: Color(0xFFDC2626),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFEE2E2),
      onErrorContainer: Color(0xFF7F1D1D),
      surface: lightBackground,
      onSurface: Color(0xFF111318),
      surfaceContainerLowest: lightCard,
      surfaceContainerLow: Color(0xFFFAFBFD),
      surfaceContainer: Color(0xFFF2F4F7),
      surfaceContainerHigh: Color(0xFFECEEF3),
      surfaceContainerHighest: Color(0xFFE5E8EE),
      onSurfaceVariant: Color(0xFF6C7280),
      outline: Color(0xFFD5D9E2),
      outlineVariant: Color(0xFFEAECEF),
      shadow: Color(0x0F09090B),
      scrim: Color(0x6609090B),
      inverseSurface: Color(0xFF14151A),
      onInverseSurface: Color(0xFFF4F5F8),
      inversePrimary: darkPrimaryInk,
    );

    return _buildTheme(
      colorScheme: colorScheme,
      semanticColors: AppSemanticColors.light,
      scaffoldBackground: lightBackground,
      cardBackground: lightCard,
      dividerColor: const Color(0xFFEAECEF),
      overlayStyle: SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: lightCard,
      ),
    );
  }

  /// 构建 Obsidian Cinema Dark 深色影院主题（Netflix #141414 体系）。
  static ThemeData dark() {
    const colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: darkPrimaryInk,
      onPrimary: Color(0xFF0A0A0A),
      primaryContainer: Color(0xFF2A2A2A),
      onPrimaryContainer: Color(0xFFFFFFFF),
      secondary: Color(0xFFB3B3B3),
      onSecondary: Color(0xFF141414),
      secondaryContainer: Color(0xFF262626),
      onSecondaryContainer: Color(0xFFF5F5F5),
      tertiary: netflixRed,
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFF450A0E),
      onTertiaryContainer: Color(0xFFFFD6D8),
      error: Color(0xFFF87171),
      onError: Color(0xFF3F0D0D),
      errorContainer: Color(0xFF5C1919),
      onErrorContainer: Color(0xFFFEE2E2),
      surface: darkBackground,
      onSurface: Color(0xFFF5F5F5),
      surfaceContainerLowest: Color(0xFF0F0F0F),
      surfaceContainerLow: Color(0xFF161616),
      surfaceContainer: darkCard,
      surfaceContainerHigh: Color(0xFF222222),
      surfaceContainerHighest: Color(0xFF2C2C2C),
      onSurfaceVariant: Color(0xFFA3A3A3),
      outline: Color(0xFF3A3A3A),
      outlineVariant: Color(0xFF262626),
      shadow: Color(0x80000000),
      scrim: Color(0xB8000000),
      inverseSurface: Color(0xFFF5F5F5),
      onInverseSurface: Color(0xFF141414),
      inversePrimary: lightPrimaryInk,
    );

    return _buildTheme(
      colorScheme: colorScheme,
      semanticColors: AppSemanticColors.dark,
      scaffoldBackground: darkBackground,
      cardBackground: darkCard,
      dividerColor: const Color(0xFF262626),
      overlayStyle: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: darkCard,
      ),
    );
  }

  /// 构建全屏纯黑影院主题（供沉浸播放器界面包裹）。
  static ThemeData cinemaDark() {
    final base = dark();
    return base.copyWith(
      scaffoldBackgroundColor: cinemaBlack,
      canvasColor: cinemaBlack,
      colorScheme: base.colorScheme.copyWith(
        surface: cinemaBlack,
        surfaceContainerLowest: cinemaBlack,
      ),
    );
  }

  /// 将 ThemeMode 枚举转换为中文标签。
  static String themeModeLabel(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => '跟随系统',
      ThemeMode.light => '浅色',
      ThemeMode.dark => '深色',
    };
  }

  /// 在 跟随系统 -> 浅色 -> 深色 之间循环切换主题。
  static ThemeMode nextThemeMode(ThemeMode current) {
    return switch (current) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
  }

  static ThemeData _buildTheme({
    required ColorScheme colorScheme,
    required AppSemanticColors semanticColors,
    required Color scaffoldBackground,
    required Color cardBackground,
    required Color dividerColor,
    required SystemUiOverlayStyle overlayStyle,
  }) {
    final hairlineBorder = BorderSide(color: semanticColors.cardBorder, width: 0.75);

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBackground,
      dividerColor: dividerColor,
      extensions: [semanticColors],
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBackground,
        foregroundColor: colorScheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        systemOverlayStyle: overlayStyle,
        titleTextStyle: TextStyle(
          color: colorScheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
      ),
      cardTheme: CardThemeData(
        color: cardBackground,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: hairlineBorder,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardBackground,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: hairlineBorder,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardBackground,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: dividerColor,
        thickness: 0.75,
        space: 1,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cardBackground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 60,
        indicatorColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return IconThemeData(color: colorScheme.onSurface, size: 23);
          }
          return IconThemeData(color: semanticColors.subtleText, size: 22);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return TextStyle(
              color: colorScheme.onSurface,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            );
          }
          return TextStyle(
            color: semanticColors.subtleText,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: cardBackground,
        indicatorColor: semanticColors.mutedSurface,
        selectedIconTheme: IconThemeData(color: colorScheme.onSurface, size: 22),
        unselectedIconTheme: IconThemeData(
          color: semanticColors.subtleText,
          size: 21,
        ),
        selectedLabelTextStyle: TextStyle(
          color: colorScheme.onSurface,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: semanticColors.subtleText,
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        labelColor: colorScheme.onSurface,
        unselectedLabelColor: semanticColors.subtleText,
        labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        unselectedLabelStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: semanticColors.mutedSurface,
        selectedColor: colorScheme.primary,
        checkmarkColor: colorScheme.onPrimary,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        labelStyle: TextStyle(
          color: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colorScheme.onPrimary
                : colorScheme.onSurface,
          ),
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: TextStyle(
          color: colorScheme.onPrimary,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: semanticColors.mutedSurface,
        hintStyle: TextStyle(color: semanticColors.subtleText, fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          elevation: const WidgetStatePropertyAll(0),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.onSurface,
          side: hairlineBorder,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: colorScheme.inverseSurface,
        contentTextStyle: TextStyle(
          color: colorScheme.onInverseSurface,
          fontSize: 13,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

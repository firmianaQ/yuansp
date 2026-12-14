import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/app_providers.dart';
import '../features/player/application/windows_series.dart';
import 'router.dart';
import 'theme/app_theme.dart';

/// 猿视频全平台跨端应用根组件（接入主题模式切换、中文本地化与 GoRouter 路由表）。
class YuanspApp extends ConsumerWidget {
  const YuanspApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 全局激活 Android 离线下载前台服务保活监听与局域网 Web 控制台
    ref.watch(downloadForegroundBridgeProvider);
    ref.watch(lanWebConsoleProvider);
    final rawThemeMode =
        ref.watch(appSettingsProvider).value?.themeMode ?? ThemeMode.system;
    final themeMode =
        rawThemeMode == ThemeMode.system && ref.watch(windowsSeriesProvider)
            ? ThemeMode.dark
            : rawThemeMode;
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: '猿视频',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      routerConfig: router,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('zh', 'TW'),
        Locale('en', 'US'),
      ],
      locale: const Locale('zh', 'CN'),
    );
  }
}

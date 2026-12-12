import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/navigation/app_routes.dart';
import '../features/home/presentation/creator_profile_page.dart';
import '../features/home/presentation/tag_list_page.dart';
import '../features/library/presentation/library_page.dart';
import '../features/local/presentation/local_player_home_page.dart';
import '../features/mine/presentation/mine_page.dart';
import '../features/player/presentation/direct_play_page.dart';
import '../features/player/presentation/short_feed_player_page.dart';
import '../features/player/presentation/video_detail_player_page.dart';
import '../features/player/presentation/windows_series_page.dart';
import '../features/search/presentation/search_page.dart';
import '../features/sources/presentation/source_feed_page.dart';
import '../features/sources/presentation/source_import_preview_page.dart';
import '../features/sources/presentation/source_logs_page.dart';
import '../features/sources/presentation/sources_hub_page.dart';
import '../features/toolbox/presentation/toolbox_page.dart';
import '../shared/widgets/state_views.dart';

/// 全局应用路由实例 Provider（无底部导航栏的极简单主屏 + 二三级沉浸功能页）。
final appRouterProvider = Provider<GoRouter>((ref) {
  final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: AppRoutePaths.home,
    errorBuilder: (context, state) => _RouteFallbackPage(
      title: '页面不存在',
      message: '未找到对应路由路径：${state.uri}',
    ),
    routes: [
      GoRoute(
        path: AppRoutePaths.home,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const LocalPlayerHomePage(),
      ),
      GoRoute(
        path: AppRoutePaths.sources,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const SourcesHubPage(),
      ),
      GoRoute(
        path: AppRoutePaths.mine,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const MinePage(),
      ),
      GoRoute(
        path: AppRoutePaths.sourceFeed,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<SourceFeedRouteArgs>(state);
          if (args == null) {
            return const _RouteFallbackPage(
              title: '缺少视频源参数',
              message: '未接收到有效的视频源信息，请从「视频源」页面重新打开。',
            );
          }
          return SourceFeedPage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.sourcePreview,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<SourceImportPreviewArgs>(state);
          if (args == null) {
            return const _RouteFallbackPage(
              title: '缺少配置参数',
              message: '未接收到有效的配置文件，请从「视频源」重新选择。',
            );
          }
          return SourceImportPreviewPage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.shortFeed,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<ShortFeedRouteArgs>(state);
          if (args == null) {
            return const _RouteFallbackPage(
              title: '缺少视频队列参数',
              message: '未接收到有效的播放列表参数，请从本地视频或源页面重新进入。',
            );
          }
          return ShortFeedPlayerPage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.windowsSeries,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<DetailRouteArgs>(state);
          return args == null
              ? const _RouteFallbackPage(
                  title: '缺少剧集参数',
                  message: '请从搜索结果重新打开剧集。',
                )
              : WindowsSeriesPage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.detail,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<DetailRouteArgs>(state);
          if (args == null) {
            return const _RouteFallbackPage(
              title: '缺少影片参数',
              message: '未接收到有效的详情页播放参数，请重新进入。',
            );
          }
          return VideoDetailPlayerPage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.library,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final tabIdx =
              int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
          return LibraryPage(initialTabIndex: tabIdx.clamp(0, 1));
        },
      ),
      GoRoute(
        path: AppRoutePaths.downloads,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const ToolboxPage(),
      ),
      GoRoute(
        path: AppRoutePaths.settings,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const MinePage(),
      ),
      GoRoute(
        path: AppRoutePaths.tag,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<TagListRouteArgs>(state);
          if (args == null) {
            return const _RouteFallbackPage(
              title: '缺少专题参数',
              message: '未接收到有效的专题或标签参数，请重新进入。',
            );
          }
          return TagListPage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.creator,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<CreatorRouteArgs>(state);
          if (args == null) {
            return const _RouteFallbackPage(
              title: '缺少创作者参数',
              message: '未接收到有效的创作者信息参数，请重新进入。',
            );
          }
          return CreatorProfilePage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.search,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<SearchRouteArgs>(state);
          return SearchPage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.sourceLogs,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const SourceLogsPage(),
      ),
      GoRoute(
        path: AppRoutePaths.directPlay,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final args = _extractExtra<DirectPlayRouteArgs>(state);
          if (args == null) {
            return const _RouteFallbackPage(
              title: '缺少直链播放参数',
              message: '未接收到流媒体地址，请重新输入播放链接。',
            );
          }
          return DirectPlayPage(args: args);
        },
      ),
      GoRoute(
        path: AppRoutePaths.localVideos,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const LocalPlayerHomePage(),
      ),
    ],
  );

  ref.onDispose(router.dispose);
  return router;
});

/// 强类型安全提取路由透传参数。
T? _extractExtra<T>(GoRouterState state) {
  final extra = state.extra;
  return extra is T ? extra : null;
}

/// 路由参数缺失或路径无效时的友好兜底页面。
class _RouteFallbackPage extends StatelessWidget {
  const _RouteFallbackPage({
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: AppEmptyView(
        icon: Icons.explore_off_outlined,
        title: title,
        subtitle: message,
        actionLabel: '返回首页',
        onAction: () => context.go(AppRoutePaths.home),
      ),
    );
  }
}

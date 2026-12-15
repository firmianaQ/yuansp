import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/downloads/media_cache_actions.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/media_card.dart';
import '../../../shared/widgets/media_cover_image.dart';
import '../../../shared/widgets/responsive_breakpoints.dart';
import '../../../shared/widgets/section_renderer.dart';
import '../../../shared/widgets/state_views.dart';

/// 创作者个人主页与作品集页面（支持单列列表与多列网格排版切换）。
class CreatorProfilePage extends ConsumerStatefulWidget {
  const CreatorProfilePage({
    super.key,
    required this.args,
  });

  /// 页面路由参数。
  final CreatorRouteArgs args;

  @override
  ConsumerState<CreatorProfilePage> createState() => _CreatorProfilePageState();
}

class _CreatorProfilePageState extends ConsumerState<CreatorProfilePage> {
  final ScrollController _scrollController = ScrollController();

  bool _singleColumnMode = false;
  bool _loadingProfile = true;
  Object? _profileError;
  CreatorProfile? _profile;

  bool _loadingWorks = true;
  bool _loadingMore = false;
  Object? _worksError;
  List<MediaItem> _works = const [];
  bool _hasMore = false;
  int _nextPage = 2;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadAll();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_loadingWorks || _loadingMore || !_hasMore) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 260) {
      _loadWorks(loadMore: true);
    }
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadProfile(),
      _loadWorks(),
    ]);
  }

  Future<void> _loadProfile() async {
    setState(() {
      _loadingProfile = true;
      _profileError = null;
    });
    try {
      final service = ref.read(sourceExecutionServiceProvider);
      final profile = await service.loadCreatorProfile(
        widget.args.source,
        widget.args.creatorId,
      );
      if (!mounted) return;
      setState(() {
        _loadingProfile = false;
        _profile = profile;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingProfile = false;
        _profileError = e;
      });
    }
  }

  Future<void> _loadWorks({bool loadMore = false}) async {
    final pageNum = loadMore ? _nextPage : 1;
    setState(() {
      if (loadMore) {
        _loadingMore = true;
      } else {
        _loadingWorks = true;
        _worksError = null;
      }
    });

    try {
      final service = ref.read(sourceExecutionServiceProvider);
      final page = await service.loadSectionPage(
        widget.args.source,
        PageTarget(
          type: 'creator',
          id: widget.args.creatorId,
          title: _profile?.name ?? widget.args.creatorName,
        ),
        page: pageNum,
      );
      if (!mounted) return;

      final items = page.allItems;
      setState(() {
        if (loadMore) {
          _loadingMore = false;
          _works = [..._works, ...items];
        } else {
          _loadingWorks = false;
          _works = items;
        }
        _hasMore = page.hasMore;
        _nextPage = page.nextPage ?? (pageNum + 1);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (loadMore) {
          _loadingMore = false;
        } else {
          _loadingWorks = false;
          _worksError = e;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayName =
        _profile?.name.isNotEmpty == true
            ? _profile!.name
            : (widget.args.creatorName ?? '创作者主页');
    final avatar = _profile?.avatar ?? widget.args.creatorAvatar;

    return Scaffold(
      appBar: AppBar(
        title: Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: _singleColumnMode ? '切换多列网格' : '切换单列列表',
            onPressed: () {
              setState(() => _singleColumnMode = !_singleColumnMode);
            },
            icon: Icon(
              _singleColumnMode
                  ? Icons.grid_view_rounded
                  : Icons.view_agenda_outlined,
            ),
          ),
          IconButton(
            tooltip: '刷新主页',
            onPressed: _loadAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final padding = ResponsiveBreakpoints.pagePaddingForWidth(width);

          return RefreshIndicator(
            onRefresh: _loadAll,
            child: CustomScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(padding, 12, padding, 16),
                    child: _CreatorHeroCard(
                      name: displayName,
                      creatorId: widget.args.creatorId,
                      sourceName: widget.args.source.name,
                      avatar: avatar,
                      profile: _profile,
                      loadingProfile: _loadingProfile,
                      profileError: _profileError,
                      onRetryProfile: _loadProfile,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(padding, 4, padding, 12),
                    child: Row(
                      children: [
                        const Expanded(
                          child: SectionHeader(title: '作品集'),
                        ),
                        SegmentedButton<bool>(
                          showSelectedIcon: false,
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          segments: const [
                            ButtonSegment<bool>(
                              value: false,
                              icon: Icon(Icons.grid_view_rounded, size: 16),
                              label: Text('网格'),
                            ),
                            ButtonSegment<bool>(
                              value: true,
                              icon: Icon(Icons.view_agenda_outlined, size: 16),
                              label: Text('单列'),
                            ),
                          ],
                          selected: {_singleColumnMode},
                          onSelectionChanged: (set) {
                            setState(() => _singleColumnMode = set.first);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                if (_loadingWorks)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: AppLoadingView(message: '正在加载创作者作品...'),
                  )
                else if (_worksError != null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: AppErrorView(
                      error: _worksError!,
                      title: '作品列表加载失败',
                      onRetry: () => _loadWorks(),
                    ),
                  )
                else if (_works.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: AppEmptyView(
                      icon: Icons.video_collection_outlined,
                      title: '暂无公开作品',
                      subtitle: '该创作者当前源下尚未返回作品数据。',
                      actionLabel: '刷新',
                      onAction: () => _loadWorks(),
                    ),
                  )
                else ...[
                  if (_singleColumnMode)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: padding),
                      sliver: SliverList.separated(
                        itemCount: _works.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final item = _works[index];
                          return MediaCard(
                            item: item,
                            layoutHint: LayoutHint.compactList,
                            onTap: () => navigateByMediaItem(
                              context,
                              widget.args.source,
                              item,
                              _works,
                            ),
                            onLongPress: item.nextTarget != null
                                ? null
                                : () => showMediaLongPressActionSheet(
                                      context,
                                      ref: ref,
                                      source: widget.args.source,
                                      item: item,
                                      onPlay: () => navigateByMediaItem(
                                        context,
                                        widget.args.source,
                                        item,
                                        _works,
                                      ),
                                    ),
                          );
                        },
                      ),
                    )
                  else
                    ...buildSectionSlivers(
                      context: context,
                      source: widget.args.source,
                      section: ContentSection(
                        id: 'creator_works',
                        layoutHint: LayoutHint.posterGrid,
                        items: _works,
                      ),
                      availableWidth: width,
                    ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 22),
                      child: Center(
                        child: _loadingMore
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                ),
                              )
                            : _hasMore
                            ? TextButton(
                                onPressed: () => _loadWorks(loadMore: true),
                                child: const Text('加载更多作品'),
                              )
                            : Text(
                                '已加载全部作品',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: context.appColors.subtleText,
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CreatorHeroCard extends StatelessWidget {
  const _CreatorHeroCard({
    required this.name,
    required this.creatorId,
    required this.sourceName,
    required this.avatar,
    required this.profile,
    required this.loadingProfile,
    required this.profileError,
    required this.onRetryProfile,
  });

  final String name;
  final String creatorId;
  final String sourceName;
  final MediaResource? avatar;
  final CreatorProfile? profile;
  final bool loadingProfile;
  final Object? profileError;
  final VoidCallback onRetryProfile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 136,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (profile?.banner != null)
                  MediaCoverImage(resource: profile!.banner, fit: BoxFit.cover)
                else
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: theme.brightness == Brightness.dark
                            ? [
                                AppTheme.netflixRed.withValues(alpha: 0.55),
                                const Color(0xFF1A1012),
                                AppTheme.netflixBlack,
                              ]
                            : [
                                theme.colorScheme.primary.withValues(alpha: 0.85),
                                AppTheme.accentCobalt.withValues(alpha: 0.72),
                              ],
                      ),
                    ),
                  ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Color(0x66000000),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.48),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      sourceName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colorScheme.primary.withValues(
                            alpha: 0.4,
                          ),
                          width: 2,
                        ),
                      ),
                      child: MediaCoverImage(
                        resource: avatar,
                        width: 60,
                        height: 60,
                        borderRadius: BorderRadius.circular(30),
                        placeholderIcon: Icons.person_outline_rounded,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'ID: $creatorId',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.subtleText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (loadingProfile)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else if (profileError != null)
                      IconButton(
                        tooltip: '重试获取创作者信息',
                        onPressed: onRetryProfile,
                        icon: Icon(
                          Icons.refresh_rounded,
                          color: theme.colorScheme.error,
                        ),
                      ),
                  ],
                ),
                if (profile != null && profile!.bio.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    profile!.bio.trim(),
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.48,
                      color: colors.subtleText,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: colors.mutedSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.cardBorder),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _StatMetric(
                        label: '作品',
                        value: formatCompactCount(profile?.videoCount ?? 0),
                      ),
                      Container(width: 1, height: 24, color: colors.cardBorder),
                      _StatMetric(
                        label: '粉丝',
                        value: formatCompactCount(profile?.followerCount ?? 0),
                      ),
                      Container(width: 1, height: 24, color: colors.cardBorder),
                      _StatMetric(
                        label: '关注',
                        value: formatCompactCount(profile?.followingCount ?? 0),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatMetric extends StatelessWidget {
  const _StatMetric({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: colors.subtleText,
          ),
        ),
      ],
    );
  }
}

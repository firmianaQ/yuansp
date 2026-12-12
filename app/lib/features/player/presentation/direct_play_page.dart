import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../core/navigation/app_routes.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/window/desktop_window_service.dart';
import '../widgets/dlna_cast_sheet.dart';
import '../widgets/ysp_player_surface.dart';

/// 形态 C：直链、本地文件与离线已完成任务的独立全功能播放页。
class DirectPlayPage extends ConsumerStatefulWidget {
  const DirectPlayPage({super.key, required this.args});

  /// 直链/本地播放参数。
  final DirectPlayRouteArgs args;

  @override
  ConsumerState<DirectPlayPage> createState() => _DirectPlayPageState();
}

class _DirectPlayPageState extends ConsumerState<DirectPlayPage> {
  late final YspPlayerController _playerController;
  late final DesktopWindowService _windowService;
  late PlayableStream _currentStream;
  late String _currentTitle;
  bool _isDesktopFullscreen = false;
  bool _isTheaterMode = false;

  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _refererController = TextEditingController();
  final TextEditingController _uaController = TextEditingController();
  StreamFormat _selectedFormat = StreamFormat.auto;

  @override
  void initState() {
    super.initState();
    _currentStream = widget.args.stream;
    _currentTitle = widget.args.title;
    _urlController.text = _currentStream.url;
    _refererController.text = _currentStream.headers['Referer'] ?? '';
    _uaController.text = _currentStream.headers['User-Agent'] ?? '';
    _selectedFormat = _currentStream.format;

    _windowService = ref.read(desktopWindowServiceProvider);
    _isDesktopFullscreen = _windowService.isFullScreen.value;
    _windowService.isFullScreen.addListener(_onDesktopFullScreenChanged);
    _windowService.setPlayingTitle(_currentTitle);

    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    _playerController = YspPlayerController(initialSettings: settings);

    if (_currentStream.url.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openCurrentStream();
      });
    }
  }

  @override
  void dispose() {
    _windowService.isFullScreen.removeListener(_onDesktopFullScreenChanged);
    _windowService.exitFullScreenIfNeeded();
    _windowService.resetTitle();
    _urlController.dispose();
    _refererController.dispose();
    _uaController.dispose();
    _playerController.dispose();
    super.dispose();
  }

  void _onDesktopFullScreenChanged() {
    final next = _windowService.isFullScreen.value;
    if (mounted && _isDesktopFullscreen != next) {
      setState(() => _isDesktopFullscreen = next);
    }
  }

  void _toggleDesktopFullscreen() {
    _windowService.toggleFullScreen();
  }

  void _exitDesktopFullscreen() {
    _windowService.setFullScreen(false);
  }

  void _toggleTheaterMode() {
    if (_isDesktopFullscreen) return;
    setState(() => _isTheaterMode = !_isTheaterMode);
    _playerController.onToast?.call(
      _isTheaterMode ? '已进入剧场模式 (W 还原)' : '已退出剧场模式',
    );
  }

  Future<void> _openCurrentStream() async {
    final proxy = ref.read(mediaProxyProvider);
    await _playerController.openStream(
      _currentStream,
      proxyServer: proxy,
      preferOfflineCache: false,
    );
  }

  void _applyCustomStreamAndPlay() {
    final rawUrl = _urlController.text.trim();
    if (rawUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入有效的视频流地址或本地文件路径')),
      );
      return;
    }
    final headers = <String, String>{..._currentStream.headers};
    if (_refererController.text.trim().isNotEmpty) {
      headers['Referer'] = _refererController.text.trim();
    } else {
      headers.remove('Referer');
    }
    if (_uaController.text.trim().isNotEmpty) {
      headers['User-Agent'] = _uaController.text.trim();
    } else {
      headers.remove('User-Agent');
    }

    setState(() {
      _currentStream = _currentStream.copyWith(
        url: rawUrl,
        format: _selectedFormat,
        headers: headers,
      );
    });
    _windowService.setPlayingTitle(_currentTitle);
    _openCurrentStream();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 880;
    final hasUrl = _currentStream.url.trim().isNotEmpty;

    final playerArea = Container(
      color: Colors.black,
      child: YspPlayerSurface(
        controller: _playerController,
        title: _currentTitle,
        subtitle: widget.args.subtitle ?? _currentStream.format.name.toUpperCase(),
        isFullscreen: _isDesktopFullscreen,
        showBackButton: true,
        onToggleFullscreen:
            _windowService.isSupported ? _toggleDesktopFullscreen : null,
        onExitFullscreen:
            _windowService.isSupported ? _exitDesktopFullscreen : null,
        isTheaterMode: _isTheaterMode,
        onToggleTheaterMode: _toggleTheaterMode,
        onRequestRetry: _openCurrentStream,
      ),
    );

    final infoPanel = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _currentTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (widget.args.subtitle != null &&
                    widget.args.subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    widget.args.subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: !hasUrl
                          ? null
                          : () {
                              showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                constraints: const BoxConstraints(maxWidth: 560),
                                builder: (_) => DlnaCastSheet(
                                  stream: _currentStream,
                                  title: _currentTitle,
                                  currentPosition: _playerController.position,
                                  totalDuration: _playerController.duration,
                                ),
                              );
                            },
                      icon: const Icon(Icons.cast_rounded, size: 18),
                      label: const Text('DLNA 投屏'),
                    ),
                    OutlinedButton.icon(
                      onPressed: !hasUrl
                          ? null
                          : () async {
                              await Clipboard.setData(
                                ClipboardData(text: _currentStream.url),
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('已复制当前播放路径')),
                                );
                              }
                            },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('复制地址'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '直链参数微调与重新起播',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _urlController,
                  decoration: const InputDecoration(
                    labelText: '媒体直链 URL / 本地路径',
                    hintText: 'https://...m3u8 或 /storage/...mp4',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<StreamFormat>(
                  initialValue: _selectedFormat,
                  decoration: const InputDecoration(
                    labelText: '流封装格式',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: StreamFormat.values
                      .map(
                        (f) => DropdownMenuItem(
                          value: f,
                          child: Text(f.name.toUpperCase()),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedFormat = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _refererController,
                  decoration: const InputDecoration(
                    labelText: '自定义 Referer（可选）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _uaController,
                  decoration: const InputDecoration(
                    labelText: '自定义 User-Agent（可选）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _applyCustomStreamAndPlay,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('应用参数并起播'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    final hideSidePanel = _isDesktopFullscreen || _isTheaterMode;
    final body = (isWide || _isDesktopFullscreen)
        ? SafeArea(
            top: !_isDesktopFullscreen,
            bottom: !_isDesktopFullscreen,
            left: !_isDesktopFullscreen,
            right: !_isDesktopFullscreen,
            child: Row(
              children: [
                Expanded(
                  flex: hideSidePanel ? 100 : 64,
                  child: playerArea,
                ),
                if (!hideSidePanel)
                  Expanded(
                    flex: 36,
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(
                            color: theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.4),
                          ),
                        ),
                      ),
                      child: infoPanel,
                    ),
                  ),
              ],
            ),
          )
        : Column(
            children: [
              Container(
                color: Colors.black,
                child: SafeArea(
                  bottom: false,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: playerArea,
                  ),
                ),
              ),
              Expanded(child: infoPanel),
            ],
          );

    return PopScope(
      canPop: !_isDesktopFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isDesktopFullscreen) {
          _exitDesktopFullscreen();
        }
      },
      child: Scaffold(
        backgroundColor: _isDesktopFullscreen ? Colors.black : null,
        body: body,
      ),
    );
  }
}

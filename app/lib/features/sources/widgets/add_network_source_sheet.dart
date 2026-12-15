import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/providers/app_providers.dart';
import '../../../shared/widgets/series_design_system.dart';

/// 正规私有云、局域网共享与个人媒体库协议类型定义。
enum NetworkSourceProtocol {
  webdav(
    key: 'webdav',
    title: 'WebDAV',
    subtitle: '群晖 / 飞牛 / 极空间 / Alist 等标准协议',
    icon: Icons.cloud_queue_rounded,
  ),
  smb(
    key: 'smb',
    title: 'SMB / NAS',
    subtitle: '局域网 NAS 与电脑共享文件夹',
    icon: Icons.dns_outlined,
  ),
  ftp(
    key: 'ftp',
    title: 'FTP / FTPS',
    subtitle: '标准文件传输协议服务器',
    icon: Icons.folder_shared_outlined,
  ),
  emby(
    key: 'emby',
    title: 'Emby',
    subtitle: '自建 Emby 个人媒体服务器',
    icon: Icons.video_library_outlined,
  ),
  jellyfin(
    key: 'jellyfin',
    title: 'Jellyfin',
    subtitle: '开源家庭影院与个人片库',
    icon: Icons.live_tv_outlined,
  ),
  plex(
    key: 'plex',
    title: 'Plex',
    subtitle: 'Plex 个人影音媒体服务',
    icon: Icons.movie_filter_outlined,
  ),
  m3u(
    key: 'm3u',
    title: 'M3U 播放列表',
    subtitle: '局域网及个人 M3U / IPTV 列表',
    icon: Icons.playlist_play_rounded,
  );

  const NetworkSourceProtocol({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  /// 协议内部标识。
  final String key;

  /// 中文展示名称。
  final String title;

  /// 一句话描述。
  final String subtitle;

  /// 协议图标。
  final IconData icon;
}

/// 弹出添加指定正规网络媒体源的连接表单弹窗。
Future<String?> showAddNetworkSourceSheet(
  BuildContext context,
  NetworkSourceProtocol protocol,
) {
  return showAdaptiveSheetOrDialog<String?>(
    context: context,
    maxWidth: 540,
    transparentMobileSheet: true,
    builder: (_) => AddNetworkSourceSheet(protocol: protocol),
  );
}

/// 正规多协议视频源添加表单（支持 WebDAV / SMB / FTP / Emby / Jellyfin / Plex / M3U）。
class AddNetworkSourceSheet extends ConsumerStatefulWidget {
  const AddNetworkSourceSheet({super.key, required this.protocol});

  /// 当前要添加的视频源协议类型。
  final NetworkSourceProtocol protocol;

  @override
  ConsumerState<AddNetworkSourceSheet> createState() =>
      _AddNetworkSourceSheetState();
}

class _AddNetworkSourceSheetState extends ConsumerState<AddNetworkSourceSheet> {
  final _nameCtrl = TextEditingController();
  final _serverCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _pathCtrl = TextEditingController(text: '/');
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _companionDavCtrl = TextEditingController();
  final _m3uTextCtrl = TextEditingController();

  bool _obscurePassword = true;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    switch (widget.protocol) {
      case NetworkSourceProtocol.smb:
        _portCtrl.text = '445';
      case NetworkSourceProtocol.ftp:
        _portCtrl.text = '21';
      case NetworkSourceProtocol.webdav:
      case NetworkSourceProtocol.emby:
      case NetworkSourceProtocol.jellyfin:
      case NetworkSourceProtocol.plex:
      case NetworkSourceProtocol.m3u:
        break;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _serverCtrl.dispose();
    _portCtrl.dispose();
    _pathCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _tokenCtrl.dispose();
    _companionDavCtrl.dispose();
    _m3uTextCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final proto = widget.protocol;
    final server = _serverCtrl.text.trim();
    final portText = _portCtrl.text.trim();
    final pathText = _pathCtrl.text.trim();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    final token = _tokenCtrl.text.trim();
    final companionDav = _companionDavCtrl.text.trim();
    final m3uText = _m3uTextCtrl.text.trim();

    if (proto == NetworkSourceProtocol.m3u) {
      if (server.isEmpty && m3uText.isEmpty) {
        setState(() => _errorText = '请填写 M3U 列表地址或粘贴 M3U 文本内容');
        return;
      }
    } else if (proto == NetworkSourceProtocol.smb ||
        proto == NetworkSourceProtocol.ftp) {
      if (server.isEmpty) {
        setState(() => _errorText = '请填写主机 IP 地址或局域网域名');
        return;
      }
    } else {
      if (server.isEmpty) {
        setState(() => _errorText = '请填写完整的服务器访问地址');
        return;
      }
      if (proto == NetworkSourceProtocol.plex && token.isEmpty) {
        setState(() => _errorText = '请填写 Plex X-Plex-Token');
        return;
      }
      if ((proto == NetworkSourceProtocol.emby ||
              proto == NetworkSourceProtocol.jellyfin) &&
          token.isEmpty &&
          user.isEmpty) {
        setState(() => _errorText = '请填写 API Key 或登录账号密码');
        return;
      }
    }

    setState(() {
      _errorText = null;
      _saving = true;
    });

    final now = DateTime.now();
    final id = '${proto.key}.${now.millisecondsSinceEpoch}';
    final displayName = _nameCtrl.text.trim().isNotEmpty
        ? _nameCtrl.text.trim()
        : proto.title;

    final config = <String, dynamic>{
      'protocol': proto.key,
    };
    if (proto == NetworkSourceProtocol.m3u) {
      if (server.isNotEmpty) config['m3uUrl'] = server;
      if (m3uText.isNotEmpty) config['m3uContent'] = m3uText;
    } else if (proto == NetworkSourceProtocol.smb ||
        proto == NetworkSourceProtocol.ftp) {
      config['host'] = server;
      if (portText.isNotEmpty) config['port'] = portText;
      if (pathText.isNotEmpty) config['basePath'] = pathText;
      if (user.isNotEmpty) config['username'] = user;
      if (pass.isNotEmpty) config['password'] = pass;
      if (proto == NetworkSourceProtocol.smb && companionDav.isNotEmpty) {
        config['webdavUrl'] = companionDav;
      }
      if (proto == NetworkSourceProtocol.ftp && companionDav.isNotEmpty) {
        config['httpBaseUrl'] = companionDav;
      }
    } else {
      config['serverUrl'] = _normalizeHttpUrl(server);
      if (proto == NetworkSourceProtocol.webdav && pathText.isNotEmpty) {
        config['basePath'] = pathText;
      }
      if (user.isNotEmpty) config['username'] = user;
      if (pass.isNotEmpty) config['password'] = pass;
      if (token.isNotEmpty) config['apiKey'] = token;
    }

    final manifest = SourceManifest(
      id: id,
      name: displayName,
      version: '1.0.0',
      description: proto.subtitle,
      engineType: SourceEngineType.catalog,
      capabilities: const [
        SourceCapability.home,
        SourceCapability.search,
        SourceCapability.play,
        SourceCapability.shortFeed,
      ],
      config: config,
    );

    final validation = ManifestValidator.validateSource(manifest);
    if (!validation.isValid) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = validation.errors.first;
      });
      return;
    }

    final rawJson = jsonEncode(manifest.toJson());
    final sha = ManifestValidator.computeSha256Text(rawJson);

    await ref.read(appDatabaseProvider).upsertInstalledSource(
          InstalledSourcesCompanion(
            id: drift.Value(manifest.id),
            name: drift.Value(manifest.name),
            version: drift.Value(manifest.version),
            engineType: drift.Value(manifest.engineType.name),
            manifestJson: drift.Value(rawJson),
            repoUrl: const drift.Value(null),
            sha256: drift.Value(sha),
            enabled: const drift.Value(true),
            isHidden: const drift.Value(false),
            sortOrder: const drift.Value(0),
            installedAt: drift.Value(now),
            updatedAt: drift.Value(now),
          ),
        );

    ref.read(activeSourceIdProvider.notifier).select(manifest.id);

    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(manifest.id);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已添加视频源：${manifest.name}')),
    );
  }

  String _normalizeHttpUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'http://$trimmed';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final proto = widget.protocol;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final desktop = isDesktopViewport(context);
    final isDark = theme.brightness == Brightness.dark;

    return Padding(
      padding: EdgeInsets.only(bottom: desktop ? 0 : bottomInset),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        decoration: BoxDecoration(
          color: isDark
              ? AppTheme.netflixSurface
              : theme.colorScheme.surfaceContainerLowest,
          borderRadius: desktop
              ? BorderRadius.zero
              : const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!desktop) ...[
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colors.mutedSurface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        proto.icon,
                        size: 20,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '连接 ${proto.title}',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            proto.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.subtleText,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _FormFieldBox(
                        controller: _nameCtrl,
                        label: '显示名称（选填）',
                        hint: '例如：家庭 NAS 影音库',
                      ),
                      const SizedBox(height: 12),
                      ..._buildProtocolFields(proto),
                      if (_errorText != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _errorText!,
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 46,
                        child: FilledButton(
                          onPressed: _saving ? null : _submit,
                          child: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('保存并添加'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildProtocolFields(NetworkSourceProtocol proto) {
    switch (proto) {
      case NetworkSourceProtocol.webdav:
        return [
          _FormFieldBox(
            controller: _serverCtrl,
            label: 'WebDAV 服务器地址',
            hint: 'http://192.168.1.10:5005/dav',
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _pathCtrl,
            label: '媒体子目录（选填）',
            hint: '/Movies',
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _userCtrl,
            label: '用户名（选填）',
            hint: 'admin',
          ),
          const SizedBox(height: 12),
          _buildPasswordField('密码（选填）'),
        ];

      case NetworkSourceProtocol.smb:
        return [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: _FormFieldBox(
                  controller: _serverCtrl,
                  label: '主机 IP / 局域网域名',
                  hint: '192.168.1.10',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _FormFieldBox(
                  controller: _portCtrl,
                  label: '端口',
                  hint: '445',
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _pathCtrl,
            label: '共享文件夹路径',
            hint: '/Movies',
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _userCtrl,
            label: '用户名',
            hint: 'nas_user',
          ),
          const SizedBox(height: 12),
          _buildPasswordField('密码'),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _companionDavCtrl,
            label: '伴生 WebDAV 地址（推荐，用于移动端直连硬解）',
            hint: 'http://192.168.1.10:5005/Movies',
            keyboardType: TextInputType.url,
          ),
        ];

      case NetworkSourceProtocol.ftp:
        return [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: _FormFieldBox(
                  controller: _serverCtrl,
                  label: 'FTP 服务器 IP / 域名',
                  hint: '192.168.1.10',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _FormFieldBox(
                  controller: _portCtrl,
                  label: '端口',
                  hint: '21',
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _pathCtrl,
            label: '初始目录',
            hint: '/videos',
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _userCtrl,
            label: '用户名（留空使用匿名登录）',
            hint: 'anonymous',
          ),
          const SizedBox(height: 12),
          _buildPasswordField('密码（选填）'),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _companionDavCtrl,
            label: 'HTTP 播放映射前缀（选填）',
            hint: 'http://192.168.1.10:8080',
            keyboardType: TextInputType.url,
          ),
        ];

      case NetworkSourceProtocol.emby:
      case NetworkSourceProtocol.jellyfin:
        return [
          _FormFieldBox(
            controller: _serverCtrl,
            label: '${proto.title} 服务器地址',
            hint: 'http://192.168.1.10:8096',
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _tokenCtrl,
            label: 'API Key（与下方账号密码二选一）',
            hint: '32 位访问密钥',
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _userCtrl,
            label: '账号（未填 API Key 时使用）',
            hint: 'admin',
          ),
          const SizedBox(height: 12),
          _buildPasswordField('密码'),
        ];

      case NetworkSourceProtocol.plex:
        return [
          _FormFieldBox(
            controller: _serverCtrl,
            label: 'Plex 服务器地址',
            hint: 'http://192.168.1.10:32400',
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _tokenCtrl,
            label: 'X-Plex-Token',
            hint: '输入 Plex 访问令牌',
          ),
        ];

      case NetworkSourceProtocol.m3u:
        return [
          _FormFieldBox(
            controller: _serverCtrl,
            label: 'M3U 播放列表地址（URL 与下方文本二选一）',
            hint: 'http://192.168.1.10/playlist.m3u',
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 12),
          _FormFieldBox(
            controller: _m3uTextCtrl,
            label: '或直接粘贴 M3U 内容文本',
            hint: '#EXTM3U\n#EXTINF:-1,示例频道\nhttp://...',
            maxLines: 4,
          ),
        ];
    }
  }

  Widget _buildPasswordField(String label) {
    final colors = context.appColors;
    return TextField(
      controller: _passCtrl,
      obscureText: _obscurePassword,
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: colors.mutedSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.cardBorder, width: 0.75),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.cardBorder, width: 0.75),
        ),
        suffixIcon: IconButton(
          onPressed: () =>
              setState(() => _obscurePassword = !_obscurePassword),
          icon: Icon(
            _obscurePassword
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            size: 19,
          ),
        ),
      ),
    );
  }
}

class _FormFieldBox extends StatelessWidget {
  const _FormFieldBox({
    required this.controller,
    required this.label,
    required this.hint,
    this.keyboardType,
    this.maxLines = 1,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final TextInputType? keyboardType;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      maxLines: maxLines,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: colors.mutedSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.cardBorder, width: 0.75),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.cardBorder, width: 0.75),
        ),
      ),
    );
  }
}

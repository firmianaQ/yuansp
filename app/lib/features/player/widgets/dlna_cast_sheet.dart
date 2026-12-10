import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ysp_engine/ysp_engine.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../core/providers/app_providers.dart';

/// 开源 DLNA / UPnP 局域网投屏扫描与遥控底部弹窗。
class DlnaCastSheet extends ConsumerStatefulWidget {
  const DlnaCastSheet({
    super.key,
    required this.stream,
    required this.title,
    this.currentPosition = Duration.zero,
    this.totalDuration = Duration.zero,
  });

  /// 当前要投屏的播放流。
  final PlayableStream stream;

  /// 视频标题。
  final String title;

  /// 当前播放进度，用于投屏后同步跳转或拖动遥控条显示。
  final Duration currentPosition;

  /// 当前总时长。
  final Duration totalDuration;

  @override
  ConsumerState<DlnaCastSheet> createState() => _DlnaCastSheetState();
}

class _DlnaCastSheetState extends ConsumerState<DlnaCastSheet> {
  bool _scanning = true;
  bool _casting = false;
  bool _remotePlaying = true;
  String? _error;
  List<DlnaDevice> _devices = const [];
  DlnaDevice? _activeDevice;
  double _seekSeconds = 0.0;

  @override
  void initState() {
    super.initState();
    _seekSeconds = widget.currentPosition.inSeconds.toDouble();
    _scanDevices();
  }

  Future<void> _scanDevices() async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      final service = ref.read(dlnaCastServiceProvider);
      final list = await service.discoverDevices(
        timeout: const Duration(seconds: 4),
      );
      if (!mounted) return;
      setState(() {
        _devices = list;
        _scanning = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _error = '局域网扫描异常：$e';
      });
    }
  }

  Future<void> _castToDevice(DlnaDevice device) async {
    setState(() {
      _casting = true;
      _error = null;
    });
    try {
      final service = ref.read(dlnaCastServiceProvider);
      await service.castMedia(device, widget.stream, title: widget.title);
      if (widget.currentPosition.inSeconds > 3) {
        await service.seek(device, widget.currentPosition);
      }
      if (!mounted) return;
      setState(() {
        _activeDevice = device;
        _casting = false;
        _remotePlaying = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _casting = false;
        _error = '投屏指令发送失败：$e';
      });
    }
  }

  String _formatSec(int totalSec) {
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final service = ref.watch(dlnaCastServiceProvider);
    final maxSec = widget.totalDuration.inSeconds > 0
        ? widget.totalDuration.inSeconds.toDouble()
        : 3600.0;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.cast_connected_rounded, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '局域网 DLNA 无线投屏',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '重新扫描设备',
                  onPressed: _scanning ? null : _scanDevices,
                  icon: _scanning
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            if (_activeDevice != null) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: theme.colorScheme.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(Icons.tv_rounded, color: theme.colorScheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '正在投屏到：${_activeDevice!.friendlyName}',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                _remotePlaying ? '大屏播放中' : '大屏已暂停',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() => _activeDevice = null);
                          },
                          child: const Text('换台设备'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(
                          _formatSec(_seekSeconds.round()),
                          style: theme.textTheme.bodySmall,
                        ),
                        Expanded(
                          child: Slider(
                            value: _seekSeconds.clamp(0, maxSec),
                            min: 0,
                            max: maxSec,
                            onChanged: (v) {
                              setState(() => _seekSeconds = v);
                            },
                            onChangeEnd: (v) async {
                              await service.seek(
                                _activeDevice!,
                                Duration(seconds: v.round()),
                              );
                            },
                          ),
                        ),
                        Text(
                          _formatSec(maxSec.round()),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton.filledTonal(
                          tooltip: '快退 15 秒',
                          onPressed: () async {
                            final next = (_seekSeconds - 15).clamp(0.0, maxSec);
                            setState(() => _seekSeconds = next);
                            await service.seek(
                              _activeDevice!,
                              Duration(seconds: next.round()),
                            );
                          },
                          icon: const Icon(Icons.replay_10_rounded),
                        ),
                        FilledButton.icon(
                          onPressed: () async {
                            if (_remotePlaying) {
                              await service.pause(_activeDevice!);
                            } else {
                              await service.play(_activeDevice!);
                            }
                            if (mounted) {
                              setState(() => _remotePlaying = !_remotePlaying);
                            }
                          },
                          icon: Icon(
                            _remotePlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                          ),
                          label: Text(_remotePlaying ? '暂停投屏' : '继续播放'),
                        ),
                        IconButton.filledTonal(
                          tooltip: '快进 15 秒',
                          onPressed: () async {
                            final next = (_seekSeconds + 15).clamp(0.0, maxSec);
                            setState(() => _seekSeconds = next);
                            await service.seek(
                              _activeDevice!,
                              Duration(seconds: next.round()),
                            );
                          },
                          icon: const Icon(Icons.forward_10_rounded),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await service.stop(_activeDevice!);
                            if (mounted) {
                              setState(() => _activeDevice = null);
                            }
                          },
                          icon: const Icon(Icons.stop_rounded),
                          label: const Text('停止'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ] else if (_scanning) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text('正在通过 SSDP 多播搜索同局域网内的电视/盒子...'),
                  ],
                ),
              ),
            ] else if (_devices.isEmpty) ...[
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.tv_off_rounded,
                      size: 38,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      '暂未发现支持 DLNA 的大屏设备',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '请确认电视/投影仪与当前设备连接在同一 Wi-Fi，且已开启 DLNA 投屏接收端。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.tonalIcon(
                      onPressed: _scanDevices,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重新搜索'),
                    ),
                  ],
                ),
              ),
            ] else ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _devices.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final device = _devices[index];
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      tileColor: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.45),
                      leading: const Icon(Icons.tv_rounded),
                      title: Text(device.friendlyName),
                      subtitle: Text(
                        device.manufacturer.isNotEmpty
                            ? device.manufacturer
                            : 'DLNA AVTransport 接收器',
                      ),
                      trailing: _casting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.cast_rounded),
                      onTap: _casting ? null : () => _castToDevice(device),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

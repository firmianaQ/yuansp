import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

/// 猿视频统一网络图片组件。
///
/// 能力特性：
/// 1. 支持携带 [MediaResource.headers] 自定义请求头（防盗链 `Referer`/`Cookie`/`User-Agent`）；
/// 2. 当未启用解密时委托 `CachedNetworkImage` 实现开箱内存+磁盘缓存；
/// 3. 当启用 [MediaResource.decrypt] 时，先查内存/磁盘明文缓存，未命中则通过 Dio 拉取密文，
///    在后台 `Isolate.run` 中调用 `MediaDecryptor.decryptBytes` 解密并落盘缓存，彻底避免 UI 卡顿掉帧。
class YspNetworkImage extends StatelessWidget {
  const YspNetworkImage({
    super.key,
    required this.resource,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
    this.dio,
    this.diskCacheDir,
  });

  /// 结构化图片资源地址描述。
  final MediaResource? resource;

  /// 指定显示宽度。
  final double? width;

  /// 指定显示高度。
  final double? height;

  /// 裁剪填充方式。
  final BoxFit fit;

  /// 可选圆角裁切。
  final BorderRadius? borderRadius;

  /// 加载中占位组件。
  final Widget? placeholder;

  /// 加载失败或资源为空时的降级组件。
  final Widget? errorWidget;

  /// 可选自定义 HTTP 客户端（用于共享连接池或测试）。
  final Dio? dio;

  /// 可选解密明文磁盘缓存目录（默认使用系统临时缓存目录）。
  final Directory? diskCacheDir;

  @override
  Widget build(BuildContext context) {
    final child = _buildContent(context);
    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: child);
    }
    return child;
  }

  Widget _buildContent(BuildContext context) {
    final res = resource;
    if (res == null || res.url.trim().isEmpty) {
      return _buildError(context);
    }

    final trimmedUrl = res.url.trim();
    final needsDecrypt = res.decrypt != null && res.decrypt!.isEnabled;

    // 支持本地文件系统图片直出或本地加密文件解密显示
    if (!trimmedUrl.startsWith('http://') &&
        !trimmedUrl.startsWith('https://')) {
      final filePath = trimmedUrl.startsWith('file://')
          ? Uri.parse(trimmedUrl).toFilePath()
          : trimmedUrl;
      if (!needsDecrypt) {
        return Image.file(
          File(filePath),
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (_, _, _) => _buildError(context),
        );
      }
    }

    if (!needsDecrypt) {
      return CachedNetworkImage(
        imageUrl: trimmedUrl,
        httpHeaders: res.headers.isEmpty ? null : res.headers,
        width: width,
        height: height,
        fit: fit,
        placeholder: (_, _) => _buildPlaceholder(context),
        errorWidget: (_, _, _) => _buildError(context),
      );
    }

    return Image(
      image: YspDecryptedImageProvider(
        res,
        dio: dio,
        diskCacheDir: diskCacheDir,
      ),
      width: width,
      height: height,
      fit: fit,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return _buildPlaceholder(context);
      },
      errorBuilder: (context, _, _) => _buildError(context),
    );
  }

  Widget _buildPlaceholder(BuildContext context) {
    if (placeholder != null) return placeholder!;
    return Container(
      width: width,
      height: height,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }

  Widget _buildError(BuildContext context) {
    if (errorWidget != null) return errorWidget!;
    return Container(
      width: width,
      height: height,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.broken_image_outlined,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// 支持加密载荷后台 `Isolate` 解密与内存+磁盘双重缓存的 `ImageProvider`。
@immutable
class YspDecryptedImageProvider
    extends ImageProvider<YspDecryptedImageProvider> {
  YspDecryptedImageProvider(
    this.resource, {
    this.scale = 1.0,
    Dio? dio,
    this.diskCacheDir,
  }) : _dio = dio ?? _sharedDio;

  static final Dio _sharedDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 25),
      followRedirects: true,
      maxRedirects: 5,
    ),
  );

  /// 轻量级内存明文字节 LRU 缓存（最多保留 48 张已解密图片原始字节）。
  static final LinkedHashMap<String, Uint8List> _memoryByteCache =
      LinkedHashMap<String, Uint8List>();
  static const int _maxMemoryCacheEntries = 48;

  /// 清空内存缓存（可供设置页清理缓存或测试使用）。
  static void clearMemoryCache() {
    _memoryByteCache.clear();
  }

  /// 媒体资源模型。
  final MediaResource resource;

  /// 图片缩放比例。
  final double scale;

  /// 可选自定义磁盘缓存根目录。
  final Directory? diskCacheDir;

  final Dio _dio;

  String get _cacheKey {
    final spec = resource.decrypt;
    final raw =
        '${resource.url}|${spec?.algorithm.name ?? 'none'}|${spec?.key ?? ''}|${spec?.iv ?? ''}|${spec?.byteLength ?? -1}';
    return sha256.convert(utf8.encode(raw)).toString();
  }

  @override
  Future<YspDecryptedImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<YspDecryptedImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    YspDecryptedImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAndDecode(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.resource.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('ImageProvider', this),
        DiagnosticsProperty<String>('URL', key.resource.url),
      ],
    );
  }

  Future<ui.Codec> _loadAndDecode(
    YspDecryptedImageProvider key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      final bytes = await _resolveDecryptedBytes(chunkEvents);
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('YspDecryptedImageProvider 加载失败 (${key.resource.url}): $e');
      }
      rethrow;
    } finally {
      await chunkEvents.close();
    }
  }

  Future<Uint8List> _resolveDecryptedBytes(
    StreamController<ImageChunkEvent> chunkEvents,
  ) async {
    final cacheId = _cacheKey;

    // 1. 优先命中内存字节缓存
    final memHit = _memoryByteCache.remove(cacheId);
    if (memHit != null) {
      _memoryByteCache[cacheId] = memHit;
      return memHit;
    }

    // 2. 命中磁盘明文缓存
    final cacheDir = await _resolveDiskCacheDir();
    final diskFile = File(p.join(cacheDir.path, '$cacheId.img'));
    if (await diskFile.exists() && await diskFile.length() > 0) {
      final diskBytes = await diskFile.readAsBytes();
      _putMemoryCache(cacheId, diskBytes);
      return diskBytes;
    }

    // 3. 获取原始加密字节（本地文件或网络下载）
    final Uint8List rawBytes;
    final trimmedUrl = resource.url.trim();
    if (!trimmedUrl.startsWith('http://') &&
        !trimmedUrl.startsWith('https://')) {
      final localPath = trimmedUrl.startsWith('file://')
          ? Uri.parse(trimmedUrl).toFilePath()
          : trimmedUrl;
      rawBytes = await File(localPath).readAsBytes();
    } else {
      final resp = await _dio.get<List<int>>(
        trimmedUrl,
        options: Options(
          headers: resource.headers,
          responseType: ResponseType.bytes,
        ),
        onReceiveProgress: (received, total) {
          if (!chunkEvents.isClosed) {
            chunkEvents.add(
              ImageChunkEvent(
                cumulativeBytesLoaded: received,
                expectedTotalBytes: total > 0 ? total : null,
              ),
            );
          }
        },
      );
      final data = resp.data;
      if (data == null || data.isEmpty) {
        throw StateError('图片响应数据为空: $trimmedUrl');
      }
      rawBytes = Uint8List.fromList(data);
    }

    // 4. 通过顶层纯函数在后台 Isolate 执行字节解密，避免闭包捕获宿主实例触发跨线程异常
    final spec = resource.decrypt;
    final decryptedBytes = (spec != null && spec.isEnabled)
        ? await _decryptMediaBytesInIsolate(rawBytes, spec)
        : rawBytes;

    if (decryptedBytes.isEmpty) {
      throw StateError('图片解密结果为空: $trimmedUrl');
    }

    // 5. 写入内存与磁盘缓存以便后续秒开
    _putMemoryCache(cacheId, decryptedBytes);
    try {
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
      final tmpFile = File('${diskFile.path}.tmp');
      await tmpFile.writeAsBytes(decryptedBytes, flush: true);
      await tmpFile.rename(diskFile.path);
    } on FileSystemException {
      // 磁盘写入失败不影响当次正常展示
    }

    return decryptedBytes;
  }

  Future<Directory> _resolveDiskCacheDir() async {
    if (diskCacheDir != null) return diskCacheDir!;
    final baseTemp = await getTemporaryDirectory();
    return Directory(p.join(baseTemp.path, 'ysp_decrypted_images'));
  }

  static void _putMemoryCache(String key, Uint8List bytes) {
    if (_memoryByteCache.length >= _maxMemoryCacheEntries) {
      _memoryByteCache.remove(_memoryByteCache.keys.first);
    }
    _memoryByteCache[key] = bytes;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is YspDecryptedImageProvider &&
        other._cacheKey == _cacheKey &&
        other.scale == scale;
  }

  @override
  int get hashCode => Object.hash(_cacheKey, scale);
}

/// 在独立后台 Isolate 中执行媒体字节解密，避免实例化上下文被闭包隐式捕获。
Future<Uint8List> _decryptMediaBytesInIsolate(
  Uint8List rawBytes,
  MediaDecryptSpec spec,
) {
  return Isolate.run(() => MediaDecryptor.decryptBytes(rawBytes, spec));
}

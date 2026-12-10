import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../app/theme/app_theme.dart';
import '../../core/network/ysp_network_image.dart';

/// 通用视频封面与头像图片组件（支持自定义请求头、圆角裁切、骨架占位与错误兜底）。
class MediaCoverImage extends StatelessWidget {
  const MediaCoverImage({
    super.key,
    this.resource,
    this.url,
    this.headers,
    this.width,
    this.height,
    this.aspectRatio,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
    this.placeholderIcon = Icons.movie_creation_outlined,
  });

  /// 结构化媒体资源对象（优先从中读取地址与请求头）。
  final MediaResource? resource;

  /// 备选纯字符串图片地址（当 resource 为空时使用）。
  final String? url;

  /// 额外附加 HTTP 请求头（与 resource.headers 合并）。
  final Map<String, String>? headers;

  /// 固定宽度。
  final double? width;

  /// 固定高度。
  final double? height;

  /// 可选宽高比包装。
  final double? aspectRatio;

  /// 图片填充模式。
  final BoxFit fit;

  /// 圆角裁切。
  final BorderRadius? borderRadius;

  /// 自定义加载占位组件。
  final Widget? placeholder;

  /// 自定义错误兜底组件。
  final Widget? errorWidget;

  /// 默认占位图标。
  final IconData placeholderIcon;

  /// 将结构化媒体资源编码为可持久化到文本列的字符串。
  /// 若不包含请求头和解密配置，仅存纯 URL 以保持向后兼容与可读性。
  static String? encodeResource(MediaResource? resource) {
    if (resource == null) return null;
    final trimmedUrl = resource.url.trim();
    if (trimmedUrl.isEmpty) return null;
    final hasHeaders = resource.headers.isNotEmpty;
    final hasDecrypt = resource.decrypt?.isEnabled == true;
    if (!hasHeaders && !hasDecrypt) {
      return trimmedUrl;
    }
    return jsonEncode(resource.toJson());
  }

  /// 从文本字段灵活解码媒体资源对象。
  /// 支持完整 JSON 字符串（含请求头与解密规则）、纯网络地址以及本地文件路径。
  static MediaResource? decodeFlexible(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map<String, dynamic>) {
          final parsed = MediaResource.fromJson(decoded);
          if (parsed.url.trim().isNotEmpty) {
            return parsed;
          }
        }
      } catch (_) {
        return null;
      }
      return null;
    }
    return MediaResource(url: trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveResource = resource ?? decodeFlexible(url);
    final resolvedUrl = (effectiveResource?.url.trim().isNotEmpty ?? false)
        ? effectiveResource!.url.trim()
        : (url?.trim() ?? '');

    final mergedHeaders = <String, String>{
      ...?effectiveResource?.headers,
      ...?headers,
    };

    Widget content;
    if (resolvedUrl.isEmpty) {
      content = errorWidget ?? _DefaultImagePlaceholder(icon: placeholderIcon);
    } else if (_isLocalFileUrl(resolvedUrl) && !kIsWeb) {
      final filePath = resolvedUrl.startsWith('file://')
          ? Uri.parse(resolvedUrl).toFilePath()
          : resolvedUrl;
      content = Image.file(
        File(filePath),
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (context, error, stackTrace) =>
            errorWidget ?? _DefaultImagePlaceholder(icon: placeholderIcon),
      );
    } else if (_isNetworkUrl(resolvedUrl)) {
      if (effectiveResource?.decrypt?.isEnabled == true) {
        content = YspNetworkImage(
          resource: MediaResource(
            url: resolvedUrl,
            headers: mergedHeaders,
            decrypt: effectiveResource?.decrypt,
          ),
          width: width,
          height: height,
          fit: fit,
          placeholder: placeholder ?? const _ShimmerImageSkeleton(),
          errorWidget:
              errorWidget ?? _DefaultImagePlaceholder(icon: placeholderIcon),
        );
      } else {
        content = CachedNetworkImage(
          imageUrl: resolvedUrl,
          httpHeaders: mergedHeaders.isEmpty ? null : mergedHeaders,
          width: width,
          height: height,
          fit: fit,
          fadeInDuration: const Duration(milliseconds: 220),
          fadeOutDuration: const Duration(milliseconds: 120),
          placeholder: (context, _) =>
              placeholder ?? const _ShimmerImageSkeleton(),
          errorWidget: (context, _, _) =>
              errorWidget ?? _DefaultImagePlaceholder(icon: placeholderIcon),
        );
      }
    } else {
      content = errorWidget ?? _DefaultImagePlaceholder(icon: placeholderIcon);
    }

    if (aspectRatio != null) {
      content = AspectRatio(
        aspectRatio: aspectRatio!,
        child: content,
      );
    } else if (width != null || height != null) {
      content = SizedBox(
        width: width,
        height: height,
        child: content,
      );
    }

    if (borderRadius != null) {
      content = ClipRRect(
        borderRadius: borderRadius!,
        child: content,
      );
    }

    return content;
  }

  static bool _isNetworkUrl(String value) {
    final lower = value.toLowerCase();
    return lower.startsWith('http://') || lower.startsWith('https://');
  }

  static bool _isLocalFileUrl(String value) {
    return value.startsWith('file://') || value.startsWith('/');
  }
}

/// 图片加载中渐变骨架动画块。
class _ShimmerImageSkeleton extends StatefulWidget {
  const _ShimmerImageSkeleton();

  @override
  State<_ShimmerImageSkeleton> createState() => _ShimmerImageSkeletonState();
}

class _ShimmerImageSkeletonState extends State<_ShimmerImageSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final color = Color.lerp(
          colors.skeletonBase,
          colors.skeletonHighlight,
          _controller.value,
        );
        return DecoratedBox(
          decoration: BoxDecoration(color: color),
          child: const SizedBox.expand(),
        );
      },
    );
  }
}

/// 图片缺失或加载失败时的温和占位背景。
class _DefaultImagePlaceholder extends StatelessWidget {
  const _DefaultImagePlaceholder({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final primary = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.mutedSurface,
            primary.withValues(alpha: 0.08),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          icon,
          size: 28,
          color: colors.subtleText.withValues(alpha: 0.55),
        ),
      ),
    );
  }
}

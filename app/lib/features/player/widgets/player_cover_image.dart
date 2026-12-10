import 'package:material_ui/material_ui.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import '../../../shared/widgets/media_cover_image.dart';

/// 播放器通用封面展示组件：统一委托 [MediaCoverImage]，完整支持加密图片解密、请求头与本地路径。
class PlayerCoverImage extends StatelessWidget {
  const PlayerCoverImage({
    super.key,
    this.resource,
    this.url,
    this.headers = const {},
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholderIcon = Icons.movie_creation_outlined,
  });

  /// 协议层媒体资源对象（优先于 url/headers）。
  final MediaResource? resource;

  /// 备用图片地址或 JSON 序列化后的封面配置字符串。
  final String? url;

  /// 备用请求头。
  final Map<String, String> headers;

  /// 可选固定宽度。
  final double? width;

  /// 可选固定高度。
  final double? height;

  /// 图片裁剪适配模式。
  final BoxFit fit;

  /// 可选圆角。
  final BorderRadius? borderRadius;

  /// 无图或加载失败时显示的默认图标。
  final IconData placeholderIcon;

  @override
  Widget build(BuildContext context) {
    final resolvedResource = resource ?? MediaCoverImage.decodeFlexible(url);
    return MediaCoverImage(
      resource: resolvedResource,
      url: resolvedResource == null ? url : null,
      headers: headers,
      width: width,
      height: height,
      fit: fit,
      borderRadius: borderRadius,
      placeholderIcon: placeholderIcon,
    );
  }
}

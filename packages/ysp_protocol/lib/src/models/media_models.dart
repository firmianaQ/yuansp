import 'json_helpers.dart';

/// 媒体字节解密算法枚举（替代旧版慢速主线程 JS 逐字节回调解密）。
enum MediaDecryptAlgorithm {
  /// 不加密，明文直出。
  none,

  /// 循环异或解密（常用作加密图片或 TS 分片头部混淆）。
  xor,

  /// AES-CBC-PKCS7 对称解密。
  aesCbc,

  /// AES-ECB-PKCS7 对称解密。
  aesEcb,

  /// ISO-BMFF MP4 CENC（ISO/IEC 23001-7 AES-128-CTR）容器级流式解密。
  mp4Cenc,
}

/// 流封装格式提示。
enum StreamFormat {
  /// 自动探测。
  auto,

  /// HLS（.m3u8）。
  hls,

  /// MP4 文件流。
  mp4,

  /// MPEG-DASH（.mpd）。
  dash,

  /// FLV 直播/点播流。
  flv,
}

/// 弹幕显示模式。
enum DanmakuMode {
  /// 从右向左滚动弹幕。
  scroll,

  /// 顶部悬停弹幕。
  top,

  /// 底部悬停弹幕。
  bottom,
}

/// 结构化媒体解密描述，在后台 Isolate 原生高效解密图片或分片。
class MediaDecryptSpec {
  const MediaDecryptSpec({
    this.algorithm = MediaDecryptAlgorithm.none,
    this.key,
    this.iv,
    this.byteLength = -1,
    this.headerMagicCheck = true,
  });

  /// 解密算法。
  final MediaDecryptAlgorithm algorithm;

  /// 密钥字符串（UTF-8 或 Base64/Hex 约定）。
  final String? key;

  /// 初始化向量 IV（CBC 模式使用）。
  final String? iv;

  /// 仅解密头部 N 字节；-1 表示全量解密。
  final int byteLength;

  /// 解密前是否先校验常见图片魔数（若已是明文 PNG/JPG/GIF/WEBP 则跳过解密）。
  final bool headerMagicCheck;

  /// 是否实际启用了解密。
  bool get isEnabled => algorithm != MediaDecryptAlgorithm.none;

  factory MediaDecryptSpec.fromJson(Map<String, dynamic> json) {
    final rawAlgo = JsonHelpers.asString(json['algorithm'], fallback: 'none')
        .toLowerCase();
    final algo = switch (rawAlgo) {
      'xor' => MediaDecryptAlgorithm.xor,
      'aescbc' || 'aes-cbc' || 'aes_cbc' => MediaDecryptAlgorithm.aesCbc,
      'aesecb' || 'aes-ecb' || 'aes_ecb' => MediaDecryptAlgorithm.aesEcb,
      'mp4cenc' || 'mp4-cenc' || 'mp4_cenc' || 'cenc' =>
        MediaDecryptAlgorithm.mp4Cenc,
      _ => MediaDecryptAlgorithm.none,
    };
    return MediaDecryptSpec(
      algorithm: algo,
      key: JsonHelpers.asNullableString(json['key']),
      iv: JsonHelpers.asNullableString(json['iv']),
      byteLength: JsonHelpers.asInt(json['byteLength'], fallback: -1),
      headerMagicCheck: JsonHelpers.asBool(
        json['headerMagicCheck'],
        fallback: true,
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'algorithm': algorithm.name,
      if (key != null) 'key': key,
      if (iv != null) 'iv': iv,
      'byteLength': byteLength,
      'headerMagicCheck': headerMagicCheck,
    };
  }
}

/// 结构化图片/静态资源地址对象，彻底替代在 URL 上拼接 ?headers= 或 ?encrypt=1 的脆弱做法。
class MediaResource {
  const MediaResource({
    required this.url,
    this.headers = const {},
    this.decrypt,
  });

  /// 原始资源地址。
  final String url;

  /// 下载此资源时需要携带的 HTTP 请求头。
  final Map<String, String> headers;

  /// 可选解密描述。
  final MediaDecryptSpec? decrypt;

  factory MediaResource.fromJson(Object? raw) {
    if (raw is String) {
      return MediaResource(url: raw);
    }
    final json = JsonHelpers.asMap(raw);
    final rawDecrypt = json['decrypt'];
    return MediaResource(
      url: JsonHelpers.asString(json['url']),
      headers: JsonHelpers.asStringMap(json['headers']),
      decrypt: rawDecrypt is Map
          ? MediaDecryptSpec.fromJson(JsonHelpers.asMap(rawDecrypt))
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'url': url,
      if (headers.isNotEmpty) 'headers': headers,
      if (decrypt != null) 'decrypt': decrypt!.toJson(),
    };
  }
}

/// 外挂字幕轨道定义。
class SubtitleTrack {
  const SubtitleTrack({
    required this.label,
    required this.url,
    this.language = 'zh',
    this.format = 'vtt',
  });

  /// 展示名称（如 简体中文 / English）。
  final String label;

  /// 语言代码。
  final String language;

  /// 字幕文件 URL。
  final String url;

  /// 格式（vtt / srt / ass）。
  final String format;

  factory SubtitleTrack.fromJson(Map<String, dynamic> json) {
    return SubtitleTrack(
      label: JsonHelpers.asString(json['label'], fallback: '默认字幕'),
      language: JsonHelpers.asString(json['language'], fallback: 'zh'),
      url: JsonHelpers.asString(json['url']),
      format: JsonHelpers.asString(json['format'], fallback: 'vtt'),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'label': label,
      'language': language,
      'url': url,
      'format': format,
    };
  }
}

/// 网页视频地址嗅探规则配置。
class SniffSpec {
  const SniffSpec({
    required this.pageUrl,
    this.urlPattern = r'\.(m3u8|mp4|flv|mpd)(\?|$)',
    this.headers = const {},
    this.timeoutMs = 15000,
  });

  /// 需要打开嗅探的目标网页地址。
  final String pageUrl;

  /// 匹配目标流媒体链接的正则表达式。
  final String urlPattern;

  /// 嗅探时注入浏览器的请求头。
  final Map<String, String> headers;

  /// 嗅探超时时间（毫秒）。
  final int timeoutMs;

  factory SniffSpec.fromJson(Map<String, dynamic> json) {
    return SniffSpec(
      pageUrl: JsonHelpers.asString(json['pageUrl']),
      urlPattern: JsonHelpers.asString(
        json['urlPattern'],
        fallback: r'\.(m3u8|mp4|flv|mpd)(\?|$)',
      ),
      headers: JsonHelpers.asStringMap(json['headers']),
      timeoutMs: JsonHelpers.asInt(json['timeoutMs'], fallback: 15000),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'pageUrl': pageUrl,
      'urlPattern': urlPattern,
      if (headers.isNotEmpty) 'headers': headers,
      'timeoutMs': timeoutMs,
    };
  }
}

/// 可播放流媒体描述对象（支持多清晰度、多请求头、字幕、弹幕、防过期 TTL 与嗅探兜底）。
class PlayableStream {
  const PlayableStream({
    required this.url,
    this.format = StreamFormat.auto,
    this.quality,
    this.headers = const {},
    this.subtitles = const [],
    this.danmakuUrl,
    this.decrypt,
    this.sniff,
    this.ttlSeconds,
    this.alternatives = const [],
  });

  /// 主播放地址（当需要嗅探时可为空字符串，由 sniff 接管）。
  final String url;

  /// 流格式提示。
  final StreamFormat format;

  /// 清晰度标签（如 1080P / 720P / 4K / 标清）。
  final String? quality;

  /// 播放器请求该流时必须携带的 HTTP 请求头。
  final Map<String, String> headers;

  /// 外挂字幕列表。
  final List<SubtitleTrack> subtitles;

  /// 配套弹幕数据接口 URL。
  final String? danmakuUrl;

  /// 若流内容或分片经过额外加密，指定解密规则。
  final MediaDecryptSpec? decrypt;

  /// 网页嗅探兜底配置。
  final SniffSpec? sniff;

  /// 链接有效时长（秒），用于避免旧版永久缓存带时效签名地址的问题。
  final int? ttlSeconds;

  /// 同剧集的备选清晰度流列表。
  final List<PlayableStream> alternatives;

  /// 是否需要先经过网页嗅探才能获取直链。
  bool get needsSniff => url.isEmpty && sniff != null;

  factory PlayableStream.fromJson(Object? raw) {
    if (raw is String) {
      return PlayableStream(url: raw);
    }
    final json = JsonHelpers.asMap(raw);
    final rawFormat = JsonHelpers.asString(json['format'], fallback: 'auto')
        .toLowerCase();
    final format = switch (rawFormat) {
      'hls' || 'm3u8' => StreamFormat.hls,
      'mp4' => StreamFormat.mp4,
      'dash' || 'mpd' => StreamFormat.dash,
      'flv' => StreamFormat.flv,
      _ => StreamFormat.auto,
    };

    final rawSubs = json['subtitles'];
    final subtitles = <SubtitleTrack>[];
    if (rawSubs is List) {
      for (final s in rawSubs) {
        if (s is Map) {
          subtitles.add(SubtitleTrack.fromJson(JsonHelpers.asMap(s)));
        }
      }
    }

    final rawAlts = json['alternatives'];
    final alternatives = <PlayableStream>[];
    if (rawAlts is List) {
      for (final item in rawAlts) {
        alternatives.add(PlayableStream.fromJson(item));
      }
    }

    return PlayableStream(
      url: JsonHelpers.asString(json['url']),
      format: format,
      quality: JsonHelpers.asNullableString(json['quality']),
      headers: JsonHelpers.asStringMap(json['headers']),
      subtitles: subtitles,
      danmakuUrl: JsonHelpers.asNullableString(json['danmakuUrl']),
      decrypt: json['decrypt'] is Map
          ? MediaDecryptSpec.fromJson(JsonHelpers.asMap(json['decrypt']))
          : null,
      sniff: json['sniff'] is Map
          ? SniffSpec.fromJson(JsonHelpers.asMap(json['sniff']))
          : null,
      ttlSeconds: JsonHelpers.asNullableInt(json['ttlSeconds']),
      alternatives: alternatives,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'url': url,
      'format': format.name,
      if (quality != null) 'quality': quality,
      if (headers.isNotEmpty) 'headers': headers,
      if (subtitles.isNotEmpty)
        'subtitles': subtitles.map((e) => e.toJson()).toList(),
      if (danmakuUrl != null) 'danmakuUrl': danmakuUrl,
      if (decrypt != null) 'decrypt': decrypt!.toJson(),
      if (sniff != null) 'sniff': sniff!.toJson(),
      if (ttlSeconds != null) 'ttlSeconds': ttlSeconds,
      if (alternatives.isNotEmpty)
        'alternatives': alternatives.map((e) => e.toJson()).toList(),
    };
  }

  PlayableStream copyWith({
    String? url,
    StreamFormat? format,
    String? quality,
    Map<String, String>? headers,
    List<SubtitleTrack>? subtitles,
    String? danmakuUrl,
    MediaDecryptSpec? decrypt,
    SniffSpec? sniff,
    int? ttlSeconds,
    List<PlayableStream>? alternatives,
  }) {
    return PlayableStream(
      url: url ?? this.url,
      format: format ?? this.format,
      quality: quality ?? this.quality,
      headers: headers ?? this.headers,
      subtitles: subtitles ?? this.subtitles,
      danmakuUrl: danmakuUrl ?? this.danmakuUrl,
      decrypt: decrypt ?? this.decrypt,
      sniff: sniff ?? this.sniff,
      ttlSeconds: ttlSeconds ?? this.ttlSeconds,
      alternatives: alternatives ?? this.alternatives,
    );
  }
}

/// 单条弹幕模型。
class DanmakuItem {
  const DanmakuItem({
    required this.timeSec,
    required this.text,
    this.colorHex = '#FFFFFF',
    this.mode = DanmakuMode.scroll,
  });

  /// 弹幕出现的时间偏移（秒）。
  final double timeSec;

  /// 弹幕文本。
  final String text;

  /// 十六进制颜色字符串。
  final String colorHex;

  /// 显示模式。
  final DanmakuMode mode;

  factory DanmakuItem.fromJson(Map<String, dynamic> json) {
    final rawMode = JsonHelpers.asString(json['mode'], fallback: 'scroll')
        .toLowerCase();
    final mode = switch (rawMode) {
      'top' => DanmakuMode.top,
      'bottom' => DanmakuMode.bottom,
      _ => DanmakuMode.scroll,
    };
    return DanmakuItem(
      timeSec: JsonHelpers.asNullableDouble(json['timeSec']) ?? 0.0,
      text: JsonHelpers.asString(json['text']),
      colorHex: JsonHelpers.asString(json['colorHex'], fallback: '#FFFFFF'),
      mode: mode,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'timeSec': timeSec,
      'text': text,
      'colorHex': colorHex,
      'mode': mode.name,
    };
  }
}

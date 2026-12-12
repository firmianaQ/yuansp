import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// ISO-BMFF 盒结构元数据。
class Mp4Box {
  const Mp4Box({
    required this.type,
    required this.offset,
    required this.size,
    required this.headerSize,
  });

  /// 4 字符盒子类型（FourCC，如 `ftyp` / `moov` / `mdat`）。
  final String type;

  /// 相对当前解析缓冲区起始位置的字节偏移。
  final int offset;

  /// 盒子总字节长度（含头部）。
  final int size;

  /// 盒子头部字节长度（通常 8 字节，64 位扩展长度为 16 字节）。
  final int headerSize;

  /// 负载体起始偏移。
  int get bodyStart => offset + headerSize;

  /// 盒子结束偏移（不含）。
  int get end => offset + size;
}

/// 顶层 `moov` 盒子定位探测结果。
class Mp4MoovLocation {
  const Mp4MoovLocation({
    required this.found,
    this.moovOffset,
    this.moovSize,
    this.nextScanOffset,
  });

  /// 是否已发现 `moov` 盒头。
  final bool found;

  /// `moov` 相对整个 MP4 文件的起始偏移。
  final int? moovOffset;

  /// `moov` 总字节长度。
  final int? moovSize;

  /// 若当前前缀未触及 `moov`，指示下一个顶层盒子的文件偏移（例如跳过前置 `mdat` 直达尾部 `moov`）。
  final int? nextScanOffset;
}

/// CENC 子样本（明文区间 + 加密区间）描述符。
class Mp4CencSubsample {
  const Mp4CencSubsample({
    required this.clearBytes,
    required this.encryptedBytes,
  });

  /// 明文字节数（不消耗 AES-CTR 密钥流计数器）。
  final int clearBytes;

  /// 密文字节数（连续使用当前样本的 AES-128-CTR 密钥流）。
  final int encryptedBytes;
}

/// 单个加密媒体样本的定位与解密参数。
class Mp4CencSampleEntry {
  const Mp4CencSampleEntry({
    required this.offset,
    required this.size,
    required this.iv16,
    this.subsamples,
  });

  /// 样本在 MP4 文件中的绝对起始字节偏移。
  final int offset;

  /// 样本总字节数。
  final int size;

  /// 归一化后的 16 字节 AES-128-CTR 初始计数器块（8 字节 IV 右侧补 8 字节 0）。
  final Uint8List iv16;

  /// 可选子样本分段表；为 null 时表示整样本密文。
  final List<Mp4CencSubsample>? subsamples;

  /// 样本在 MP4 文件中的结束偏移（不含）。
  int get end => offset + size;
}

/// 解析完成的 ISO-BMFF MP4 CENC（ISO/IEC 23001-7 `cenc` AES-128-CTR）随机访问解密计划。
///
/// 采用等长原地修补 `moov`（`encv`/`enca` -> 原始编码、`sinf`/`senc`/`saiz`/`saio`/`pssh` -> `free`），
/// 保持 MP4 总字节长度与全部 `stco`/`co64` 偏移量完全不变，从而支持任意字节范围（Range 206）随机解密。
class Mp4CencPlan {
  Mp4CencPlan({
    required this.moovOffset,
    required this.patchedMoovBytes,
    required this.samples,
    required this.key16,
    required this.hasEncryptedTracks,
  }) : _aes = AESEngine()..init(true, KeyParameter(key16));

  /// `moov` 盒在完整 MP4 文件中的绝对字节偏移。
  final int moovOffset;

  /// 已抹除加密标记的等长明文 `moov` 字节。
  final Uint8List patchedMoovBytes;

  /// 全轨道按文件偏移升序排列的加密样本表。
  final List<Mp4CencSampleEntry> samples;

  /// 16 字节 AES-128 内容解密密钥。
  final Uint8List key16;

  /// 是否实际检测到受保护轨道（为 false 表示原本即为明文 MP4）。
  final bool hasEncryptedTracks;

  final AESEngine _aes;

  /// `moov` 盒结束偏移（不含）。
  int get moovEnd => moovOffset + patchedMoovBytes.length;

  /// 对从 MP4 文件偏移 [fileOffset] 开始的一段密文字节 [buffer] 执行原地随机访问解密。
  ///
  /// 支持任意未对齐的起始/结束偏移（可跨越 `moov`、`mdat`、多个样本以及 16 字节 AES 块边界）。
  void decryptSliceInPlace(int fileOffset, Uint8List buffer) {
    if (!hasEncryptedTracks || buffer.isEmpty) return;

    final sliceStart = fileOffset;
    final sliceEnd = fileOffset + buffer.length;

    // 1. 若当前区间与 `moov` 重叠，直接覆写为等长修补后的明文 `moov` 字节
    if (sliceStart < moovEnd && sliceEnd > moovOffset) {
      final interStart = sliceStart > moovOffset ? sliceStart : moovOffset;
      final interEnd = sliceEnd < moovEnd ? sliceEnd : moovEnd;
      buffer.setRange(
        interStart - sliceStart,
        interEnd - sliceStart,
        patchedMoovBytes,
        interStart - moovOffset,
      );
    }

    if (samples.isEmpty) return;

    // 2. 二分定位首个 end > sliceStart 的加密样本，向后扫描至 offset >= sliceEnd
    var low = 0;
    var high = samples.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (samples[mid].end <= sliceStart) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }

    final counterBlock = Uint8List(16);
    final keystream = Uint8List(16);

    for (var i = low; i < samples.length; i++) {
      final sample = samples[i];
      if (sample.offset >= sliceEnd) break;

      final subs = sample.subsamples;
      if (subs == null || subs.isEmpty) {
        final interStart =
            sliceStart > sample.offset ? sliceStart : sample.offset;
        final interEnd = sliceEnd < sample.end ? sliceEnd : sample.end;
        if (interStart < interEnd) {
          _xorCtrRange(
            buffer: buffer,
            bufferOffset: interStart - sliceStart,
            length: interEnd - interStart,
            iv16: sample.iv16,
            startCipherOffset: interStart - sample.offset,
            counterBlock: counterBlock,
            keystream: keystream,
          );
        }
      } else {
        var fileCursor = sample.offset;
        var cipherCursor = 0;
        for (final sub in subs) {
          fileCursor += sub.clearBytes;
          final encStart = fileCursor;
          final encEnd = fileCursor + sub.encryptedBytes;
          if (sub.encryptedBytes > 0 &&
              encStart < sliceEnd &&
              encEnd > sliceStart) {
            final interStart = sliceStart > encStart ? sliceStart : encStart;
            final interEnd = sliceEnd < encEnd ? sliceEnd : encEnd;
            if (interStart < interEnd) {
              _xorCtrRange(
                buffer: buffer,
                bufferOffset: interStart - sliceStart,
                length: interEnd - interStart,
                iv16: sample.iv16,
                startCipherOffset: cipherCursor + (interStart - encStart),
                counterBlock: counterBlock,
                keystream: keystream,
              );
            }
          }
          fileCursor = encEnd;
          cipherCursor += sub.encryptedBytes;
        }
      }
    }
  }

  /// 返回解密后的副本（不修改调用方原缓冲区）。
  Uint8List decryptSliceCopy(int fileOffset, Uint8List encryptedSlice) {
    final out = Uint8List.fromList(encryptedSlice);
    decryptSliceInPlace(fileOffset, out);
    return out;
  }

  /// AES-128-CTR 任意偏移异或解密（遵循 ISO/IEC 23001-7 §9.2 低 64 位大端计数器规则）。
  void _xorCtrRange({
    required Uint8List buffer,
    required int bufferOffset,
    required int length,
    required Uint8List iv16,
    required int startCipherOffset,
    required Uint8List counterBlock,
    required Uint8List keystream,
  }) {
    var remaining = length;
    var dst = bufferOffset;
    var cipherPos = startCipherOffset;

    while (remaining > 0) {
      final blockIndex = cipherPos >> 4;
      final byteInBlock = cipherPos & 0x0F;

      _buildCounterBlock(iv16, blockIndex, counterBlock);
      _aes.processBlock(counterBlock, 0, keystream, 0);

      final avail = 16 - byteInBlock;
      final take = remaining < avail ? remaining : avail;
      for (var k = 0; k < take; k++) {
        buffer[dst + k] ^= keystream[byteInBlock + k];
      }

      dst += take;
      cipherPos += take;
      remaining -= take;
    }
  }

  /// 构造 16 字节 CTR 计数器块：`iv16[0..7]` 不变，低 64 位 `iv16[8..15]` 加 `blockIndex`（mod 2^64）。
  static void _buildCounterBlock(
    Uint8List iv16,
    int blockIndex,
    Uint8List out16,
  ) {
    for (var i = 0; i < 8; i++) {
      out16[i] = iv16[i];
    }
    var carry = blockIndex;
    for (var i = 15; i >= 8; i--) {
      final sum = iv16[i] + (carry & 0xFF);
      out16[i] = sum & 0xFF;
      carry = (carry >> 8) + (sum >> 8);
    }
  }
}

/// 标准 ISO-BMFF MP4 CENC（ISO/IEC 23001-7 `cenc` AES-128-CTR）解析与解密工具类。
abstract final class Mp4CencDecryptor {
  static final RegExp _hex32Pattern = RegExp(r'^[0-9a-fA-F]{32}$');

  /// PIFF Sample Encryption UUID（`a2394f52-5a9b-4f14-a244-6c427c648df4`）。
  static const List<int> _piffSencUuid = <int>[
    0xa2, 0x39, 0x4f, 0x52, 0x5a, 0x9b, 0x4f, 0x14,
    0xa2, 0x44, 0x6c, 0x42, 0x7c, 0x64, 0x8d, 0xf4,
  ];

  static const Set<String> _validHeadBoxes = <String>{
    'ftyp',
    'styp',
    'moov',
    'mdat',
    'sidx',
    'moof',
    'free',
    'skip',
    'wide',
    'uuid',
    'pdin',
    'emsg',
    'meta',
  };

  /// 解析 16 字节 AES-128 CENC 内容密钥（支持 32 位 Hex、Base64 / Base64URL、`hex:` / `base64:` 前缀或 16 字节原始字符串）。
  static Uint8List parseKey(String? raw) {
    if (raw == null) {
      throw const FormatException('MP4 CENC 缺少解密密钥');
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('MP4 CENC 解密密钥为空');
    }

    final lower = trimmed.toLowerCase();
    if (lower.startsWith('hex:')) {
      final bytes = _decodeHex(trimmed.substring(4).trim());
      if (bytes.length != 16) {
        throw FormatException('MP4 CENC Hex 密钥长度必须为 16 字节，实际为 ${bytes.length}');
      }
      return bytes;
    }
    if (lower.startsWith('base64:') || lower.startsWith('b64:')) {
      final sep = trimmed.indexOf(':');
      final bytes = _decodeBase64Flex(trimmed.substring(sep + 1).trim());
      if (bytes == null || bytes.length != 16) {
        throw const FormatException('MP4 CENC Base64 密钥解码后长度必须为 16 字节');
      }
      return bytes;
    }

    // 32 位十六进制优先识别为 16 字节 AES-128 密钥
    if (_hex32Pattern.hasMatch(trimmed)) {
      return _decodeHex(trimmed);
    }

    // Base64 / Base64URL（如 24 字符含 == 或 22 字符无填充，解码后恰好 16 字节）
    final b64 = _decodeBase64Flex(trimmed);
    if (b64 != null && b64.length == 16) {
      return b64;
    }

    // 16 字节 UTF-8 原始密钥
    final utf8Bytes = Uint8List.fromList(utf8.encode(trimmed));
    if (utf8Bytes.length == 16) {
      return utf8Bytes;
    }

    throw FormatException('无法解析 MP4 CENC 16 字节密钥（输入长度 ${trimmed.length}）');
  }

  /// 校验首块是否为合法 ISO-BMFF MP4 盒子头（防止将错误 HTML/403 页面误判为 MP4）。
  static bool isValidMp4Head(Uint8List chunk) {
    if (chunk.length < 8) return false;
    final box = _readBoxHeader(chunk, 0, chunk.length, allowTruncated: true);
    if (box == null) return false;
    return _validHeadBoxes.contains(box.type);
  }

  /// 在 MP4 前缀或任意偏移切片中探测顶层 `moov` 盒的位置与尺寸。
  static Mp4MoovLocation locateMoov(
    Uint8List sliceBytes, {
    int sliceFileOffset = 0,
    int? totalFileLength,
  }) {
    var cursor = 0;
    while (cursor + 8 <= sliceBytes.length) {
      final box = _readBoxHeader(
        sliceBytes,
        cursor,
        sliceBytes.length,
        allowTruncated: true,
        openEndSize: totalFileLength != null
            ? totalFileLength - (sliceFileOffset + cursor)
            : null,
      );
      if (box == null || box.size < box.headerSize) {
        break;
      }

      final absOffset = sliceFileOffset + box.offset;
      if (box.type == 'moov') {
        return Mp4MoovLocation(
          found: true,
          moovOffset: absOffset,
          moovSize: box.size,
        );
      }

      final nextLocal = box.offset + box.size;
      if (nextLocal > sliceBytes.length) {
        return Mp4MoovLocation(
          found: false,
          nextScanOffset: absOffset + box.size,
        );
      }
      cursor = nextLocal;
    }

    return Mp4MoovLocation(
      found: false,
      nextScanOffset: sliceFileOffset + cursor,
    );
  }

  /// 基于已提取的完整 `moov` 字节构建随机访问解密计划。
  ///
  /// 若 MP4 中不存在 `encv`/`enca`/`encs` 受保护轨道，返回 `hasEncryptedTracks == false` 的无操作计划。
  /// 当 `saio`/`saiz` 指向 `moov` 之外的辅助加密信息时，可传入 [fullFileBytes] 辅助读取。
  static Mp4CencPlan parseMoov({
    required Uint8List moovBytes,
    required int moovOffset,
    required Uint8List key16,
    Uint8List? fullFileBytes,
  }) {
    if (key16.length != 16) {
      throw FormatException('MP4 CENC 密钥必须为 16 字节，实际为 ${key16.length}');
    }
    if (moovBytes.length < 8) {
      throw const FormatException('MP4 moov 盒字节不足');
    }

    final moovBox = _readBoxHeader(moovBytes, 0, moovBytes.length);
    if (moovBox == null || moovBox.type != 'moov') {
      throw const FormatException('输入字节不是有效的 MP4 moov 盒');
    }

    final patchedMoov = Uint8List.fromList(moovBytes);
    final allSamples = <Mp4CencSampleEntry>[];
    var encryptedTrackCount = 0;

    final moovChildren = _listChildren(
      moovBytes,
      moovBox.bodyStart,
      moovBox.end,
    );

    for (final child in moovChildren) {
      if (child.type == 'pssh') {
        _patchFourCC(patchedMoov, child.offset, 'free');
        continue;
      }
      if (child.type == 'mvex') {
        // 含 mvex 且存在分段加密轨道时属于 fMP4，此处先做快速检测
        continue;
      }
      if (child.type != 'trak') continue;

      final trackSamples = _parseTrack(
        moovBytes: moovBytes,
        patchedMoov: patchedMoov,
        moovOffset: moovOffset,
        trakBox: child,
        fullFileBytes: fullFileBytes,
      );
      if (trackSamples != null) {
        encryptedTrackCount++;
        allSamples.addAll(trackSamples);
      }
    }

    if (encryptedTrackCount == 0) {
      return Mp4CencPlan(
        moovOffset: moovOffset,
        patchedMoovBytes: patchedMoov,
        samples: const <Mp4CencSampleEntry>[],
        key16: Uint8List.fromList(key16),
        hasEncryptedTracks: false,
      );
    }

    // 跨轨道样本按文件字节偏移排序，供 O(log N) 随机访问二分查找
    allSamples.sort((a, b) => a.offset.compareTo(b.offset));

    return Mp4CencPlan(
      moovOffset: moovOffset,
      patchedMoovBytes: patchedMoov,
      samples: List<Mp4CencSampleEntry>.unmodifiable(allSamples),
      key16: Uint8List.fromList(key16),
      hasEncryptedTracks: true,
    );
  }

  /// 对整份完整 MP4 字节执行 CENC 解密（供离线下载落盘或单测全量校验使用）。
  ///
  /// 若输入 MP4 原本即为明文（无受保护轨道），安全返回原始字节。
  static Uint8List decryptFullBytes(Uint8List mp4Bytes, Uint8List key16) {
    if (mp4Bytes.length < 8) return mp4Bytes;
    if (!isValidMp4Head(mp4Bytes)) {
      throw const FormatException('输入数据不是有效的 ISO-BMFF MP4 文件');
    }

    final moovLoc = locateMoov(mp4Bytes, totalFileLength: mp4Bytes.length);
    if (!moovLoc.found ||
        moovLoc.moovOffset == null ||
        moovLoc.moovSize == null) {
      throw const FormatException('MP4 文件中未找到 moov 盒');
    }

    final moovStart = moovLoc.moovOffset!;
    final moovEnd = moovStart + moovLoc.moovSize!;
    if (moovEnd > mp4Bytes.length) {
      throw const FormatException('MP4 moov 盒超出文件边界');
    }

    final moovSlice = Uint8List.sublistView(mp4Bytes, moovStart, moovEnd);
    final plan = parseMoov(
      moovBytes: moovSlice,
      moovOffset: moovStart,
      key16: key16,
      fullFileBytes: mp4Bytes,
    );
    if (!plan.hasEncryptedTracks) {
      return mp4Bytes;
    }

    return plan.decryptSliceCopy(0, mp4Bytes);
  }

  // ── 内部轨道与盒子解析实现 ────────────────────────────────────────────────

  static List<Mp4CencSampleEntry>? _parseTrack({
    required Uint8List moovBytes,
    required Uint8List patchedMoov,
    required int moovOffset,
    required Mp4Box trakBox,
    Uint8List? fullFileBytes,
  }) {
    final mdia = _findChild(moovBytes, trakBox.bodyStart, trakBox.end, 'mdia');
    if (mdia == null) return null;
    final minf = _findChild(moovBytes, mdia.bodyStart, mdia.end, 'minf');
    if (minf == null) return null;
    final stbl = _findChild(moovBytes, minf.bodyStart, minf.end, 'stbl');
    if (stbl == null) return null;

    final stsd = _findChild(moovBytes, stbl.bodyStart, stbl.end, 'stsd');
    if (stsd == null || stsd.bodyStart + 8 > stsd.end) return null;

    final entryCount = _readUint32(moovBytes, stsd.bodyStart + 4);
    var entryCursor = stsd.bodyStart + 8;

    _TrackProtectionInfo? protection;
    for (var idx = 0; idx < entryCount && entryCursor + 8 <= stsd.end; idx++) {
      final entry = _readBoxHeader(moovBytes, entryCursor, stsd.end);
      if (entry == null) break;
      entryCursor = entry.end;

      if (entry.type != 'encv' &&
          entry.type != 'enca' &&
          entry.type != 'encs') {
        continue;
      }

      final info = _parseProtectionEntry(moovBytes, entry);
      // 抹除样本条目加密标记：恢复原始 FourCC 并把 sinf 改为 free
      _patchFourCC(patchedMoov, entry.offset, info.originalFormat);
      _patchFourCC(patchedMoov, info.sinfBox.offset, 'free');
      protection ??= info;
    }

    if (protection == null || !protection.isProtected) {
      return null;
    }

    // 解析样本大小与文件偏移表（stsz + stsc + stco/co64）
    final sampleSizes = _parseStsz(moovBytes, stbl);
    if (sampleSizes.isEmpty) {
      return const <Mp4CencSampleEntry>[];
    }

    final chunkOffsets = _parseChunkOffsets(moovBytes, stbl);
    final stscEntries = _parseStsc(moovBytes, stbl);
    final sampleOffsets = _computeSampleOffsets(
      sampleSizes: sampleSizes,
      chunkOffsets: chunkOffsets,
      stscEntries: stscEntries,
    );

    // 定位 senc / PIFF uuid(senc) 或回退 saiz + saio
    final sencBox = _findSencBox(moovBytes, stbl, trakBox);
    final saizBox = _findChild(moovBytes, stbl.bodyStart, stbl.end, 'saiz');
    final saioBox = _findChild(moovBytes, stbl.bodyStart, stbl.end, 'saio');

    final List<_SampleAuxInfo> auxInfos;
    if (sencBox != null) {
      auxInfos = _parseSencBox(
        moovBytes,
        sencBox,
        perSampleIvSize: protection.perSampleIvSize,
        defaultConstantIv: protection.defaultConstantIv,
      );
      _patchFourCC(patchedMoov, sencBox.offset, 'free');
    } else if (saizBox != null && saioBox != null) {
      auxInfos = _parseSaizSaio(
        moovBytes: moovBytes,
        moovOffset: moovOffset,
        saizBox: saizBox,
        saioBox: saioBox,
        perSampleIvSize: protection.perSampleIvSize,
        defaultConstantIv: protection.defaultConstantIv,
        fullFileBytes: fullFileBytes,
      );
    } else if (protection.perSampleIvSize == 0 &&
        protection.defaultConstantIv != null) {
      // 恒定 IV 且无逐样本 senc 时，所有样本共享 defaultConstantIv
      final constIv16 = _normalizeIv16(protection.defaultConstantIv!);
      auxInfos = List<_SampleAuxInfo>.filled(
        sampleSizes.length,
        _SampleAuxInfo(iv16: constIv16),
      );
    } else {
      throw const FormatException('MP4 CENC 受保护轨道缺少 senc 或 saiz/saio 加密索引');
    }

    if (saizBox != null) {
      _patchFourCC(patchedMoov, saizBox.offset, 'free');
    }
    if (saioBox != null) {
      _patchFourCC(patchedMoov, saioBox.offset, 'free');
    }

    final count = sampleOffsets.length < auxInfos.length
        ? sampleOffsets.length
        : auxInfos.length;
    final entries = <Mp4CencSampleEntry>[];
    for (var i = 0; i < count; i++) {
      final size = sampleSizes[i];
      if (size <= 0) continue;
      entries.add(
        Mp4CencSampleEntry(
          offset: sampleOffsets[i],
          size: size,
          iv16: auxInfos[i].iv16,
          subsamples: auxInfos[i].subsamples,
        ),
      );
    }
    return entries;
  }

  static _TrackProtectionInfo _parseProtectionEntry(
    Uint8List data,
    Mp4Box entry,
  ) {
    final sinf = _findSinfBox(data, entry);
    if (sinf == null) {
      throw FormatException('MP4 ${entry.type} 样本条目缺少 sinf 保护信息盒');
    }

    final frma = _findChild(data, sinf.bodyStart, sinf.end, 'frma');
    if (frma == null || frma.bodyStart + 4 > frma.end) {
      throw const FormatException('MP4 sinf 缺少有效的 frma 原始编码盒');
    }
    final originalFormat = _readFourCC(data, frma.bodyStart);
    if (!_isPrintableFourCC(originalFormat)) {
      throw FormatException('MP4 frma 原始编码非法: $originalFormat');
    }

    final schm = _findChild(data, sinf.bodyStart, sinf.end, 'schm');
    if (schm != null && schm.bodyStart + 8 <= schm.end) {
      final schemeType = _readFourCC(data, schm.bodyStart + 4);
      if (schemeType != 'cenc') {
        throw FormatException(
          '不支持的 MP4 加密方案 "$schemeType"（当前仅支持标准 cenc / AES-128-CTR）',
        );
      }
    }

    final schi = _findChild(data, sinf.bodyStart, sinf.end, 'schi');
    if (schi == null) {
      throw const FormatException('MP4 sinf 缺少 schi 盒');
    }
    final tenc = _findChild(data, schi.bodyStart, schi.end, 'tenc');
    if (tenc == null || tenc.bodyStart + 24 > tenc.end) {
      throw const FormatException('MP4 schi 缺少有效的 tenc 轨道加密盒');
    }

    final defaultIsProtected = data[tenc.bodyStart + 6];
    final perSampleIvSize = data[tenc.bodyStart + 7];
    if (perSampleIvSize != 0 && perSampleIvSize != 8 && perSampleIvSize != 16) {
      throw FormatException('不支持的 CENC perSampleIvSize: $perSampleIvSize');
    }

    Uint8List? defaultConstantIv;
    if (perSampleIvSize == 0 && tenc.bodyStart + 25 <= tenc.end) {
      final constIvSize = data[tenc.bodyStart + 24];
      if ((constIvSize == 8 || constIvSize == 16) &&
          tenc.bodyStart + 25 + constIvSize <= tenc.end) {
        defaultConstantIv = Uint8List.fromList(
          data.sublist(tenc.bodyStart + 25, tenc.bodyStart + 25 + constIvSize),
        );
      }
    }

    return _TrackProtectionInfo(
      originalFormat: originalFormat,
      sinfBox: sinf,
      isProtected: defaultIsProtected != 0,
      perSampleIvSize: perSampleIvSize,
      defaultConstantIv: defaultConstantIv,
    );
  }

  static Mp4Box? _findSinfBox(Uint8List data, Mp4Box entry) {
    // 优先按 ISO-BMFF 规范固定字段长度跳过后顺序遍历子盒
    final fixedSkipCandidates = switch (entry.type) {
      'encv' => const <int>[78],
      'enca' => const <int>[28, 44, 64],
      _ => const <int>[8],
    };
    for (final skip in fixedSkipCandidates) {
      final start = entry.bodyStart + skip;
      if (start + 8 <= entry.end) {
        final direct = _findChild(data, start, entry.end, 'sinf');
        if (direct != null) return direct;
      }
    }

    // 兜底：在样本条目内部搜索携带合法尺寸的 `sinf` 盒（兼容扩展样本头）
    var pos = entry.bodyStart + 8;
    while (pos + 8 <= entry.end) {
      if (data[pos + 4] == 0x73 &&
          data[pos + 5] == 0x69 &&
          data[pos + 6] == 0x6e &&
          data[pos + 7] == 0x66) {
        final candidate = _readBoxHeader(data, pos, entry.end);
        if (candidate != null &&
            candidate.type == 'sinf' &&
            _findChild(data, candidate.bodyStart, candidate.end, 'frma') !=
                null) {
          return candidate;
        }
      }
      pos++;
    }
    return null;
  }

  static Mp4Box? _findSencBox(Uint8List data, Mp4Box stbl, Mp4Box trak) {
    for (final container in <Mp4Box>[stbl, trak]) {
      final children = _listChildren(data, container.bodyStart, container.end);
      for (final box in children) {
        if (box.type == 'senc') return box;
        if (box.type == 'uuid' &&
            box.bodyStart + 16 <= box.end &&
            _matchesUuid(data, box.bodyStart, _piffSencUuid)) {
          return box;
        }
      }
    }
    return null;
  }

  static List<_SampleAuxInfo> _parseSencBox(
    Uint8List data,
    Mp4Box sencBox, {
    required int perSampleIvSize,
    required Uint8List? defaultConstantIv,
  }) {
    final fullBoxStart =
        sencBox.type == 'uuid' ? sencBox.bodyStart + 16 : sencBox.bodyStart;
    if (fullBoxStart + 8 > sencBox.end) {
      throw const FormatException('MP4 senc 盒长度不足');
    }

    final flags = (data[fullBoxStart + 1] << 16) |
        (data[fullBoxStart + 2] << 8) |
        data[fullBoxStart + 3];
    final useSubsamples = (flags & 0x02) != 0;
    final sampleCount = _readUint32(data, fullBoxStart + 4);

    var cursor = fullBoxStart + 8;
    final result = <_SampleAuxInfo>[];
    for (var i = 0; i < sampleCount; i++) {
      final Uint8List iv16;
      if (perSampleIvSize > 0) {
        if (cursor + perSampleIvSize > sencBox.end) {
          throw const FormatException('MP4 senc 样本 IV 超出盒边界');
        }
        iv16 = _normalizeIv16(
          Uint8List.sublistView(data, cursor, cursor + perSampleIvSize),
        );
        cursor += perSampleIvSize;
      } else if (defaultConstantIv != null) {
        iv16 = _normalizeIv16(defaultConstantIv);
      } else {
        throw const FormatException('MP4 CENC 缺少样本 IV 与默认恒定 IV');
      }

      List<Mp4CencSubsample>? subsamples;
      if (useSubsamples) {
        if (cursor + 2 > sencBox.end) {
          throw const FormatException('MP4 senc 子样本计数超出盒边界');
        }
        final subCount = _readUint16(data, cursor);
        cursor += 2;
        if (cursor + subCount * 6 > sencBox.end) {
          throw const FormatException('MP4 senc 子样本表超出盒边界');
        }
        subsamples = List<Mp4CencSubsample>.generate(subCount, (_) {
          final clearBytes = _readUint16(data, cursor);
          final encryptedBytes = _readUint32(data, cursor + 2);
          cursor += 6;
          return Mp4CencSubsample(
            clearBytes: clearBytes,
            encryptedBytes: encryptedBytes,
          );
        }, growable: false);
      }

      result.add(_SampleAuxInfo(iv16: iv16, subsamples: subsamples));
    }
    return result;
  }

  static List<_SampleAuxInfo> _parseSaizSaio({
    required Uint8List moovBytes,
    required int moovOffset,
    required Mp4Box saizBox,
    required Mp4Box saioBox,
    required int perSampleIvSize,
    required Uint8List? defaultConstantIv,
    Uint8List? fullFileBytes,
  }) {
    // 1. 解析 saiz
    var saizPos = saizBox.bodyStart;
    if (saizPos + 9 > saizBox.end) {
      throw const FormatException('MP4 saiz 盒长度不足');
    }
    final saizFlags = (moovBytes[saizPos + 1] << 16) |
        (moovBytes[saizPos + 2] << 8) |
        moovBytes[saizPos + 3];
    saizPos += 4;
    if ((saizFlags & 0x01) != 0) {
      saizPos += 8; // aux_info_type + aux_info_type_parameter
    }
    if (saizPos + 5 > saizBox.end) {
      throw const FormatException('MP4 saiz 头部超出盒边界');
    }
    final defaultInfoSize = moovBytes[saizPos];
    final sampleCount = _readUint32(moovBytes, saizPos + 1);
    saizPos += 5;

    final infoSizes = List<int>.filled(sampleCount, defaultInfoSize);
    if (defaultInfoSize == 0) {
      if (saizPos + sampleCount > saizBox.end) {
        throw const FormatException('MP4 saiz 样本长度表超出盒边界');
      }
      for (var i = 0; i < sampleCount; i++) {
        infoSizes[i] = moovBytes[saizPos + i];
      }
    }

    // 2. 解析 saio 获取辅助加密信息绝对文件偏移
    var saioPos = saioBox.bodyStart;
    if (saioPos + 8 > saioBox.end) {
      throw const FormatException('MP4 saio 盒长度不足');
    }
    final saioVersion = moovBytes[saioPos];
    final saioFlags = (moovBytes[saioPos + 1] << 16) |
        (moovBytes[saioPos + 2] << 8) |
        moovBytes[saioPos + 3];
    saioPos += 4;
    if ((saioFlags & 0x01) != 0) {
      saioPos += 8;
    }
    if (saioPos + 4 > saioBox.end) {
      throw const FormatException('MP4 saio 计数超出盒边界');
    }
    final offsetCount = _readUint32(moovBytes, saioPos);
    saioPos += 4;
    if (offsetCount == 0) {
      throw const FormatException('MP4 saio 偏移列表为空');
    }

    final int auxFileOffset;
    if (saioVersion == 0) {
      if (saioPos + 4 > saioBox.end) {
        throw const FormatException('MP4 saio v0 偏移超出盒边界');
      }
      auxFileOffset = _readUint32(moovBytes, saioPos);
    } else {
      if (saioPos + 8 > saioBox.end) {
        throw const FormatException('MP4 saio v1 偏移超出盒边界');
      }
      auxFileOffset = _readUint64(moovBytes, saioPos);
    }

    final totalAuxBytes = infoSizes.fold<int>(0, (sum, v) => sum + v);
    final Uint8List auxSource;
    final int auxStart;
    if (auxFileOffset >= moovOffset &&
        auxFileOffset + totalAuxBytes <= moovOffset + moovBytes.length) {
      auxSource = moovBytes;
      auxStart = auxFileOffset - moovOffset;
    } else if (fullFileBytes != null &&
        auxFileOffset >= 0 &&
        auxFileOffset + totalAuxBytes <= fullFileBytes.length) {
      auxSource = fullFileBytes;
      auxStart = auxFileOffset;
    } else {
      throw FormatException(
        'MP4 saio 辅助加密信息位于 moov 外部（偏移 $auxFileOffset，长度 $totalAuxBytes）',
      );
    }

    var cursor = auxStart;
    final result = <_SampleAuxInfo>[];
    for (var i = 0; i < sampleCount; i++) {
      final entrySize = infoSizes[i];
      final entryEnd = cursor + entrySize;
      final Uint8List iv16;
      if (perSampleIvSize > 0) {
        if (cursor + perSampleIvSize > entryEnd) {
          throw const FormatException('MP4 saio 样本 IV 超出辅助信息条目边界');
        }
        iv16 = _normalizeIv16(
          Uint8List.sublistView(auxSource, cursor, cursor + perSampleIvSize),
        );
        cursor += perSampleIvSize;
      } else if (defaultConstantIv != null) {
        iv16 = _normalizeIv16(defaultConstantIv);
      } else {
        throw const FormatException('MP4 CENC 缺少有效 IV');
      }

      List<Mp4CencSubsample>? subsamples;
      if (entryEnd - cursor >= 2) {
        final subCount = _readUint16(auxSource, cursor);
        cursor += 2;
        if (cursor + subCount * 6 > entryEnd) {
          throw const FormatException('MP4 saio 子样本表超出条目边界');
        }
        subsamples = List<Mp4CencSubsample>.generate(subCount, (_) {
          final clearBytes = _readUint16(auxSource, cursor);
          final encryptedBytes = _readUint32(auxSource, cursor + 2);
          cursor += 6;
          return Mp4CencSubsample(
            clearBytes: clearBytes,
            encryptedBytes: encryptedBytes,
          );
        }, growable: false);
      }

      cursor = entryEnd;
      result.add(_SampleAuxInfo(iv16: iv16, subsamples: subsamples));
    }
    return result;
  }

  static List<int> _parseStsz(Uint8List data, Mp4Box stbl) {
    final stsz = _findChild(data, stbl.bodyStart, stbl.end, 'stsz');
    if (stsz == null || stsz.bodyStart + 12 > stsz.end) {
      throw const FormatException('MP4 stbl 缺少有效的 stsz 盒');
    }
    final uniformSize = _readUint32(data, stsz.bodyStart + 4);
    final sampleCount = _readUint32(data, stsz.bodyStart + 8);
    if (uniformSize > 0) {
      return List<int>.filled(sampleCount, uniformSize);
    }
    if (stsz.bodyStart + 12 + sampleCount * 4 > stsz.end) {
      throw const FormatException('MP4 stsz 样本尺寸表超出盒边界');
    }
    return List<int>.generate(
      sampleCount,
      (i) => _readUint32(data, stsz.bodyStart + 12 + i * 4),
      growable: false,
    );
  }

  static List<int> _parseChunkOffsets(Uint8List data, Mp4Box stbl) {
    final stco = _findChild(data, stbl.bodyStart, stbl.end, 'stco');
    if (stco != null && stco.bodyStart + 8 <= stco.end) {
      final count = _readUint32(data, stco.bodyStart + 4);
      if (stco.bodyStart + 8 + count * 4 > stco.end) {
        throw const FormatException('MP4 stco 块偏移表超出盒边界');
      }
      return List<int>.generate(
        count,
        (i) => _readUint32(data, stco.bodyStart + 8 + i * 4),
        growable: false,
      );
    }

    final co64 = _findChild(data, stbl.bodyStart, stbl.end, 'co64');
    if (co64 != null && co64.bodyStart + 8 <= co64.end) {
      final count = _readUint32(data, co64.bodyStart + 4);
      if (co64.bodyStart + 8 + count * 8 > co64.end) {
        throw const FormatException('MP4 co64 64 位块偏移表超出盒边界');
      }
      return List<int>.generate(
        count,
        (i) => _readUint64(data, co64.bodyStart + 8 + i * 8),
        growable: false,
      );
    }

    throw const FormatException('MP4 stbl 缺少 stco 或 co64 块偏移表');
  }

  static List<_StscEntry> _parseStsc(Uint8List data, Mp4Box stbl) {
    final stsc = _findChild(data, stbl.bodyStart, stbl.end, 'stsc');
    if (stsc == null || stsc.bodyStart + 8 > stsc.end) {
      throw const FormatException('MP4 stbl 缺少有效的 stsc 盒');
    }
    final count = _readUint32(data, stsc.bodyStart + 4);
    if (stsc.bodyStart + 8 + count * 12 > stsc.end) {
      throw const FormatException('MP4 stsc 表超出盒边界');
    }
    return List<_StscEntry>.generate(count, (i) {
      final base = stsc.bodyStart + 8 + i * 12;
      return _StscEntry(
        firstChunk: _readUint32(data, base),
        samplesPerChunk: _readUint32(data, base + 4),
      );
    }, growable: false);
  }

  static List<int> _computeSampleOffsets({
    required List<int> sampleSizes,
    required List<int> chunkOffsets,
    required List<_StscEntry> stscEntries,
  }) {
    final offsets = List<int>.filled(sampleSizes.length, 0);
    var sampleIdx = 0;

    for (var entryIdx = 0; entryIdx < stscEntries.length; entryIdx++) {
      final entry = stscEntries[entryIdx];
      final firstChunk0 = entry.firstChunk - 1;
      final nextFirstChunk0 = entryIdx + 1 < stscEntries.length
          ? stscEntries[entryIdx + 1].firstChunk - 1
          : chunkOffsets.length;

      for (var chunkIdx = firstChunk0;
          chunkIdx < nextFirstChunk0 &&
              chunkIdx < chunkOffsets.length &&
              sampleIdx < sampleSizes.length;
          chunkIdx++) {
        if (chunkIdx < 0) continue;
        var cursor = chunkOffsets[chunkIdx];
        for (var s = 0;
            s < entry.samplesPerChunk && sampleIdx < sampleSizes.length;
            s++) {
          offsets[sampleIdx] = cursor;
          cursor += sampleSizes[sampleIdx];
          sampleIdx++;
        }
      }
    }

    return offsets;
  }

  // ── 底层字节与盒读写工具 ──────────────────────────────────────────────────

  static Mp4Box? _readBoxHeader(
    Uint8List data,
    int offset,
    int limit, {
    bool allowTruncated = false,
    int? openEndSize,
  }) {
    if (offset < 0 || offset + 8 > limit) return null;
    var size = _readUint32(data, offset);
    final type = _readFourCC(data, offset + 4);
    if (!_isPrintableFourCC(type)) return null;

    var headerSize = 8;
    if (size == 1) {
      if (offset + 16 > limit) return null;
      size = _readUint64(data, offset + 8);
      headerSize = 16;
    } else if (size == 0) {
      size = openEndSize ?? (limit - offset);
    }

    if (size < headerSize) return null;
    if (!allowTruncated && offset + size > limit) return null;

    return Mp4Box(
      type: type,
      offset: offset,
      size: size,
      headerSize: headerSize,
    );
  }

  static List<Mp4Box> _listChildren(Uint8List data, int start, int end) {
    final list = <Mp4Box>[];
    var cursor = start;
    while (cursor + 8 <= end) {
      final box = _readBoxHeader(data, cursor, end);
      if (box == null || box.size <= 0) break;
      list.add(box);
      cursor = box.end;
    }
    return list;
  }

  static Mp4Box? _findChild(Uint8List data, int start, int end, String type) {
    for (final box in _listChildren(data, start, end)) {
      if (box.type == type) return box;
    }
    return null;
  }

  static void _patchFourCC(Uint8List buffer, int boxOffset, String fourCC) {
    assert(fourCC.length == 4);
    for (var i = 0; i < 4; i++) {
      buffer[boxOffset + 4 + i] = fourCC.codeUnitAt(i);
    }
  }

  static Uint8List _normalizeIv16(Uint8List rawIv) {
    final iv16 = Uint8List(16);
    final copyLen = rawIv.length < 16 ? rawIv.length : 16;
    iv16.setRange(0, copyLen, rawIv);
    return iv16;
  }

  static bool _matchesUuid(Uint8List data, int offset, List<int> expected) {
    for (var i = 0; i < 16; i++) {
      if (data[offset + i] != expected[i]) return false;
    }
    return true;
  }

  static int _readUint16(Uint8List data, int offset) =>
      (data[offset] << 8) | data[offset + 1];

  static int _readUint32(Uint8List data, int offset) =>
      (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];

  static int _readUint64(Uint8List data, int offset) {
    final high = _readUint32(data, offset);
    final low = _readUint32(data, offset + 4);
    return high * 4294967296 + low;
  }

  static String _readFourCC(Uint8List data, int offset) =>
      String.fromCharCodes(data.sublist(offset, offset + 4));

  static bool _isPrintableFourCC(String value) {
    if (value.length != 4) return false;
    for (var i = 0; i < 4; i++) {
      final code = value.codeUnitAt(i);
      if (code < 0x20 || code > 0x7E) return false;
    }
    return true;
  }

  static Uint8List _decodeHex(String hex) {
    if (hex.length.isOdd) {
      throw const FormatException('Hex 字符串长度必须为偶数');
    }
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static Uint8List? _decodeBase64Flex(String raw) {
    try {
      final normalized = base64.normalize(
        raw.replaceAll('-', '+').replaceAll('_', '/'),
      );
      return Uint8List.fromList(base64Decode(normalized));
    } on FormatException {
      return null;
    }
  }
}

class _TrackProtectionInfo {
  const _TrackProtectionInfo({
    required this.originalFormat,
    required this.sinfBox,
    required this.isProtected,
    required this.perSampleIvSize,
    this.defaultConstantIv,
  });

  final String originalFormat;
  final Mp4Box sinfBox;
  final bool isProtected;
  final int perSampleIvSize;
  final Uint8List? defaultConstantIv;
}

class _StscEntry {
  const _StscEntry({
    required this.firstChunk,
    required this.samplesPerChunk,
  });

  final int firstChunk;
  final int samplesPerChunk;
}

class _SampleAuxInfo {
  const _SampleAuxInfo({
    required this.iv16,
    this.subsamples,
  });

  final Uint8List iv16;
  final List<Mp4CencSubsample>? subsamples;
}

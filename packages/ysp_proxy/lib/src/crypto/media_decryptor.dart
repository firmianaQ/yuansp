import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

import 'mp4_cenc_decryptor.dart';

/// 媒体字节解密工具类，支持循环异或、AES-CBC 与 AES-ECB 解密及明文图片魔数校验。
abstract final class MediaDecryptor {
  static final RegExp _hexPattern = RegExp(r'^[0-9a-fA-F]+$');

  /// 对原始字节按指定规则执行解密；未启用或已是明文图片时原样返回。
  static Uint8List decryptBytes(Uint8List sourceBytes, MediaDecryptSpec? spec) {
    if (spec == null || !spec.isEnabled || sourceBytes.isEmpty) {
      return sourceBytes;
    }

    if (spec.algorithm == MediaDecryptAlgorithm.mp4Cenc) {
      final key16 = Mp4CencDecryptor.parseKey(spec.key);
      return Mp4CencDecryptor.decryptFullBytes(sourceBytes, key16);
    }

    if (spec.headerMagicCheck && isPlainImage(sourceBytes)) {
      return sourceBytes;
    }

    final hasPartialLimit =
        spec.byteLength > 0 && spec.byteLength < sourceBytes.length;
    final targetLength =
        hasPartialLimit ? spec.byteLength : sourceBytes.length;
    final targetSlice = hasPartialLimit
        ? Uint8List.sublistView(sourceBytes, 0, targetLength)
        : sourceBytes;

    final Uint8List decryptedHead;
    switch (spec.algorithm) {
      case MediaDecryptAlgorithm.none:
        return sourceBytes;
      case MediaDecryptAlgorithm.xor:
        final keyBytes = _parseXorKey(spec.key);
        if (keyBytes.isEmpty) return sourceBytes;
        decryptedHead = _xorTransform(targetSlice, keyBytes);
      case MediaDecryptAlgorithm.aesCbc:
        final keyBytes = _parseAesKey(spec.key);
        if (keyBytes.isEmpty) return sourceBytes;
        final ivBytes = _parseAesIv(spec.iv);
        decryptedHead = _aesDecrypt(
          targetSlice,
          keyBytes: keyBytes,
          ivBytes: ivBytes,
          isCbc: true,
          allowRawBlockFallback: hasPartialLimit,
        );
      case MediaDecryptAlgorithm.aesEcb:
        final keyBytes = _parseAesKey(spec.key);
        if (keyBytes.isEmpty) return sourceBytes;
        decryptedHead = _aesDecrypt(
          targetSlice,
          keyBytes: keyBytes,
          ivBytes: null,
          isCbc: false,
          allowRawBlockFallback: hasPartialLimit,
        );
      case MediaDecryptAlgorithm.mp4Cenc:
        return sourceBytes;
    }

    if (!hasPartialLimit) {
      return decryptedHead;
    }

    final tail = Uint8List.sublistView(sourceBytes, targetLength);
    final merged = Uint8List(decryptedHead.length + tail.length);
    merged.setRange(0, decryptedHead.length, decryptedHead);
    merged.setRange(decryptedHead.length, merged.length, tail);
    return merged;
  }

  /// 对明文字节按指定规则执行加密（主要用于工具链与集成测试）。
  static Uint8List encryptBytes(Uint8List plainBytes, MediaDecryptSpec? spec) {
    if (spec == null || !spec.isEnabled || plainBytes.isEmpty) {
      return plainBytes;
    }

    final hasPartialLimit =
        spec.byteLength > 0 && spec.byteLength < plainBytes.length;
    final targetLength = hasPartialLimit ? spec.byteLength : plainBytes.length;
    final targetSlice = hasPartialLimit
        ? Uint8List.sublistView(plainBytes, 0, targetLength)
        : plainBytes;

    final Uint8List encryptedHead;
    switch (spec.algorithm) {
      case MediaDecryptAlgorithm.none:
        return plainBytes;
      case MediaDecryptAlgorithm.xor:
        final keyBytes = _parseXorKey(spec.key);
        if (keyBytes.isEmpty) return plainBytes;
        encryptedHead = _xorTransform(targetSlice, keyBytes);
      case MediaDecryptAlgorithm.aesCbc:
        final keyBytes = _parseAesKey(spec.key);
        if (keyBytes.isEmpty) return plainBytes;
        final ivBytes = _parseAesIv(spec.iv);
        encryptedHead = _aesEncrypt(
          targetSlice,
          keyBytes: keyBytes,
          ivBytes: ivBytes,
          isCbc: true,
          rawBlocksOnly: hasPartialLimit && targetSlice.length % 16 == 0,
        );
      case MediaDecryptAlgorithm.aesEcb:
        final keyBytes = _parseAesKey(spec.key);
        if (keyBytes.isEmpty) return plainBytes;
        encryptedHead = _aesEncrypt(
          targetSlice,
          keyBytes: keyBytes,
          ivBytes: null,
          isCbc: false,
          rawBlocksOnly: hasPartialLimit && targetSlice.length % 16 == 0,
        );
      case MediaDecryptAlgorithm.mp4Cenc:
        throw UnsupportedError('mp4Cenc 为容器级加密方案，不支持通过平铺字节流直接加密');
    }

    if (!hasPartialLimit) {
      return encryptedHead;
    }

    final tail = Uint8List.sublistView(plainBytes, targetLength);
    final merged = Uint8List(encryptedHead.length + tail.length);
    merged.setRange(0, encryptedHead.length, encryptedHead);
    merged.setRange(encryptedHead.length, merged.length, tail);
    return merged;
  }

  /// 判断给定字节头是否已匹配常见明文图片格式（PNG / JPEG / GIF / WEBP）。
  static bool isPlainImage(Uint8List bytes) {
    if (bytes.length < 4) return false;

    // 校验 PNG 魔数：89 50 4E 47 0D 0A 1A 0A（前 8 字节）
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return true;
    }

    // 校验 JPEG 魔数：FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }

    // 校验 GIF 魔数：GIF87a / GIF89a
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61) {
      return true;
    }

    // 校验 WEBP 魔数：RIFF....WEBP
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }

    return false;
  }

  static Uint8List _xorTransform(Uint8List input, Uint8List keyBytes) {
    final output = Uint8List(input.length);
    final keyLen = keyBytes.length;
    for (var i = 0; i < input.length; i++) {
      output[i] = input[i] ^ keyBytes[i % keyLen];
    }
    return output;
  }

  static Uint8List _aesDecrypt(
    Uint8List input, {
    required Uint8List keyBytes,
    required Uint8List? ivBytes,
    required bool isCbc,
    required bool allowRawBlockFallback,
  }) {
    final BlockCipher baseCipher = isCbc
        ? CBCBlockCipher(AESEngine())
        : ECBBlockCipher(AESEngine());
    final CipherParameters baseParams = isCbc
        ? ParametersWithIV<KeyParameter>(
            KeyParameter(keyBytes),
            ivBytes ?? Uint8List(16),
          )
        : KeyParameter(keyBytes);

    try {
      final padded = PaddedBlockCipherImpl(PKCS7Padding(), baseCipher);
      padded.init(
        false,
        PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
          baseParams,
          null,
        ),
      );
      return padded.process(input);
    } on Object {
      // 兼容全量或局部 AES-CBC / AES-ECB 无填充（NoPadding）加密载荷：
      // 无论是否 16 字节对齐，末尾补零对齐后逐块解密再截回原始字节长度
      if (input.isNotEmpty) {
        final rawCipher = isCbc
            ? CBCBlockCipher(AESEngine())
            : ECBBlockCipher(AESEngine());
        rawCipher.init(false, baseParams);
        final alignedLen = (input.length + 15) & ~15;
        final alignedInput = alignedLen == input.length
            ? input
            : (Uint8List(alignedLen)..setRange(0, input.length, input));
        final out = Uint8List(alignedLen);
        for (var offset = 0; offset < alignedLen; offset += 16) {
          rawCipher.processBlock(alignedInput, offset, out, offset);
        }
        return alignedLen == input.length
            ? out
            : Uint8List.sublistView(out, 0, input.length);
      }
      if (allowRawBlockFallback) {
        return Uint8List(0);
      }
      rethrow;
    }
  }

  static Uint8List _aesEncrypt(
    Uint8List input, {
    required Uint8List keyBytes,
    required Uint8List? ivBytes,
    required bool isCbc,
    required bool rawBlocksOnly,
  }) {
    final BlockCipher baseCipher = isCbc
        ? CBCBlockCipher(AESEngine())
        : ECBBlockCipher(AESEngine());
    final CipherParameters baseParams = isCbc
        ? ParametersWithIV<KeyParameter>(
            KeyParameter(keyBytes),
            ivBytes ?? Uint8List(16),
          )
        : KeyParameter(keyBytes);

    if (rawBlocksOnly) {
      baseCipher.init(true, baseParams);
      final out = Uint8List(input.length);
      for (var offset = 0; offset < input.length; offset += 16) {
        baseCipher.processBlock(input, offset, out, offset);
      }
      return out;
    }

    final padded = PaddedBlockCipherImpl(PKCS7Padding(), baseCipher);
    padded.init(
      true,
      PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
        baseParams,
        null,
      ),
    );
    return padded.process(input);
  }

  static Uint8List _parseXorKey(String? raw) {
    if (raw == null || raw.isEmpty) return Uint8List(0);
    final explicit = _decodeExplicitPrefix(raw);
    if (explicit != null) return explicit;
    return Uint8List.fromList(utf8.encode(raw));
  }

  static Uint8List _parseAesKey(String? raw) {
    if (raw == null || raw.isEmpty) return Uint8List(0);
    final explicit = _decodeExplicitPrefix(raw);
    if (explicit != null) {
      return _normalizeAesKeyLength(explicit);
    }

    // 含 Base64 填充符且解码后恰好为标准 AES 密钥长度时，优先识别为 Base64
    if (raw.endsWith('=')) {
      final b64 = _tryDecodeBase64(raw);
      if (b64 != null && _isValidAesKeyLen(b64.length)) {
        return b64;
      }
    }

    // 若 UTF-8 字节长度直接符合 AES-128/192/256（16/24/32 字节），直接采用
    final utf8Bytes = Uint8List.fromList(utf8.encode(raw));
    if (_isValidAesKeyLen(utf8Bytes.length)) {
      return utf8Bytes;
    }

    // 若为纯十六进制且解码后长度符合 AES 密钥长度（如 64 位 Hex 对应 32 字节密钥）
    if (_hexPattern.hasMatch(raw) && raw.length % 2 == 0) {
      final hexDecoded = _decodeHex(raw);
      if (_isValidAesKeyLen(hexDecoded.length)) {
        return hexDecoded;
      }
    }

    // 尝试无等号 Base64
    final b64 = _tryDecodeBase64(raw);
    if (b64 != null && _isValidAesKeyLen(b64.length)) {
      return b64;
    }

    return _normalizeAesKeyLength(utf8Bytes);
  }

  static Uint8List _parseAesIv(String? raw) {
    if (raw == null || raw.isEmpty) return Uint8List(16);
    final explicit = _decodeExplicitPrefix(raw);
    if (explicit != null) {
      return _fitFixedLength(explicit, 16);
    }

    final utf8Bytes = Uint8List.fromList(utf8.encode(raw));
    if (utf8Bytes.length == 16) {
      return utf8Bytes;
    }

    if (raw.length == 32 && _hexPattern.hasMatch(raw)) {
      return _decodeHex(raw);
    }

    final b64 = _tryDecodeBase64(raw);
    if (b64 != null && b64.length == 16) {
      return b64;
    }

    return _fitFixedLength(utf8Bytes, 16);
  }

  static Uint8List? _decodeExplicitPrefix(String raw) {
    final lower = raw.toLowerCase();
    if (lower.startsWith('hex:')) {
      return _decodeHex(raw.substring(4).trim());
    }
    if (lower.startsWith('base64:')) {
      return _tryDecodeBase64(raw.substring(7).trim()) ?? Uint8List(0);
    }
    if (lower.startsWith('utf8:')) {
      return Uint8List.fromList(utf8.encode(raw.substring(5)));
    }
    return null;
  }

  static Uint8List _decodeHex(String hexStr) {
    final cleaned = hexStr.replaceAll(RegExp(r'\s+'), '');
    if (cleaned.length.isOdd) {
      throw const FormatException('十六进制密钥长度必须为偶数');
    }
    final result = Uint8List(cleaned.length ~/ 2);
    for (var i = 0; i < result.length; i++) {
      result[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return result;
  }

  static Uint8List? _tryDecodeBase64(String raw) {
    try {
      final normalized = base64.normalize(raw.trim());
      return Uint8List.fromList(base64Decode(normalized));
    } on Object {
      return null;
    }
  }

  static bool _isValidAesKeyLen(int len) => len == 16 || len == 24 || len == 32;

  static Uint8List _normalizeAesKeyLength(Uint8List bytes) {
    if (_isValidAesKeyLen(bytes.length)) return bytes;
    if (bytes.length < 16) return _fitFixedLength(bytes, 16);
    if (bytes.length < 24) return _fitFixedLength(bytes, 24);
    if (bytes.length < 32) return _fitFixedLength(bytes, 32);
    return Uint8List.sublistView(bytes, 0, 32);
  }

  static Uint8List _fitFixedLength(Uint8List bytes, int targetLen) {
    if (bytes.length == targetLen) return bytes;
    final out = Uint8List(targetLen);
    final copyLen = bytes.length < targetLen ? bytes.length : targetLen;
    out.setRange(0, copyLen, bytes);
    return out;
  }
}

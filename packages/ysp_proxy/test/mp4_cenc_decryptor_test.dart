import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:test/test.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

/// 构造标准 ISO-BMFF 盒子字节的工具函数。
Uint8List _box(String type, List<int> body) {
  final size = 8 + body.length;
  final out = Uint8List(size);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, size);
  for (var i = 0; i < 4; i++) {
    out[4 + i] = type.codeUnitAt(i);
  }
  out.setRange(8, size, body);
  return out;
}

Uint8List _fullBox(String type, int version, int flags, List<int> body) {
  final payload = Uint8List(4 + body.length);
  payload[0] = version & 0xFF;
  payload[1] = (flags >> 16) & 0xFF;
  payload[2] = (flags >> 8) & 0xFF;
  payload[3] = flags & 0xFF;
  payload.setRange(4, payload.length, body);
  return _box(type, payload);
}

Uint8List _concat(List<List<int>> parts) {
  final total = parts.fold<int>(0, (s, p) => s + p.length);
  final out = Uint8List(total);
  var pos = 0;
  for (final p in parts) {
    out.setRange(pos, pos + p.length, p);
    pos += p.length;
  }
  return out;
}

Uint8List _u16(int v) => Uint8List(2)..buffer.asByteData().setUint16(0, v);
Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);
Uint8List _u64(int v) {
  final out = Uint8List(8);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, v ~/ 4294967296);
  bd.setUint32(4, v % 4294967296);
  return out;
}

/// 用标准 ISO/IEC 23001-7 AES-128-CTR 对单个样本（或子样本）加密，供测试夹具生成真实 CENC MP4。
Uint8List _encryptSampleCtr({
  required Uint8List plain,
  required Uint8List key16,
  required Uint8List iv,
  List<Mp4CencSubsample>? subsamples,
}) {
  final out = Uint8List.fromList(plain);
  final iv16 = Uint8List(16)..setRange(0, iv.length, iv);
  final aes = AESEngine()..init(true, KeyParameter(key16));
  final counter = Uint8List(16);
  final ks = Uint8List(16);

  void xorSpan(int start, int len, int cipherBase) {
    for (var i = 0; i < len; i++) {
      final cipherPos = cipherBase + i;
      final blockIdx = cipherPos >> 4;
      final inBlock = cipherPos & 0x0F;
      if (i == 0 || inBlock == 0) {
        counter.setRange(0, 8, iv16);
        var carry = blockIdx;
        for (var b = 15; b >= 8; b--) {
          final sum = iv16[b] + (carry & 0xFF);
          counter[b] = sum & 0xFF;
          carry = (carry >> 8) + (sum >> 8);
        }
        aes.processBlock(counter, 0, ks, 0);
      }
      out[start + i] ^= ks[inBlock];
    }
  }

  if (subsamples == null || subsamples.isEmpty) {
    xorSpan(0, out.length, 0);
  } else {
    var pos = 0;
    var cipherPos = 0;
    for (final sub in subsamples) {
      pos += sub.clearBytes;
      if (sub.encryptedBytes > 0) {
        xorSpan(pos, sub.encryptedBytes, cipherPos);
      }
      pos += sub.encryptedBytes;
      cipherPos += sub.encryptedBytes;
    }
  }
  return out;
}

/// 构造一对严格对应的 `(encryptedMp4, expectedPlainMp4)` 测试夹具。
({Uint8List encrypted, Uint8List expectedPlain}) _buildSyntheticCencMp4({
  required Uint8List key16,
  required List<Uint8List> plainSamples,
  required List<Uint8List> ivs,
  List<List<Mp4CencSubsample>>? sampleSubsamples,
  String originalFormat = 'hvc1',
  String schemeType = 'cenc',
  bool moovAtTail = false,
  bool useCo64 = false,
  bool useSaizSaioInsteadOfSenc = false,
}) {
  final ivSize = ivs.first.length;
  final ftyp = _box('ftyp', [
    ...'isom'.codeUnits,
    0, 0, 2, 0,
    ...'isom'.codeUnits,
    ...'mp41'.codeUnits,
  ]);

  final encryptedSamples = List<Uint8List>.generate(plainSamples.length, (i) {
    return _encryptSampleCtr(
      plain: plainSamples[i],
      key16: key16,
      iv: ivs[i],
      subsamples: sampleSubsamples?[i],
    );
  });

  final plainMdatBody = _concat(plainSamples);
  final encMdatBody = _concat(encryptedSamples);
  final plainMdat = _box('mdat', plainMdatBody);
  final encMdat = _box('mdat', encMdatBody);

  Uint8List buildMoov({required int mdatBodyOffset, required bool encrypted}) {
    final frma = _box('frma', originalFormat.codeUnits);
    final schm = _fullBox('schm', 0, 0, [
      ...schemeType.codeUnits,
      0, 1, 0, 0,
    ]);
    final tenc = _fullBox('tenc', 0, 0, [
      0, // reserved
      0, // reserved
      1, // default_isProtected
      ivSize,
      ...List<int>.filled(16, 0xAA), // KID
    ]);
    final schi = _box('schi', tenc);
    final sinf = _box(encrypted ? 'sinf' : 'free', _concat([frma, schm, schi]));

    // VisualSampleEntry 固定 78 字节头 + 子盒 sinf
    final sampleEntry = _box(
      encrypted ? 'encv' : originalFormat,
      _concat([Uint8List(78), sinf]),
    );
    final stsd = _fullBox('stsd', 0, 0, _concat([_u32(1), sampleEntry]));

    final stszBody = _concat([
      _u32(0),
      _u32(plainSamples.length),
      for (final s in plainSamples) _u32(s.length),
    ]);
    final stsz = _fullBox('stsz', 0, 0, stszBody);

    final stsc = _fullBox(
      'stsc',
      0,
      0,
      _concat([_u32(1), _u32(1), _u32(plainSamples.length), _u32(1)]),
    );

    final chunkOffsetBox = useCo64
        ? _fullBox('co64', 0, 0, _concat([_u32(1), _u64(mdatBodyOffset)]))
        : _fullBox('stco', 0, 0, _concat([_u32(1), _u32(mdatBodyOffset)]));

    final auxPerSample = <Uint8List>[];
    for (var i = 0; i < plainSamples.length; i++) {
      final subs = sampleSubsamples?[i];
      if (subs != null) {
        auxPerSample.add(
          _concat([
            ivs[i],
            _u16(subs.length),
            for (final sub in subs)
              ...[_u16(sub.clearBytes), _u32(sub.encryptedBytes)],
          ]),
        );
      } else {
        auxPerSample.add(ivs[i]);
      }
    }

    final List<Uint8List> auxBoxes;
    if (!useSaizSaioInsteadOfSenc) {
      final sencFlags = sampleSubsamples != null ? 0x02 : 0x00;
      final senc = _fullBox(
        encrypted ? 'senc' : 'free',
        0,
        sencFlags,
        _concat([_u32(plainSamples.length), ...auxPerSample]),
      );
      auxBoxes = [senc];
    } else {
      // 把辅助信息存放在 stbl 内的自由盒（uuid/free）中，通过 saiz + saio 指向该绝对偏移
      final rawAux = _concat(auxPerSample);
      final auxCarrier = _box('free', rawAux);
      final saiz = _fullBox(
        encrypted ? 'saiz' : 'free',
        0,
        0,
        _concat([
          [0], // default_sample_info_size = 0
          _u32(plainSamples.length),
          [for (final a in auxPerSample) a.length],
        ]),
      );
      // 先占位构造以测量精确绝对偏移，再回填真实 saio 偏移
      final placeholderSaio = _fullBox(
        encrypted ? 'saio' : 'free',
        0,
        0,
        _concat([_u32(1), _u32(0)]),
      );
      final stblWithoutOffset = _box(
        'stbl',
        _concat([stsd, stsz, stsc, chunkOffsetBox, saiz, placeholderSaio, auxCarrier]),
      );
      final minfTmp = _box('minf', stblWithoutOffset);
      final mdiaTmp = _box('mdia', minfTmp);
      final trakTmp = _box('trak', mdiaTmp);
      final moovTmp = _box('moov', trakTmp);
      final moovStart = moovAtTail ? ftyp.length + encMdat.length : ftyp.length;
      final auxBodyAbsOffset = moovStart + moovTmp.length - rawAux.length;
      final saio = _fullBox(
        encrypted ? 'saio' : 'free',
        0,
        0,
        _concat([_u32(1), _u32(auxBodyAbsOffset)]),
      );
      auxBoxes = [saiz, saio, auxCarrier];
    }

    final stbl = _box(
      'stbl',
      _concat([stsd, stsz, stsc, chunkOffsetBox, ...auxBoxes]),
    );
    final minf = _box('minf', stbl);
    final mdia = _box('mdia', minf);
    final trak = _box('trak', mdia);
    final pssh = _fullBox(encrypted ? 'pssh' : 'free', 0, 0, Uint8List(20));
    return _box('moov', _concat([trak, pssh]));
  }

  // 两阶段计算精确 mdatBodyOffset
  final dryMoov = buildMoov(mdatBodyOffset: 0, encrypted: true);
  final mdatBodyOffset = moovAtTail
      ? ftyp.length + 8
      : ftyp.length + dryMoov.length + 8;

  final encMoov = buildMoov(mdatBodyOffset: mdatBodyOffset, encrypted: true);
  final plainMoov = buildMoov(mdatBodyOffset: mdatBodyOffset, encrypted: false);

  if (moovAtTail) {
    return (
      encrypted: _concat([ftyp, encMdat, encMoov]),
      expectedPlain: _concat([ftyp, plainMdat, plainMoov]),
    );
  }
  return (
    encrypted: _concat([ftyp, encMoov, encMdat]),
    expectedPlain: _concat([ftyp, plainMoov, plainMdat]),
  );
}

void main() {
  final testKey = Uint8List.fromList(
    List<int>.generate(16, (i) => (i * 17 + 5) & 0xFF),
  );
  final testKeyHex = testKey
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  final testKeyB64 = base64Encode(testKey);

  List<Uint8List> makeSamples() => [
    Uint8List.fromList(List<int>.generate(137, (i) => (i * 7 + 3) & 0xFF)),
    Uint8List.fromList(List<int>.generate(256, (i) => (i * 13 + 11) & 0xFF)),
    Uint8List.fromList(List<int>.generate(519, (i) => (i * 29 + 19) & 0xFF)),
  ];

  group('Mp4CencDecryptor 单元测试', () {
    test('parseKey 支持 32 位 Hex、Base64、前缀格式与 16 字节明文', () {
      expect(Mp4CencDecryptor.parseKey(testKeyHex), equals(testKey));
      expect(Mp4CencDecryptor.parseKey('hex:$testKeyHex'), equals(testKey));
      expect(Mp4CencDecryptor.parseKey(testKeyB64), equals(testKey));
      expect(Mp4CencDecryptor.parseKey('base64:$testKeyB64'), equals(testKey));
      expect(
        Mp4CencDecryptor.parseKey('0123456789abcdef'),
        equals(Uint8List.fromList(utf8.encode('0123456789abcdef'))),
      );
      expect(
        () => Mp4CencDecryptor.parseKey('too_short'),
        throwsFormatException,
      );
    });

    test('支持标准 8 字节 IV 全样本 CENC 解密并与明文逐字节一致', () {
      final samples = makeSamples();
      final ivs = [
        Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
        Uint8List.fromList([9, 10, 11, 12, 13, 14, 15, 16]),
        Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD, 0x11, 0x22, 0x33, 0x44]),
      ];
      final fixture = _buildSyntheticCencMp4(
        key16: testKey,
        plainSamples: samples,
        ivs: ivs,
      );

      expect(fixture.encrypted, isNot(equals(fixture.expectedPlain)));

      final decrypted = Mp4CencDecryptor.decryptFullBytes(
        fixture.encrypted,
        testKey,
      );
      expect(decrypted, equals(fixture.expectedPlain));

      // 通过统一 MediaDecryptor 入口同样逐字节匹配，且再次解密明文保持幂等
      final spec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.mp4Cenc,
        key: testKeyHex,
      );
      final viaDecryptor = MediaDecryptor.decryptBytes(fixture.encrypted, spec);
      expect(viaDecryptor, equals(fixture.expectedPlain));
      expect(
        MediaDecryptor.decryptBytes(viaDecryptor, spec),
        equals(fixture.expectedPlain),
      );
    });

    test('支持 16 字节 IV、co64 64 位偏移与 moov 后置布局', () {
      final samples = makeSamples();
      final ivs = List<Uint8List>.generate(
        3,
        (i) => Uint8List.fromList(
          List<int>.generate(16, (j) => ((i + 1) * 31 + j) & 0xFF),
        ),
      );
      final fixture = _buildSyntheticCencMp4(
        key16: testKey,
        plainSamples: samples,
        ivs: ivs,
        originalFormat: 'avc1',
        moovAtTail: true,
        useCo64: true,
      );

      final decrypted = Mp4CencDecryptor.decryptFullBytes(
        fixture.encrypted,
        testKey,
      );
      expect(decrypted, equals(fixture.expectedPlain));
    });

    test('支持子样本加密（senc flags=0x02）及任意未对齐切片随机访问解密', () {
      final samples = makeSamples();
      final ivs = [
        Uint8List.fromList([0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80]),
        Uint8List.fromList([0x11, 0x21, 0x31, 0x41, 0x51, 0x61, 0x71, 0x81]),
        Uint8List.fromList([0x12, 0x22, 0x32, 0x42, 0x52, 0x62, 0x72, 0x82]),
      ];
      final subsamples = [
        const [
          Mp4CencSubsample(clearBytes: 12, encryptedBytes: 48),
          Mp4CencSubsample(clearBytes: 7, encryptedBytes: 70),
        ],
        const [
          Mp4CencSubsample(clearBytes: 20, encryptedBytes: 236),
        ],
        const [
          Mp4CencSubsample(clearBytes: 5, encryptedBytes: 100),
          Mp4CencSubsample(clearBytes: 14, encryptedBytes: 200),
          Mp4CencSubsample(clearBytes: 0, encryptedBytes: 200),
        ],
      ];

      final fixture = _buildSyntheticCencMp4(
        key16: testKey,
        plainSamples: samples,
        ivs: ivs,
        sampleSubsamples: subsamples,
      );

      final loc = Mp4CencDecryptor.locateMoov(
        fixture.encrypted,
        totalFileLength: fixture.encrypted.length,
      );
      expect(loc.found, isTrue);

      final moovSlice = Uint8List.sublistView(
        fixture.encrypted,
        loc.moovOffset!,
        loc.moovOffset! + loc.moovSize!,
      );
      final plan = Mp4CencDecryptor.parseMoov(
        moovBytes: moovSlice,
        moovOffset: loc.moovOffset!,
        key16: testKey,
      );

      // 以质数步长（37 字节）切分整个文件做未对齐随机访问解密，拼接后必须与明文完全一致
      final reassembled = BytesBuilder();
      for (var pos = 0; pos < fixture.encrypted.length; pos += 37) {
        final end = (pos + 37 < fixture.encrypted.length)
            ? pos + 37
            : fixture.encrypted.length;
        final chunk = Uint8List.sublistView(fixture.encrypted, pos, end);
        reassembled.add(plan.decryptSliceCopy(pos, chunk));
      }
      expect(reassembled.takeBytes(), equals(fixture.expectedPlain));
    });

    test('支持无 senc 盒时通过 saiz + saio 解析辅助加密信息', () {
      final samples = makeSamples();
      final ivs = [
        Uint8List.fromList([1, 3, 5, 7, 9, 11, 13, 15]),
        Uint8List.fromList([2, 4, 6, 8, 10, 12, 14, 16]),
        Uint8List.fromList([21, 22, 23, 24, 25, 26, 27, 28]),
      ];
      final fixture = _buildSyntheticCencMp4(
        key16: testKey,
        plainSamples: samples,
        ivs: ivs,
        useSaizSaioInsteadOfSenc: true,
      );

      final decrypted = Mp4CencDecryptor.decryptFullBytes(
        fixture.encrypted,
        testKey,
      );
      expect(decrypted, equals(fixture.expectedPlain));
    });

    test('遇到非 cenc 方案（如 cbcs）时快速失败并抛出 FormatException', () {
      final samples = makeSamples();
      final ivs = [
        Uint8List(8),
        Uint8List(8),
        Uint8List(8),
      ];
      final fixture = _buildSyntheticCencMp4(
        key16: testKey,
        plainSamples: samples,
        ivs: ivs,
        schemeType: 'cbcs',
      );

      expect(
        () => Mp4CencDecryptor.decryptFullBytes(fixture.encrypted, testKey),
        throwsFormatException,
      );
    });
  });

  group('LocalMediaProxyServerImpl mp4Cenc Range 206 流式代理测试', () {
    late Directory tempDir;
    late LocalMediaProxyServerImpl proxy;
    late HttpServer upstream;
    late Uint8List upstreamPayload;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ysp_cenc_proxy_test_');
      proxy = LocalMediaProxyServerImpl(rootDir: tempDir);
      await proxy.start();

      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((req) async {
        final total = upstreamPayload.length;
        final range = req.headers.value(HttpHeaders.rangeHeader);
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        if (range != null && range.startsWith('bytes=')) {
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = parts[1].isEmpty
              ? total - 1
              : int.parse(parts[1]).clamp(start, total - 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/$total',
          );
          req.response.headers.set(
            HttpHeaders.contentLengthHeader,
            '${end - start + 1}',
          );
          if (req.method != 'HEAD') {
            req.response.add(
              Uint8List.sublistView(upstreamPayload, start, end + 1),
            );
          }
        } else {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(HttpHeaders.contentLengthHeader, '$total');
          if (req.method != 'HEAD') {
            req.response.add(upstreamPayload);
          }
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await upstream.close(force: true);
      await proxy.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<({int status, HttpHeaders headers, Uint8List body})> httpGet(
      String url, {
      String method = 'GET',
      String? range,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.openUrl(method, Uri.parse(url));
        if (range != null) {
          req.headers.set(HttpHeaders.rangeHeader, range);
        }
        final resp = await req.close();
        final builder = BytesBuilder(copy: false);
        await for (final chunk in resp) {
          builder.add(chunk);
        }
        return (
          status: resp.statusCode,
          headers: resp.headers,
          body: builder.takeBytes(),
        );
      } finally {
        client.close(force: true);
      }
    }

    test('支持 HEAD、全量 GET 与任意跨区 Range 206 流式解密（含大文件超出首段探测缓存）', () async {
      // 构造超过 512KB 的加密样本，确保同时覆盖“首段缓存命中”与“上游流式 Range 实时解密”两条路径
      final largeSamples = [
        Uint8List.fromList(List<int>.generate(220 * 1024, (i) => (i * 11) & 0xFF)),
        Uint8List.fromList(List<int>.generate(350 * 1024, (i) => (i * 17 + 7) & 0xFF)),
        Uint8List.fromList(List<int>.generate(180 * 1024, (i) => (i * 23 + 3) & 0xFF)),
      ];
      final ivs = [
        Uint8List.fromList([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08]),
        Uint8List.fromList([0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18]),
        Uint8List.fromList([0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28]),
      ];

      final fixture = _buildSyntheticCencMp4(
        key16: testKey,
        plainSamples: largeSamples,
        ivs: ivs,
      );
      upstreamPayload = fixture.encrypted;

      final proxiedUrl = proxy.buildReverseProxyUrl(
        'http://127.0.0.1:${upstream.port}/video.mp4',
        decrypt: MediaDecryptSpec(
          algorithm: MediaDecryptAlgorithm.mp4Cenc,
          key: testKeyB64,
        ),
      );
      // 重复调用 buildReverseProxyUrl 不会二次套壳
      expect(proxy.buildReverseProxyUrl(proxiedUrl), equals(proxiedUrl));

      // 1. HEAD 探测
      final head = await httpGet(proxiedUrl, method: 'HEAD');
      expect(head.status, equals(HttpStatus.ok));
      expect(
        head.headers.value(HttpHeaders.contentLengthHeader),
        equals('${fixture.expectedPlain.length}'),
      );
      expect(head.headers.value(HttpHeaders.acceptRangesHeader), equals('bytes'));
      expect(head.body, isEmpty);

      // 2. 命中首段缓存的小 Range（如播放器探测 moov）
      final rHead = await httpGet(proxiedUrl, range: 'bytes=0-4095');
      expect(rHead.status, equals(HttpStatus.partialContent));
      expect(
        rHead.body,
        equals(Uint8List.sublistView(fixture.expectedPlain, 0, 4096)),
      );

      // 3. 跨越 512KB 首段缓存边界的未对齐 Range（同时触发内存首段 + 上游流式解密拼接）
      const crossStart = 500 * 1024 + 13;
      const crossEnd = 540 * 1024 + 29;
      final rCross = await httpGet(
        proxiedUrl,
        range: 'bytes=$crossStart-$crossEnd',
      );
      expect(rCross.status, equals(HttpStatus.partialContent));
      expect(
        rCross.headers.value(HttpHeaders.contentRangeHeader),
        equals('bytes $crossStart-$crossEnd/${fixture.expectedPlain.length}'),
      );
      expect(
        rCross.body,
        equals(
          Uint8List.sublistView(
            fixture.expectedPlain,
            crossStart,
            crossEnd + 1,
          ),
        ),
      );

      // 4. 纯远端尾部 Range（完全超过 512KB 缓存）
      final tailStart = fixture.expectedPlain.length - 65537;
      final tailEnd = fixture.expectedPlain.length - 1;
      final rTail = await httpGet(
        proxiedUrl,
        range: 'bytes=$tailStart-$tailEnd',
      );
      expect(rTail.status, equals(HttpStatus.partialContent));
      expect(
        rTail.body,
        equals(
          Uint8List.sublistView(fixture.expectedPlain, tailStart, tailEnd + 1),
        ),
      );

      // 5. 全量 GET 完整匹配
      final full = await httpGet(proxiedUrl);
      expect(full.status, equals(HttpStatus.ok));
      expect(full.body, equals(fixture.expectedPlain));
    });

    test('支持 moov 位于文件尾部的流式 Range 解密', () async {
      final largeSamples = [
        Uint8List.fromList(List<int>.generate(600 * 1024, (i) => (i * 5 + 1) & 0xFF)),
      ];
      final ivs = [
        Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF, 0x01, 0x02]),
      ];
      final fixture = _buildSyntheticCencMp4(
        key16: testKey,
        plainSamples: largeSamples,
        ivs: ivs,
        moovAtTail: true,
      );
      upstreamPayload = fixture.encrypted;

      final proxiedUrl = proxy.buildReverseProxyUrl(
        'http://127.0.0.1:${upstream.port}/tail_moov.mp4',
        decrypt: MediaDecryptSpec(
          algorithm: MediaDecryptAlgorithm.mp4Cenc,
          key: testKeyHex,
        ),
      );

      final full = await httpGet(proxiedUrl);
      expect(full.status, equals(HttpStatus.ok));
      expect(full.body, equals(fixture.expectedPlain));
    });
  });
}

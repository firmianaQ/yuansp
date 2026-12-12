import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';
import 'package:ysp_protocol/ysp_protocol.dart';
import 'package:ysp_proxy/ysp_proxy.dart';

void main() {
  group('MediaDecryptor 加解密测试', () {
    test('支持循环 XOR 全量解密与前 N 字节局部解密', () {
      final plain = Uint8List.fromList(utf8.encode('Hello_YuanSP_Video_Payload_2026'));
      const fullSpec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.xor,
        key: 'my-secret',
        headerMagicCheck: false,
      );
      final encrypted = MediaDecryptor.encryptBytes(plain, fullSpec);
      expect(encrypted, isNot(equals(plain)));
      expect(MediaDecryptor.decryptBytes(encrypted, fullSpec), equals(plain));

      // 仅加密/解密前 10 字节，后续字节保持原样
      const partialSpec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.xor,
        key: 'k12',
        byteLength: 10,
        headerMagicCheck: false,
      );
      final partialEncrypted = MediaDecryptor.encryptBytes(plain, partialSpec);
      expect(partialEncrypted.sublist(10), equals(plain.sublist(10)));
      expect(
        MediaDecryptor.decryptBytes(partialEncrypted, partialSpec),
        equals(plain),
      );
    });

    test('支持 AES-CBC PKCS7 与 UTF-8 / Base64 / Hex 密钥及前 N 字节解密', () {
      final plain = Uint8List.fromList(
        utf8.encode('0123456789ABCDEF_YSP_AES_CBC_TEST_PAYLOAD'),
      );
      const utf8KeySpec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.aesCbc,
        key: '1234567890abcdef',
        iv: 'abcdef1234567890',
        headerMagicCheck: false,
      );
      final cipher1 = MediaDecryptor.encryptBytes(plain, utf8KeySpec);
      expect(MediaDecryptor.decryptBytes(cipher1, utf8KeySpec), equals(plain));

      // 验证 Base64 密钥与 Hex IV 也能解出相同密文
      final b64Key = base64Encode(utf8.encode('1234567890abcdef'));
      final hexIv = utf8
          .encode('abcdef1234567890')
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      final altKeySpec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.aesCbc,
        key: b64Key,
        iv: hexIv,
        headerMagicCheck: false,
      );
      expect(MediaDecryptor.decryptBytes(cipher1, altKeySpec), equals(plain));

      // 验证前 16 字节局部 AES-CBC 解密
      const partialSpec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.aesCbc,
        key: '1234567890abcdef',
        iv: 'abcdef1234567890',
        byteLength: 16,
        headerMagicCheck: false,
      );
      final partialCipher = MediaDecryptor.encryptBytes(plain, partialSpec);
      expect(partialCipher.sublist(16), equals(plain.sublist(16)));
      expect(
        MediaDecryptor.decryptBytes(partialCipher, partialSpec),
        equals(plain),
      );
    });

    test('支持 AES-ECB PKCS7 全量与局部解密', () {
      final plain = Uint8List.fromList(
        utf8.encode('AES_ECB_BLOCK_CONTENT_FOR_UNIT_TEST'),
      );
      const spec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.aesEcb,
        key: '0123456789abcdef0123456789abcdef',
        headerMagicCheck: false,
      );
      final cipher = MediaDecryptor.encryptBytes(plain, spec);
      expect(MediaDecryptor.decryptBytes(cipher, spec), equals(plain));
    });

    test('支持全量 AES-128-CBC 无填充（NoPadding）及非对齐加密图片解密', () {
      // 模拟伪 JPEG 明文载荷（头 FF D8 FF，尾 FF D9，长度非 16 的倍数也需可解）
      final jpegPlain = Uint8List.fromList([
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        ...List<int>.generate(41, (i) => (i * 7 + 3) & 0xFF),
        0xFF,
        0xD9,
      ]);
      const key = 'f5d965df75336270';
      const iv = '97b60394abc2fbe1';

      // 手动使用 AES-128-CBC 无填充（末尾补零对齐）生成密文并截取原长
      final cipherEngine = CBCBlockCipher(AESEngine())
        ..init(
          true,
          ParametersWithIV<KeyParameter>(
            KeyParameter(Uint8List.fromList(utf8.encode(key))),
            Uint8List.fromList(utf8.encode(iv)),
          ),
        );
      final alignedLen = (jpegPlain.length + 15) & ~15;
      final alignedIn = Uint8List(alignedLen)
        ..setRange(0, jpegPlain.length, jpegPlain);
      final cipherAligned = Uint8List(alignedLen);
      for (var off = 0; off < alignedLen; off += 16) {
        cipherEngine.processBlock(alignedIn, off, cipherAligned, off);
      }

      // 16 字节对齐的加密 JPEG 解密验证
      final alignedPlain = Uint8List.fromList([
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        ...List<int>.generate(26, (i) => (i + 10) & 0xFF),
        0xFF,
        0xD9,
      ]);
      final alignedCipher = Uint8List(alignedPlain.length);
      final cipherEngine2 = CBCBlockCipher(AESEngine())
        ..init(
          true,
          ParametersWithIV<KeyParameter>(
            KeyParameter(Uint8List.fromList(utf8.encode(key))),
            Uint8List.fromList(utf8.encode(iv)),
          ),
        );
      for (var off = 0; off < alignedPlain.length; off += 16) {
        cipherEngine2.processBlock(alignedPlain, off, alignedCipher, off);
      }

      const spec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.aesCbc,
        key: key,
        iv: iv,
        headerMagicCheck: true,
      );
      expect(
        MediaDecryptor.decryptBytes(alignedCipher, spec),
        equals(alignedPlain),
      );

      // 非 16 字节对齐（仅作末尾补零后直接截断尾部再加密后的完整块对齐）也应保持首部明文魔数
      final cipherSlice = Uint8List.sublistView(cipherAligned, 0, jpegPlain.length);
      final decodedUnaligned = MediaDecryptor.decryptBytes(cipherSlice, spec);
      expect(decodedUnaligned.sublist(0, 4), equals([0xFF, 0xD8, 0xFF, 0xE0]));
      expect(decodedUnaligned.length, equals(jpegPlain.length));
    });

    test('开启 headerMagicCheck 时自动跳过已是明文的图片（PNG/JPEG/GIF/WEBP）', () {
      final png = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4,
      ]);
      final jpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 5, 6, 7]);
      final gif = Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1]);
      final webp = Uint8List.fromList([
        0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
      ]);
      const spec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.xor,
        key: 'should-not-corrupt',
        headerMagicCheck: true,
      );

      expect(MediaDecryptor.decryptBytes(png, spec), equals(png));
      expect(MediaDecryptor.decryptBytes(jpg, spec), equals(jpg));
      expect(MediaDecryptor.decryptBytes(gif, spec), equals(gif));
      expect(MediaDecryptor.decryptBytes(webp, spec), equals(webp));
    });
  });

  group('LocalMediaProxyServerImpl 集成测试', () {
    late Directory tempRoot;
    late LocalMediaProxyServerImpl proxy;
    late HttpServer mockUpstream;
    late Dio client;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('ysp_proxy_test_');
      proxy = LocalMediaProxyServerImpl(
        rootDir: tempRoot,
        tempFileMaxAge: const Duration(milliseconds: 50),
      );
      client = Dio(
        BaseOptions(
          validateStatus: (_) => true,
          responseType: ResponseType.bytes,
        ),
      );
      mockUpstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      await proxy.start();
    });

    tearDown(() async {
      client.close(force: true);
      await mockUpstream.close(force: true);
      await proxy.dispose();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('端口冲突时自动回退可用端口', () async {
      final conflictRoot =
          await Directory.systemTemp.createTemp('ysp_proxy_conflict_');
      final proxy2 = LocalMediaProxyServerImpl(rootDir: conflictRoot);
      try {
        await proxy2.start(preferredPort: proxy.port);
        expect(proxy2.isRunning, isTrue);
        expect(proxy2.port, greaterThan(0));
        expect(proxy2.port, isNot(equals(proxy.port)));
      } finally {
        await proxy2.dispose();
        if (await conflictRoot.exists()) {
          await conflictRoot.delete(recursive: true);
        }
      }
    });

    test('静态文件支持 200 / 206 Range / HEAD / 404 / 准确 MIME / 防目录穿越', () async {
      final sampleData = Uint8List.fromList(List.generate(100, (i) => i));
      final mp4Url = await proxy.registerLocalFile('media/sample.mp4', sampleData);
      await proxy.registerLocalFile(
        'sub/index.m3u8',
        Uint8List.fromList(utf8.encode('#EXTM3U\n')),
      );
      await proxy.registerLocalFile('sub/poster.webp', Uint8List.fromList([1, 2]));
      await proxy.registerLocalFile('sub/subtitles.vtt', Uint8List.fromList([1]));

      // 200 全量下载 + MIME 校验
      final res200 = await client.get<List<int>>(mp4Url);
      expect(res200.statusCode, equals(200));
      expect(res200.data, equals(sampleData));
      expect(res200.headers.value('content-type'), contains('video/mp4'));
      expect(res200.headers.value('accept-ranges'), equals('bytes'));

      final m3u8Res = await client.get<List<int>>(
        proxy.buildLocalFileUrl('sub/index.m3u8'),
      );
      expect(
        m3u8Res.headers.value('content-type'),
        contains('application/vnd.apple.mpegurl'),
      );
      final webpRes = await client.get<List<int>>(
        proxy.buildLocalFileUrl('sub/poster.webp'),
      );
      expect(webpRes.headers.value('content-type'), contains('image/webp'));
      final vttRes = await client.get<List<int>>(
        proxy.buildLocalFileUrl('sub/subtitles.vtt'),
      );
      expect(vttRes.headers.value('content-type'), contains('text/vtt'));

      // 206 Range 断点读取（start-end、open-end、suffix）
      final res206 = await client.get<List<int>>(
        mp4Url,
        options: Options(headers: {'Range': 'bytes=10-29'}),
      );
      expect(res206.statusCode, equals(206));
      expect(res206.headers.value('content-range'), equals('bytes 10-29/100'));
      expect(res206.data, equals(sampleData.sublist(10, 30)));

      final resSuffix = await client.get<List<int>>(
        mp4Url,
        options: Options(headers: {'Range': 'bytes=-5'}),
      );
      expect(resSuffix.statusCode, equals(206));
      expect(resSuffix.headers.value('content-range'), equals('bytes 95-99/100'));
      expect(resSuffix.data, equals(sampleData.sublist(95)));

      // 越界 Range 返回 416
      final res416 = await client.get<List<int>>(
        mp4Url,
        options: Options(headers: {'Range': 'bytes=500-600'}),
      );
      expect(res416.statusCode, equals(416));

      // HEAD 请求不返回 Body
      final headRes = await client.head<List<int>>(mp4Url);
      expect(headRes.statusCode, equals(200));
      expect(headRes.headers.value('content-length'), equals('100'));
      expect(headRes.data, isEmpty);

      // 404 检查：服务端口保持不变且不抛出异常
      final portBefore = proxy.port;
      final res404 = await client.get<List<int>>(
        '${proxy.baseUrl}/files/not-exist.mp4',
      );
      expect(res404.statusCode, equals(404));
      expect(proxy.port, equals(portBefore));
      expect(proxy.isRunning, isTrue);

      // 目录穿越拦截
      final outsideFile = File('${Directory.systemTemp.path}/ysp_secret_test.txt');
      await outsideFile.writeAsString('TOP_SECRET');
      try {
        final rawClient = HttpClient();
        final req = await rawClient.getUrl(
          Uri.parse('${proxy.baseUrl}/files/%2e%2e/ysp_secret_test.txt'),
        );
        final resp = await req.close();
        expect(resp.statusCode, anyOf(equals(403), equals(404)));
        rawClient.close(force: true);

        expect(
          () => proxy.registerLocalFile('../../escape.txt', sampleData),
          throwsArgumentError,
        );
      } finally {
        if (await outsideFile.exists()) {
          await outsideFile.delete();
        }
      }
    });

    test('动态反向代理自动注入 Header、透传 Range、改写 M3U8 并自动解密分片', () async {
      const xorSpec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.xor,
        key: 'seg-key-88',
        headerMagicCheck: false,
      );
      final ts0Plain = Uint8List.fromList(utf8.encode('TS_SEGMENT_ZERO_BYTES'));
      final ts1Plain = Uint8List.fromList(utf8.encode('TS_SEGMENT_ONE_BYTES'));
      final ts0Encrypted = MediaDecryptor.encryptBytes(ts0Plain, xorSpec);
      final ts1Encrypted = MediaDecryptor.encryptBytes(ts1Plain, xorSpec);
      final keyBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
      final mp4Data = Uint8List.fromList(List.generate(64, (i) => i + 10));

      final capturedHeaders = <String, Map<String, String>>{};
      mockUpstream.listen((req) async {
        final reqHeaders = <String, String>{};
        req.headers.forEach((name, values) {
          reqHeaders[name.toLowerCase()] = values.join(',');
        });
        capturedHeaders[req.uri.path] = reqHeaders;

        // 强制校验上游鉴权请求头
        if (reqHeaders['x-auth'] != 'secret-token' ||
            reqHeaders['referer'] != 'https://origin.example/') {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }

        if (req.uri.path == '/live/index.m3u8') {
          const m3u8 = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:10
#EXT-X-KEY:METHOD=AES-128,URI="enc.key"
#EXTINF:10.0,
seg0.ts
#EXTINF:10.0,
../other/seg1.ts
#EXT-X-ENDLIST
''';
          req.response.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
            charset: 'utf-8',
          );
          req.response.write(m3u8);
          await req.response.close();
          return;
        }

        if (req.uri.path == '/live/enc.key') {
          req.response.add(keyBytes);
          await req.response.close();
          return;
        }
        if (req.uri.path == '/live/seg0.ts') {
          req.response.add(ts0Encrypted);
          await req.response.close();
          return;
        }
        if (req.uri.path == '/other/seg1.ts') {
          req.response.add(ts1Encrypted);
          await req.response.close();
          return;
        }
        if (req.uri.path == '/video.mp4') {
          final range = reqHeaders['range'];
          if (range == 'bytes=5-14') {
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set('content-range', 'bytes 5-14/64');
            req.response.add(mp4Data.sublist(5, 15));
          } else {
            req.response.add(mp4Data);
          }
          await req.response.close();
          return;
        }

        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final upstreamBase = 'http://127.0.0.1:${mockUpstream.port}';
      final proxyM3u8Url = proxy.buildReverseProxyUrl(
        '$upstreamBase/live/index.m3u8',
        headers: const {
          'X-Auth': 'secret-token',
          'Referer': 'https://origin.example/',
        },
        decrypt: xorSpec,
      );

      // 确认敏感头未裸露在代理 URL 上
      expect(proxyM3u8Url, contains('/proxy?token='));
      expect(proxyM3u8Url, isNot(contains('secret-token')));
      expect(proxyM3u8Url, isNot(contains('origin.example')));

      // 拉取并验证 M3U8 已被重写为本地代理 URL
      final m3u8Res = await client.get<List<int>>(proxyM3u8Url);
      expect(m3u8Res.statusCode, equals(200));
      final rewrittenText = utf8.decode(m3u8Res.data!);
      final lines = const LineSplitter()
          .convert(rewrittenText)
          .where((l) => l.trim().isNotEmpty)
          .toList();

      final keyLine = lines.firstWhere((l) => l.startsWith('#EXT-X-KEY'));
      final keyProxyUrl = RegExp(r'URI="([^"]+)"').firstMatch(keyLine)!.group(1)!;
      expect(keyProxyUrl, startsWith('${proxy.baseUrl}/proxy?token='));

      final segProxyUrls = lines.where((l) => !l.startsWith('#')).toList();
      expect(segProxyUrls, hasLength(2));
      expect(segProxyUrls[0], startsWith('${proxy.baseUrl}/proxy?token='));
      expect(segProxyUrls[1], startsWith('${proxy.baseUrl}/proxy?token='));

      // 经代理拉取密钥与分片，验证分片已被 XOR 自动解密且请求头自动注入
      final keyRes = await client.get<List<int>>(keyProxyUrl);
      expect(keyRes.statusCode, equals(200));
      expect(keyRes.data, equals(keyBytes));

      final seg0Res = await client.get<List<int>>(segProxyUrls[0]);
      expect(seg0Res.statusCode, equals(200));
      expect(seg0Res.data, equals(ts0Plain));

      final seg1Res = await client.get<List<int>>(segProxyUrls[1]);
      expect(seg1Res.statusCode, equals(200));
      expect(seg1Res.data, equals(ts1Plain));

      // 验证动态反代透传 Range
      final proxyMp4Url = proxy.buildReverseProxyUrl(
        '$upstreamBase/video.mp4',
        headers: const {
          'X-Auth': 'secret-token',
          'Referer': 'https://origin.example/',
        },
      );
      final mp4RangeRes = await client.get<List<int>>(
        proxyMp4Url,
        options: Options(headers: {'Range': 'bytes=5-14'}),
      );
      expect(mp4RangeRes.statusCode, equals(206));
      expect(mp4RangeRes.data, equals(mp4Data.sublist(5, 15)));
      expect(capturedHeaders['/video.mp4']?['x-auth'], equals('secret-token'));
    });

    test('cleanupTempFiles 清理过期临时文件且保留活跃状态', () async {
      await proxy.registerLocalFile(
        'temp/expired.tmp',
        Uint8List.fromList([1, 2, 3]),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await proxy.cleanupTempFiles();
      final checkFile = File('${tempRoot.path}/temp/expired.tmp');
      expect(await checkFile.exists(), isFalse);
    });

    test('registerLocalDirectory 支持离线 HLS 目录挂载、Range 请求与穿越防护', () async {
      final offlineDir = Directory('${tempRoot.path}/offline_hls')..createSync();
      final m3u8File = File('${offlineDir.path}/index.m3u8');
      await m3u8File.writeAsString(
        '#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:5.0,\nseg_00000.ts\n#EXT-X-ENDLIST\n',
      );
      final tsBytes = Uint8List.fromList(List<int>.generate(64, (i) => i));
      await File('${offlineDir.path}/seg_00000.ts').writeAsBytes(tsBytes);

      final mountBase = proxy.registerLocalDirectory(offlineDir);
      expect(mountBase, startsWith('${proxy.baseUrl}/mount/'));
      // 同一目录重复挂载复用相同前缀
      expect(proxy.registerLocalDirectory(offlineDir), equals(mountBase));

      final client = Dio(BaseOptions(validateStatus: (_) => true));
      final m3u8Res = await client.get<String>('$mountBase/index.m3u8');
      expect(m3u8Res.statusCode, equals(200));
      expect(m3u8Res.data, contains('seg_00000.ts'));
      expect(
        m3u8Res.headers.value(HttpHeaders.contentTypeHeader),
        contains('mpegurl'),
      );

      final segRange = await client.get<List<int>>(
        '$mountBase/seg_00000.ts',
        options: Options(
          headers: {'Range': 'bytes=10-19'},
          responseType: ResponseType.bytes,
        ),
      );
      expect(segRange.statusCode, equals(206));
      expect(segRange.data, equals(tsBytes.sublist(10, 20)));

      // 验证越界目录穿越被拒绝（不会泄露挂载目录之外的真实文件）
      final outsideSecret = File('${tempRoot.path}/outside_secret.txt');
      await outsideSecret.writeAsString('SECRET');
      final escapeRes = await client.get<String>(
        '$mountBase/%2e%2e/outside_secret.txt',
      );
      expect(escapeRes.statusCode, anyOf(equals(403), equals(404)));
      expect(escapeRes.data, isNot(contains('SECRET')));

      // 验证路径段中包含 .. 字样时返回 403
      final dotDotRes = await client.get<String>(
        '$mountBase/..secret/outside_secret.txt',
      );
      expect(dotDotRes.statusCode, equals(403));

      // 验证不存在的挂载令牌返回 404
      final missingRes = await client.get<String>(
        '${proxy.baseUrl}/mount/nonexistent/index.m3u8',
      );
      expect(missingRes.statusCode, equals(404));
    });

    test('支持局域网 0.0.0.0 监听切换、最佳局域网 IP 筛选、Host 头感知 M3U8 重写与本地文件局域网映射', () async {
      // 1. 最佳局域网 IPv4 选择：避开 Clash/WSL/Hyper-V 虚拟网卡，优先同网段与物理网卡
      final pickedDefault = LocalMediaProxyServerImpl.selectBestLanIpv4(const [
        (interfaceName: 'vEthernet (WSL)', address: '172.25.16.1'),
        (interfaceName: 'Clash Meta', address: '198.18.0.1'),
        (interfaceName: 'Tailscale', address: '100.88.1.2'),
        (interfaceName: 'Wi-Fi', address: '192.168.31.108'),
        (interfaceName: 'VMware Network Adapter', address: '192.168.152.1'),
      ]);
      expect(pickedDefault, equals('192.168.31.108'));

      // 传入 DLNA 电视 IP（peerHost）时优先匹配同 /24 子网
      final pickedPeer = LocalMediaProxyServerImpl.selectBestLanIpv4(
        const [
          (interfaceName: 'Wi-Fi', address: '192.168.31.108'),
          (interfaceName: 'Ethernet', address: '10.0.2.55'),
        ],
        peerHost: '10.0.2.99',
      );
      expect(pickedPeer, equals('10.0.2.55'));

      // 2. 动态切换局域网监听，保留已签发代理令牌，并按请求 Host 头重写 M3U8 切片地址
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((req) async {
        if (req.uri.path == '/live.m3u8') {
          req.response.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
            charset: 'utf-8',
          );
          req.response.write(
            '#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:4.0,\nseg0.ts\n#EXT-X-ENDLIST\n',
          );
        } else {
          req.response.add([1, 2, 3, 4]);
        }
        await req.response.close();
      });

      final upstreamM3u8 = 'http://127.0.0.1:${upstream.port}/live.m3u8';
      final localProxyUrl = proxy.buildReverseProxyUrl(upstreamM3u8);
      expect(proxy.lanAccessible, isFalse);

      await proxy.setLanAccessible(true);
      expect(proxy.isRunning, isTrue);
      expect(proxy.lanAccessible, isTrue);

      // 使用自定义 Host 请求头模拟局域网其他设备请求 M3U8，验证分片自动重写为局域网 Host
      final rawClient = HttpClient();
      addTearDown(() => rawClient.close(force: true));
      final fakeLanHost = '192.168.31.108:${proxy.port}';
      final req = await rawClient.getUrl(Uri.parse(localProxyUrl));
      req.headers.set(HttpHeaders.hostHeader, fakeLanHost);
      final resp = await req.close();
      final body = await utf8.decodeStream(resp);
      expect(resp.statusCode, equals(200));
      expect(body, contains('http://$fakeLanHost/proxy?token='));
      expect(body, isNot(contains('127.0.0.1')));

      // 普通远程地址原样返回，本地回环代理地址与本地文件可转为局域网地址（若宿主机存在非回环 IPv4）
      const publicUrl = 'https://example.com/movie.mp4';
      expect(await proxy.toLanUrl(publicUrl), equals(publicUrl));

      final lanBase = await proxy.resolveLanBaseUrl();
      if (lanBase != null) {
        final lanProxyUrl = await proxy.toLanUrl(localProxyUrl);
        expect(lanProxyUrl, startsWith('$lanBase/proxy?token='));

        final localMp4 = File('${tempRoot.path}/lan_clip.mp4');
        await localMp4.writeAsBytes([0, 1, 2, 3, 4, 5]);
        final lanLocalUrl = await proxy.toLanUrl(localMp4.path);
        expect(lanLocalUrl, startsWith('$lanBase/mount/'));
        expect(lanLocalUrl, endsWith('/lan_clip.mp4'));
      }

      // 3. 验证扩展回退处理器可接管自定义 Web 控制台与 API 路由且不影响 /proxy
      proxy.setFallbackHandler((request) async {
        if (request.uri.path == '/api/ping') {
          request.response.statusCode = HttpStatus.ok;
          request.response.write('pong');
          await request.response.close();
          return true;
        }
        return false;
      });
      final pingRes = await client.get<String>(
        '${proxy.baseUrl}/api/ping',
        options: Options(responseType: ResponseType.plain),
      );
      expect(pingRes.statusCode, equals(200));
      expect(pingRes.data, equals('pong'));
      proxy.setFallbackHandler(null);
    });
  });
}

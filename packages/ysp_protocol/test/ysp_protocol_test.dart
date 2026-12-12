import 'package:test/test.dart';
import 'package:ysp_protocol/ysp_protocol.dart';

void main() {
  group('SemVer 版本工具测试', () {
    test('能正确解析并比较标准与预发布版本号', () {
      expect(SemVer.hasUpdate(current: '1.0.0', candidate: '1.0.1'), isTrue);
      expect(SemVer.hasUpdate(current: '1.9.9', candidate: '2.0.0'), isTrue);
      expect(SemVer.hasUpdate(current: '2.0.0', candidate: 'v2.0.0'), isFalse);
      expect(SemVer.hasUpdate(current: '2.0.0-beta.1', candidate: '2.0.0'), isTrue);
      expect(SemVer.hasUpdate(current: '2.0.0', candidate: '2.0.0-rc.1'), isFalse);
    });
  });

  group('SourceManifest 与 RepositoryManifest 序列化与校验', () {
    test('往返序列化 SourceManifest 保持完整字段一致', () {
      const manifest = SourceManifest(
        id: 'demo.blender',
        name: 'Blender 开源影院',
        version: '2.1.0',
        author: 'yuansp',
        description: 'CC0 公开开源高清电影测试源',
        tags: ['开源', '4K'],
        engineType: SourceEngineType.catalog,
        capabilities: [
          SourceCapability.home,
          SourceCapability.search,
          SourceCapability.detail,
          SourceCapability.play,
        ],
        config: {
          'items': [
            {'id': 'bbb', 'title': 'Big Buck Bunny'},
          ],
        },
        updateUrl: 'https://raw.githubusercontent.com/example/repo/main/demos/blender.ysp.json',
      );

      final roundtrip = SourceManifest.fromJson(manifest.toJson());
      expect(roundtrip.id, equals('demo.blender'));
      expect(roundtrip.engineType, equals(SourceEngineType.catalog));
      expect(roundtrip.hasCapability(SourceCapability.detail), isTrue);
      expect(ManifestValidator.validateSource(roundtrip).isValid, isTrue);
    });

    test('缺失关键字段时 ManifestValidator 能检出准确错误', () {
      const broken = SourceManifest(
        id: 'invalid id with space',
        name: '',
        version: 'abc',
        engineType: SourceEngineType.cms,
      );
      final result = ManifestValidator.validateSource(broken);
      expect(result.isValid, isFalse);
      expect(result.errors.length, greaterThanOrEqualTo(4));
    });

    test('SHA-256 校验方法能识别篡改', () {
      const content = '{"id":"test.source"}';
      final digest = ManifestValidator.computeSha256Text(content);
      expect(
        ManifestValidator.verifySha256Text(
          content: content,
          expectedSha256: digest.toUpperCase(),
        ),
        isTrue,
      );
      expect(
        ManifestValidator.verifySha256Text(
          content: '$content ',
          expectedSha256: digest,
        ),
        isFalse,
      );
    });
  });

  group('媒体与内容模型容错解析测试', () {
    test('MediaItem 兼容字符串/对象封面及数字字符串混写', () {
      final item = MediaItem.fromJson({
        'videoId': 1024,
        'title': '测试影片',
        'cover': 'https://example.com/poster.jpg',
        'duration': '125',
        'likeCount': '88',
        'playUrl': {
          'url': 'https://example.com/stream.m3u8',
          'format': 'm3u8',
          'headers': {'Referer': 'https://example.com/'},
          'ttlSeconds': '3600',
        },
      }, fallbackSourceId: 'demo.src');

      expect(item.id, equals('1024'));
      expect(item.sourceId, equals('demo.src'));
      expect(item.durationSec, equals(125));
      expect(item.likeCount, equals(88));
      expect(item.cover?.url, equals('https://example.com/poster.jpg'));
      expect(item.playStream?.format, equals(StreamFormat.hls));
      expect(item.playStream?.ttlSeconds, equals(3600));
    });

    test('MediaDecryptSpec 支持 mp4Cenc 序列化与多别名解析', () {
      const spec = MediaDecryptSpec(
        algorithm: MediaDecryptAlgorithm.mp4Cenc,
        key: '00112233445566778899aabbccddeeff',
      );
      final roundtrip = MediaDecryptSpec.fromJson(spec.toJson());
      expect(roundtrip.algorithm, equals(MediaDecryptAlgorithm.mp4Cenc));
      expect(roundtrip.isEnabled, isTrue);
      expect(roundtrip.key, equals('00112233445566778899aabbccddeeff'));

      for (final alias in ['mp4Cenc', 'mp4-cenc', 'mp4_cenc', 'cenc']) {
        final parsed = MediaDecryptSpec.fromJson({
          'algorithm': alias,
          'key': '00112233445566778899aabbccddeeff',
        });
        expect(parsed.algorithm, equals(MediaDecryptAlgorithm.mp4Cenc));
      }
    });

    test('YspException 输出清晰中文错误信息', () {
      const err = YspException(
        YspErrorCode.checksumMismatch,
        '哈希不一致',
        sourceId: 'demo.cms',
      );
      expect(err.userMessage, contains('哈希校验失败'));
      expect(err.toString(), contains('[demo.cms]'));
    });
  });
}

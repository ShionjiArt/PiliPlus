import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/utils/cdn_node_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const _akamai = 'upos-hz-mirrorakam.akamaized.net';
const _jsdelivr =
    'https://cdn.jsdelivr.net/gh/Kanda-Akihito-Kun/ccb@main/data/cdn.json';
const _raw =
    'https://raw.githubusercontent.com/Kanda-Akihito-Kun/ccb/main/data/cdn.json';

/// 不联网的假适配器：按 URL 返回预设的响应，没有预设的当成连不上
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.responses);

  final Map<String, ResponseBody Function()> responses;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final build = responses[options.uri.toString()];
    if (build == null) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    return build();
  }

  @override
  void close({bool force = false}) {}
}

/// 一直发数据的响应体，像网络那样每块之间让出事件循环；记录读了多少块、有没有被取消
class _EndlessSource {
  static const chunkSize = 256 * 1024;
  static const chunksOverLimit = CdnNodeStore.maxListBytes ~/ chunkSize + 1;

  int chunks = 0;
  bool cancelled = false;

  Stream<Uint8List> stream() async* {
    try {
      while (true) {
        await Future<void>.delayed(Duration.zero);
        chunks++;
        yield Uint8List(chunkSize);
      }
    } finally {
      cancelled = true;
    }
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));
}

ResponseBody _json(Object value, {Map<String, List<String>>? headers}) =>
    ResponseBody.fromString(jsonEncode(value), 200, headers: headers);

Map<String, List<String>> _bundled() {
  final raw = File('assets/cdn_nodes.json').readAsStringSync();
  return (jsonDecode(raw) as Map<String, dynamic>).map(
    (key, value) => MapEntry(key, (value as List).cast<String>()),
  );
}

void main() {
  group('isValidNodeHost', () {
    test('accepts Bilibili video hosts', () {
      for (final host in [
        'cn-sh-ct-01-01.bilivideo.com',
        'upos-sz-mirrorcos.bilivideo.com',
        'd1--cn-gotcha04b.bilivideo.com',
        'xy123x45xy.mcdn.bilivideo.cn',
        'CN-SH-CT-01-01.BILIVIDEO.COM',
        _akamai,
      ]) {
        expect(CdnNodeStore.isValidNodeHost(host), isTrue, reason: host);
      }
    });

    test('rejects other sites and malformed hosts', () {
      for (final host in [
        '',
        'bilivideo.com',
        'evil-bilivideo.com',
        'cn-sh-ct-01-01.bilivideo.com.evil.com',
        'example.com',
        '1.2.3.4',
        'other.akamaized.net',
        'upos-hz-mirrorakam.akamaized.net.evil.com',
        'x$_akamai',
        'a_b.bilivideo.com',
        '-a.bilivideo.com',
        'a-.bilivideo.com',
        'a..bilivideo.com',
        '*.bilivideo.com',
        'user@cn-sh-ct-01-01.bilivideo.com',
        'cn-sh-ct-01-01.bilivideo.com:443',
        '[::1]',
        ' cn-sh-ct-01-01.bilivideo.com',
        'cn-sh-ct-01-01.bilivideo.com.',
        'https://cn-sh-ct-01-01.bilivideo.com',
        'cn-sh-ct-01-01.bilivideo.com/path',
        '${'a' * 64}.bilivideo.com',
      ]) {
        expect(CdnNodeStore.isValidNodeHost(host), isFalse, reason: host);
      }
    });
  });

  group('parseNodes', () {
    test('drops invalid entries, lowercases and de-duplicates', () {
      final nodes = CdnNodeStore.parseNodes({
        '上海': [
          'cn-sh-ct-01-01.bilivideo.com',
          'CN-SH-CT-01-01.bilivideo.com',
          ' cn-sh-ct-01-06.bilivideo.com ',
          'evil.example.com',
          42,
          null,
        ],
        '海外': [_akamai, 'cdn.akamaized.net'],
        '坏地区': ['evil.example.com'],
        '': ['cn-bj-cc-03-14.bilivideo.com'],
        '北京': 'cn-bj-cc-03-14.bilivideo.com',
        '很长很长很长很长很长很长很长很长很长很长很长': ['cn-bj-cc-03-14.bilivideo.com'],
      });
      expect(nodes, {
        '上海': ['cn-sh-ct-01-01.bilivideo.com', 'cn-sh-ct-01-06.bilivideo.com'],
        '海外': [_akamai],
      });
    });

    test('returns null when nothing is usable', () {
      expect(CdnNodeStore.parseNodes(null), isNull);
      expect(CdnNodeStore.parseNodes(['cn-sh-ct-01-01.bilivideo.com']), isNull);
      expect(CdnNodeStore.parseNodes({}), isNull);
      expect(
        CdnNodeStore.parseNodes({
          '上海': ['evil.example.com'],
        }),
        isNull,
      );
    });

    test('decodeNodeList rejects bad bytes', () {
      expect(CdnNodeStore.decodeNodeList([0xff, 0xfe]), isNull);
      expect(CdnNodeStore.decodeNodeList(utf8.encode('{not json')), isNull);
      expect(
        CdnNodeStore.decodeNodeList(
          List.filled(CdnNodeStore.maxListBytes + 1, 0x20),
        ),
        isNull,
      );
      expect(
        CdnNodeStore.decodeNodeList(
          utf8.encode('{"上海":["cn-sh-ct-01-01.bilivideo.com"]}'),
        ),
        {
          '上海': ['cn-sh-ct-01-01.bilivideo.com'],
        },
      );
    });
  });

  group('bundled node list', () {
    final bundled = _bundled();

    test('every host passes validation', () {
      final parsed = CdnNodeStore.parseNodes(bundled)!;
      expect(parsed, bundled);
      final hosts = bundled.values.expand((e) => e).toList();
      expect(hosts, hasLength(hosts.toSet().length));
    });

    test('every region has a known order and a readable name', () {
      for (final region in bundled.keys) {
        expect(CdnNodeStore.regionOrder, contains(region));
        final label = CdnNodeStore.regionLabel(region);
        expect(label, isNotEmpty);
        expect(['黑省', '内蒙', '外建'], isNot(contains(label)));
      }
      expect(CdnNodeStore.regionLabel('黑省'), '黑龙江');
      expect(CdnNodeStore.regionLabel('内蒙'), '内蒙古');
      expect(CdnNodeStore.regionLabel('外建'), '外建（第三方）');
      expect(CdnNodeStore.regionLabel('上海'), '上海');
      expect(CdnNodeStore.regionLabel('未知'), '未知');
    });

    test('node titles are unique within each region', () {
      for (final MapEntry(key: region, value: hosts) in bundled.entries) {
        final titles = hosts.map(CdnNodeStore.nodeTitleOf).toList();
        final seen = <String>{};
        final duplicates = [
          for (final title in titles)
            if (!seen.add(title)) title,
        ];
        expect(duplicates, isEmpty, reason: region);
      }
    });
  });

  test('nodeTitleOf', () {
    expect(
      CdnNodeStore.nodeTitleOf('cn-sh-ct-01-01.bilivideo.com'),
      '电信 01-01',
    );
    expect(
      CdnNodeStore.nodeTitleOf('cn-gddg-cm-01-02.bilivideo.com'),
      '东莞 移动 01-02',
    );
    expect(
      CdnNodeStore.nodeTitleOf('d1--cn-gotcha04b.bilivideo.com'),
      'd1--cn-gotcha04b',
    );
    expect(CdnNodeStore.nodeTitleOf(_akamai), 'akamai（Akamai海外）');
  });

  test('sourceLabel names the repo, author and license', () {
    expect(CdnNodeStore.sourceLabel, contains('ccb'));
    expect(CdnNodeStore.sourceLabel, contains('Kanda-Akihito-Kun'));
    expect(CdnNodeStore.sourceLabel, contains('MIT'));
  });

  group('fetchLatest', () {
    final valid = {
      '上海': ['cn-sh-ct-01-01.bilivideo.com', 'evil.example.com'],
    };

    test('uses only the ccb repo, without third-party proxies', () async {
      final adapter = _FakeAdapter({});
      final result = await CdnNodeStore.fetchLatest(adapter: adapter);
      expect(result.nodes, isNull);
      expect(result.error, '更新失败，请检查网络后重试');
      expect(adapter.requests.map((e) => e.uri.toString()), [_jsdelivr, _raw]);
      for (final request in adapter.requests) {
        expect(request.followRedirects, isFalse);
        expect(
          request.headers.keys.map((e) => e.toLowerCase()),
          isNot(contains('cookie')),
        );
      }
    });

    test('falls back to the next source and filters entries', () async {
      final adapter = _FakeAdapter({
        _jsdelivr: () => ResponseBody.fromString('oops', 500),
        _raw: () => _json(valid),
      });
      final result = await CdnNodeStore.fetchLatest(adapter: adapter);
      expect(result.error, isNull);
      expect(result.nodes, {
        '上海': ['cn-sh-ct-01-01.bilivideo.com'],
      });
    });

    test('does not follow redirects', () async {
      final adapter = _FakeAdapter({
        _jsdelivr: () => ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://evil.example.com/cdn.json'],
          },
        ),
      });
      final result = await CdnNodeStore.fetchLatest(adapter: adapter);
      expect(result.nodes, isNull);
      expect(adapter.requests.map((e) => e.uri.host), [
        'cdn.jsdelivr.net',
        'raw.githubusercontent.com',
      ]);
    });

    test(
      'rejects a declared size over the limit and stops the download',
      () async {
        final source = _EndlessSource();
        final adapter = _FakeAdapter({
          _jsdelivr: () => ResponseBody(
            source.stream(),
            200,
            headers: {
              Headers.contentLengthHeader: ['${CdnNodeStore.maxListBytes + 1}'],
            },
          ),
        });
        final result = await CdnNodeStore.fetchLatest(
          adapter: adapter,
          sources: [_jsdelivr],
        );
        expect(result.nodes, isNull);
        expect(result.error, contains('超过 1 MB'));
        await source.settle();
        expect(source.cancelled, isTrue);
        expect(source.chunks, lessThan(_EndlessSource.chunksOverLimit));
      },
    );

    test('stops the download once the body passes the limit', () async {
      final source = _EndlessSource();
      final adapter = _FakeAdapter({
        _jsdelivr: () => ResponseBody(source.stream(), 200),
      });
      final result = await CdnNodeStore.fetchLatest(
        adapter: adapter,
        sources: [_jsdelivr],
      );
      expect(result.nodes, isNull);
      expect(result.error, contains('超过 1 MB'));
      await source.settle();
      expect(source.cancelled, isTrue);
      // 超过上限后最多再多读几块（取消要经过一次事件循环）
      expect(source.chunks, lessThan(_EndlessSource.chunksOverLimit + 4));
    });

    test('reports bad content instead of a network error', () async {
      final adapter = _FakeAdapter({
        _jsdelivr: () => ResponseBody.fromString('<html>blocked</html>', 200),
      });
      final result = await CdnNodeStore.fetchLatest(adapter: adapter);
      expect(result.nodes, isNull);
      expect(result.error, contains('格式不对'));

      final poisoned = _FakeAdapter({
        _jsdelivr: () => _json({
          '上海': ['evil.example.com', 'x.akamaized.net'],
        }),
      });
      final poisonedResult = await CdnNodeStore.fetchLatest(adapter: poisoned);
      expect(poisonedResult.nodes, isNull);
      expect(poisonedResult.error, contains('格式不对'));
    });
  });
}

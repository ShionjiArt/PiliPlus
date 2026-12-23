import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/codec.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/url_info.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter_test/flutter_test.dart';

const _node = 'cn-sh-ct-01-01.bilivideo.com';

const _cosov =
    'https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/01/video.m4s'
    '?os=cosovbv&upsig=cosov-signature&uparams=e,os&mid=0';
const _ali =
    'https://upos-sz-mirrorali.bilivideo.com/upgcxcode/01/video.m4s'
    '?os=alibv&upsig=ali-signature';
const _akamai =
    'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/01/video.m4s'
    '?os=akam&upsig=akamai-signature&hdnts=exp%3D123~hmac%3Dabc&x=one%2btwo';
const _mcdnTf = 'https://example.mcdn.bilivideo.cn:4483/v1/resource/video.m4s';
const _mcdnIp = 'http://1.2.3.4:4483/v1/resource/video.m4s?x=1';
const _osMcdn =
    'https://upos-sz-mirrorcoso1.bilivideo.com/upgcxcode/01/video.m4s'
    '?os=mcdn&upsig=mcdn-signature';
const _bcache =
    'https://cn-gdfs-ct-01-01.bilivideo.com/upgcxcode/01/video.m4s'
    '?os=bcache&upsig=bcache-signature';
const _upos302 =
    'https://upos-sz-302ppio.bilivideo.com/upgcxcode/01/video.m4s?os=302';
const _szbdyd =
    'http://xy1x2x3x4xy.mcdn.szbdyd.com:4483/upgcxcode/01/video.m4s'
    '?xy_usource=upos-sz-mirrorcos.bilivideo.com&os=szbdyd';
const _unknown = 'https://example.com/video.m4s?x=1';

String _host(String url) => Uri.parse(url).host;

void main() {
  setUp(() {
    VideoUtils.cdnService = CDNService.backupUrl;
    VideoUtils.disableAudioCDN = false;
    VideoUtils.customCDNUrl = null;
  });

  group('custom node', () {
    test('replaces an ordinary mirror host and keeps the rest', () {
      VideoUtils.customCDNUrl = _node;
      final url = VideoUtils.getCdnUrl([_cosov, _akamai]);
      expect(url, Uri.parse(_cosov).replace(host: _node).toString());
      expect(VideoUtils.usesCustomCDN(url), isTrue);
      expect(VideoUtils.usesCustomCDN(_cosov), isFalse);
    });

    test('applies to audio unless audio does not follow the CDN', () {
      VideoUtils.customCDNUrl = _node;
      expect(_host(VideoUtils.getCdnUrl([_cosov], isAudio: true)), _node);

      VideoUtils.disableAudioCDN = true;
      expect(VideoUtils.getCdnUrl([_cosov, _akamai], isAudio: true), _cosov);
      expect(_host(VideoUtils.getCdnUrl([_cosov])), _node);
    });

    test('wins over the Akamai option', () {
      VideoUtils.cdnService = CDNService.akamai;
      VideoUtils.customCDNUrl = _node;
      expect(_host(VideoUtils.getCdnUrl([_akamai, _cosov])), _node);
      expect(_host(VideoUtils.getCdnUrl([_cosov, _akamai])), _node);
    });

    test('never moves an Akamai-signed URL to another host', () {
      VideoUtils.customCDNUrl = _node;
      // Only Akamai is on offer: keep its signed URL as it is.
      expect(VideoUtils.getCdnUrl([_akamai]), _akamai);
      expect(VideoUtils.getCdnUrl([_akamai, _mcdnTf]), _akamai);
      // Anything else that can take the node is preferred.
      expect(
        VideoUtils.getCdnUrl([_akamai, _osMcdn]),
        Uri.parse(_osMcdn).replace(host: _node).toString(),
      );
      expect(VideoUtils.usesCustomCDN(_akamai), isFalse);
    });

    test('equal to the Akamai domain acts as the Akamai option', () {
      VideoUtils.customCDNUrl = VideoUtils.akamaiHost;
      expect(VideoUtils.getCdnUrl([_cosov, _akamai]), _akamai);
      expect(VideoUtils.getCdnUrl([_cosov]), _cosov);
      expect(VideoUtils.activeCustomHost, isNull);
      expect(VideoUtils.usesCustomCDN(_akamai), isFalse);

      VideoUtils.customCDNUrl = 'UPOS-HZ-MirrorAkam.Akamaized.net.';
      expect(VideoUtils.getCdnUrl([_cosov, _akamai]), _akamai);

      // Audio that does not follow the CDN keeps its mirror.
      VideoUtils.disableAudioCDN = true;
      expect(VideoUtils.getCdnUrl([_cosov, _akamai], isAudio: true), _cosov);
    });

    test('leaves mcdn relay URLs alone', () {
      VideoUtils.customCDNUrl = _node;
      final expected = Uri(
        scheme: 'https',
        host: 'proxy-tf-all-ws.bilivideo.com',
        queryParameters: {'url': _mcdnTf},
      ).toString();
      expect(VideoUtils.getCdnUrl([_mcdnTf]), expected);
      expect(VideoUtils.usesCustomCDN(expected), isFalse);
      expect(
        VideoUtils.getCdnUrl([_mcdnIp]),
        Uri(
          scheme: 'https',
          host: 'proxy-tf-all-ws.bilivideo.com',
          queryParameters: {'url': _mcdnIp},
        ).toString(),
      );
      // An upgcxcode URL next to the relay takes the node.
      expect(_host(VideoUtils.getCdnUrl([_mcdnTf, _osMcdn])), _node);
    });

    test('is not used when applyCustomCDN is false', () {
      VideoUtils.customCDNUrl = _node;
      expect(VideoUtils.getCdnUrl([_cosov], applyCustomCDN: false), _cosov);
      VideoUtils.cdnService = CDNService.akamai;
      expect(
        VideoUtils.getCdnUrl([_cosov, _akamai], applyCustomCDN: false),
        _akamai,
      );
    });

    test('also applies with the base URL option', () {
      VideoUtils.cdnService = CDNService.baseUrl;
      VideoUtils.customCDNUrl = _node;
      expect(_host(VideoUtils.getCdnUrl([_mcdnTf, _cosov])), _node);
    });

    group('that cannot take any URL falls back to the built-in option', () {
      const ipUpgcxcode =
          'http://1.2.3.4:4483/upgcxcode/01/video.m4s?os=bcache&upsig=ip-sig';
      const mcdnNet =
          'https://xy1x2x3x4xy.mcdn.bilivideo.net:4483/upgcxcode/01/video.m4s'
          '?os=mcdn&upsig=mcdn-net-sig';
      const blocked =
          'https://data.bilivideo.com/upgcxcode/01/video.m4s?upsig=data-sig';

      test('Akamai and base URL keep the signed URL as it is', () {
        VideoUtils.customCDNUrl = _node;
        for (final service in [CDNService.akamai, CDNService.baseUrl]) {
          VideoUtils.cdnService = service;
          for (final url in [ipUpgcxcode, mcdnNet, blocked, _szbdyd]) {
            expect(VideoUtils.getCdnUrl([url]), url, reason: '$service $url');
          }
        }
      });

      test('every option gives the same URL as without a node', () {
        const urlSets = [
          [ipUpgcxcode],
          [mcdnNet],
          [blocked],
          [_szbdyd],
          [_mcdnTf, ipUpgcxcode],
          [ipUpgcxcode, _mcdnTf],
          [_unknown, mcdnNet],
          [_mcdnIp, _szbdyd],
        ];
        for (final service in CDNService.values) {
          for (final disableAudio in [false, true]) {
            for (final isAudio in [false, true]) {
              for (final urls in urlSets) {
                VideoUtils.cdnService = service;
                VideoUtils.disableAudioCDN = disableAudio;
                VideoUtils.customCDNUrl = _node;
                expect(
                  VideoUtils.getCdnUrl(urls, isAudio: isAudio),
                  _legacyGetCdnUrl(
                    urls,
                    service,
                    disableAudio,
                    isAudio: isAudio,
                  ),
                  reason: '$service audio=$isAudio disable=$disableAudio $urls',
                );
              }
            }
          }
        }
      });
    });
  });

  group('explicit customHost', () {
    const other = 'cn-bj-cm-01-01.bilivideo.com';

    test('wins over the stored node and over Akamai', () {
      VideoUtils.cdnService = CDNService.akamai;
      VideoUtils.customCDNUrl = _node;
      expect(
        _host(VideoUtils.getCdnUrl([_akamai, _cosov], customHost: other)),
        other,
      );
    });

    test('with backupUrl measures that node itself', () {
      VideoUtils.cdnService = CDNService.akamai;
      expect(
        VideoUtils.getCdnUrl(
          [_cosov, _akamai],
          customHost: other,
          defaultCDNService: CDNService.backupUrl,
        ),
        Uri.parse(_cosov).replace(host: other).toString(),
      );
    });

    test('the Akamai node is measured on its signed URL', () {
      expect(
        VideoUtils.getCdnUrl(
          [_cosov, _akamai],
          customHost: VideoUtils.akamaiHost,
          defaultCDNService: CDNService.backupUrl,
        ),
        _akamai,
      );
    });

    test('an invalid one is ignored instead of throwing', () {
      expect(
        VideoUtils.getCdnUrl([_cosov], customHost: 'a@b.bilivideo.com'),
        _cosov,
      );
    });
  });

  group('stored value is validated on read', () {
    for (final bad in [
      'a@b.bilivideo.com',
      '[::1]',
      'x[y].bilivideo.com',
      'example.com',
      '1.2.3.4',
      'cn-sh-ct-01-01.bilivideo.com:8080',
      ' ',
      '',
    ]) {
      test('"$bad" is ignored', () {
        VideoUtils.customCDNUrl = bad;
        expect(VideoUtils.getCdnUrl([_cosov, _akamai]), _cosov);
        expect(VideoUtils.activeCustomHost, isNull);
        expect(VideoUtils.usesCustomCDN(_cosov), isFalse);
      });
    }
  });

  group('normalizeCustomCDNHost', () {
    test('accepts plain hosts and pasted URLs', () {
      expect(VideoUtils.normalizeCustomCDNHost(' $_node '), _node);
      expect(
        VideoUtils.normalizeCustomCDNHost('CN-SH-CT-01-01.BiliVideo.com.'),
        _node,
      );
      expect(VideoUtils.normalizeCustomCDNHost('https://$_node/x?y#z'), _node);
      expect(VideoUtils.normalizeCustomCDNHost('http://$_node'), _node);
      expect(VideoUtils.normalizeCustomCDNHost('https://$_node:443/x'), _node);
      expect(VideoUtils.normalizeCustomCDNHost('$_node/upgcxcode/x'), _node);
      expect(
        VideoUtils.normalizeCustomCDNHost('cn-sh-ct-01-01.bilivideo.cn'),
        'cn-sh-ct-01-01.bilivideo.cn',
      );
      expect(
        VideoUtils.normalizeCustomCDNHost(VideoUtils.akamaiHost),
        VideoUtils.akamaiHost,
      );
    });

    const rejected = [
      null,
      '',
      '   ',
      'user@$_node',
      'https://user:pw@$_node/',
      '[::1]',
      'https://[::1]/x',
      '1.2.3.4',
      'https://1.2.3.4/x',
      '$_node:8080',
      'https://$_node:4483/x',
      'cn sh.bilivideo.com',
      '节点.bilivideo.com',
      'ｃｎ.bilivideo.com',
      '-bad.bilivideo.com',
      'bad-.bilivideo.com',
      'a..bilivideo.com',
      'a_b.bilivideo.com',
      'bilivideo',
      'example.com',
      'bilivideo.com.example.com',
      'evilbilivideo.com',
      'ftp://$_node/',
      'upos-hz-mirrorakam.akamaized.net.example.com',
      'other.akamaized.net',
    ];
    for (final value in rejected) {
      test('rejects ${value == null ? 'null' : '"$value"'}', () {
        expect(VideoUtils.normalizeCustomCDNHost(value), isNull);
        expect(VideoUtils.customCDNHostError(value), isNotNull);
      });
    }

    test('gives no error for a valid host', () {
      expect(VideoUtils.customCDNHostError(_node), isNull);
      expect(VideoUtils.customCDNHostError('https://$_node/x'), isNull);
    });

    test('turns smart dashes back into two hyphens', () {
      const gotcha = 'c0--cn-gotcha01.bilivideo.com';
      expect(
        VideoUtils.normalizeCustomCDNHost('c0\u2014cn-gotcha01.bilivideo.com'),
        gotcha,
      );
      expect(
        VideoUtils.normalizeCustomCDNHost('c0\u2013cn-gotcha01.bilivideo.com'),
        gotcha,
      );
    });

    test('definiteOnly keeps only errors that more typing cannot fix', () {
      // Still being typed: no error yet.
      for (final partial in [
        'c',
        'cn-sh-ct-01-01',
        'cn-sh-ct-01-01.bilivideo.co',
        'https:',
        'https://',
      ]) {
        expect(VideoUtils.customCDNHostError(partial), isNotNull);
        expect(
          VideoUtils.customCDNHostError(partial, definiteOnly: true),
          isNull,
          reason: partial,
        );
      }
      // Wrong whatever comes next.
      for (final bad in [
        'cn sh',
        '节点',
        'a@b',
        'x[',
        '$_node:8',
        'ftp://$_node',
      ]) {
        expect(
          VideoUtils.customCDNHostError(bad, definiteOnly: true),
          isNotNull,
          reason: bad,
        );
      }
    });
  });

  group('live CDN', () {
    const live = 'https://d1--cn-gotcha204.bilivideo.com';
    const path = '/live-bvc/123456/live_1_2_1500.flv';

    test('cleans up what was pasted', () {
      const cases = {
        // As before: a bare host gets https, anything else is kept.
        'd1--cn-gotcha204.bilivideo.com': live,
        live: live,
        'http://192.168.1.2:8080': 'http://192.168.1.2:8080',
        'nas:8080': 'https://nas:8080',
        'http://nas': 'http://nas',
        'http://[::1]:8080/live': 'http://[::1]:8080/live',
        'https://proxy.example.com/bili/': 'https://proxy.example.com/bili',
        'https://proxy.example.com/?url=https://x.bilivideo.com':
            'https://proxy.example.com/?url=https://x.bilivideo.com',
        // Spaces, line breaks, slashes and dashes around or in a pasted host.
        ' $live/ \n': live,
        'https://d1--cn-gotcha204\r\n.bilivideo.com': live,
        'd1\u2014cn-gotcha204.bilivideo.com': live,
        // Whole stream links.
        '$live$path?expires=1&sign=2': live,
        '$live:443$path': live,
        'http://d1--cn-gotcha204.bilivideo.com:8080$path?a=b':
            'http://d1--cn-gotcha204.bilivideo.com:8080',
        '$live/other/live.m3u8?expires=1': live,
        'https://proxy.example.com/bili$path?expires=1':
            'https://proxy.example.com/bili',
      };
      for (final MapEntry(key: input, value: url) in cases.entries) {
        expect(VideoUtils.normalizeLiveCdnUrl(input), url, reason: input);
        expect(VideoUtils.liveCdnUrlError(input), isNull, reason: input);
        // Stored values are read through the same function.
        expect(VideoUtils.normalizeLiveCdnUrl(url), url, reason: url);
      }
    });

    test('rejects what cannot work', () {
      for (final bad in [
        null,
        '',
        ' ',
        'https:',
        'https://',
        'bilivideo',
        'a..bilivideo.com',
        'a,bilivideo.com',
        'd1 cn.bilivideo.com',
        '节点.bilivideo.com',
        'd1。bilivideo.com',
        'ftp://d1.bilivideo.com',
        'rtmp://d1.bilivideo.com/live-bvc/',
        'https://live.bilibili.com/123456?a=b',
        'https://b23.tv/abc',
        'https://proxy.example.com/#a',
      ]) {
        expect(VideoUtils.normalizeLiveCdnUrl(bad), isNull, reason: '$bad');
        expect(VideoUtils.liveCdnUrlError(bad), isNotNull, reason: '$bad');
      }
    });

    test('typing a host shows no error until it is complete', () {
      const host = 'd1--cn-gotcha204.bilivideo.com';
      for (var i = 1; i <= host.length; i++) {
        for (final prefix in ['', 'https://']) {
          expect(
            VideoUtils.liveCdnUrlError(
              prefix + host.substring(0, i),
              definiteOnly: true,
            ),
            isNull,
          );
        }
      }
      expect(VideoUtils.liveCdnUrlError('d1 ', definiteOnly: true), isNull);
      expect(VideoUtils.liveCdnUrlError('d1 c', definiteOnly: true), isNotNull);
    });

    test('an invalid stored value is ignored', () {
      addTearDown(() => VideoUtils.liveCdnUrl = null);
      final item = CodecItem(
        currentQn: LiveQuality.values.first,
        acceptQn: [],
        baseUrl: '$path?',
        urlInfo: [UrlInfo(host: 'https://api.bilivideo.com', extra: 'sign=1')],
      );
      const original = 'https://api.bilivideo.com$path?sign=1';
      for (final (stored, url) in [
        (null, original),
        ('https://d1 cn.bilivideo.com', original),
        ('httpx y', original),
        (live, '$live$path?sign=1'),
        ('$live$path?expires=1', '$live$path?sign=1'),
      ]) {
        VideoUtils.liveCdnUrl = stored;
        expect(VideoUtils.getLiveCdnUrl(item), url, reason: '$stored');
      }

      VideoUtils.liveCdnUrl = null;
      expect(VideoUtils.liveCdnDesc(), '默认');
      VideoUtils.liveCdnUrl = 'https://d1 cn.bilivideo.com';
      expect(VideoUtils.liveCdnDesc(), contains('无效'));
      VideoUtils.liveCdnUrl = live;
      expect(VideoUtils.liveCdnDesc(), live);
    });
  });

  group('without a custom node nothing changes', () {
    const urlSets = [
      [_cosov],
      [_akamai],
      [_cosov, _akamai],
      [_akamai, _cosov],
      [_ali, _cosov],
      [_mcdnTf],
      [_mcdnTf, _cosov],
      [_mcdnTf, _cosov, _akamai],
      [_mcdnIp],
      [_mcdnIp, _osMcdn],
      [_osMcdn],
      [_osMcdn, _akamai],
      [_bcache],
      [_bcache, _akamai],
      [_upos302],
      [_upos302, _mcdnTf],
      [_szbdyd],
      [_unknown],
      [_unknown, _mcdnTf],
      [_mcdnTf, _bcache],
    ];

    test('URLs are the same as the pre-PR logic, except the PCDN port', () {
      var checked = 0;
      for (final service in CDNService.values) {
        for (final disableAudio in [false, true]) {
          for (final isAudio in [false, true]) {
            for (final urls in urlSets) {
              VideoUtils.cdnService = service;
              VideoUtils.disableAudioCDN = disableAudio;
              VideoUtils.customCDNUrl = null;
              final expected = _legacyGetCdnUrl(
                urls,
                service,
                disableAudio,
                isAudio: isAudio,
              );
              expect(
                VideoUtils.getCdnUrl(urls, isAudio: isAudio),
                expected,
                reason: '$service audio=$isAudio disable=$disableAudio $urls',
              );
              expect(
                VideoUtils.getCdnUrl(
                  urls,
                  isAudio: isAudio,
                  defaultCDNService: service,
                  applyCustomCDN: false,
                ),
                expected,
              );
              checked++;
            }
          }
        }
      }
      expect(checked, CDNService.values.length * 2 * 2 * urlSets.length);
    });
  });
}

final _mirrorRegex = RegExp(
  r'^https?://(?:upos-\w+-(?!302)\w+|(?:upos|proxy)-tf-[^/]+)\.(?:bilivideo|akamaized)\.(?:com|net)/upgcxcode',
);

final _mCdnTfRegex = RegExp(
  r'^https?://(?:(?:(?:\d{1,3}\.){3}\d{1,3}|[^/]+\.mcdn\.bilivideo\.(?:com|cn|net))(?:\:\d{1,5})?/v\d/resource)',
);

/// `VideoUtils.getCdnUrl` as it was on release before PR #74 (ca5780a8e).
String _legacyGetCdnUrl(
  Iterable<String> urls,
  CDNService defaultCDNService,
  bool disableAudioCDN, {
  bool isAudio = false,
}) {
  if (defaultCDNService == CDNService.baseUrl) {
    return urls.first;
  }

  if (defaultCDNService == CDNService.akamai && !(isAudio && disableAudioCDN)) {
    return urls.firstWhere(
      (url) => Uri.tryParse(url)?.host == CDNService.akamai.host,
      orElse: () => urls.first,
    );
  }

  String? mcdnTf;
  String? mcdnUpgcxcode;

  String last = '';
  for (final url in urls) {
    last = url;
    if (_mirrorRegex.hasMatch(url)) {
      final uri = Uri.parse(url);
      if (uri.queryParameters['os'] == 'mcdn') {
        mcdnUpgcxcode = url;
      } else {
        if (defaultCDNService == CDNService.backupUrl ||
            (isAudio && disableAudioCDN)) {
          return url;
        }
        return uri.replace(host: defaultCDNService.host).toString();
      }
    }

    if (_mCdnTfRegex.hasMatch(url)) {
      mcdnTf = url;
      continue;
    }

    if (url.contains('/upgcxcode/')) {
      mcdnUpgcxcode = url;
      continue;
    }

    if (url.contains('szbdyd.com')) {
      final uri = Uri.parse(url);
      final hostname =
          uri.queryParameters['xy_usource'] ?? defaultCDNService.host;
      return uri.replace(scheme: 'https', host: hostname, port: 443).toString();
    }
  }

  return mcdnUpgcxcode == null
      ? mcdnTf == null
            ? last
            : Uri(
                scheme: 'https',
                host: 'proxy-tf-all-ws.bilivideo.com',
                queryParameters: {'url': mcdnTf},
              ).toString()
      : Uri.parse(
              mcdnUpgcxcode,
            )
            // 旧逻辑只换域名、留着 PCDN 的端口，镜像站连不上，已修
            .replace(
              scheme: 'https',
              host: defaultCDNService.host ?? CDNService.ali.host,
              port: 443,
            )
            .toString();
}

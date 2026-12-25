import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/video/play/url.dart'
    show AudioItem, VideoItem, FormatItem;
import 'package:PiliPlus/models_new/live/live_room_play_info/codec.dart';
import 'package:PiliPlus/utils/cdn_node_store.dart';
import 'package:PiliPlus/utils/extension/iterable_ext.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;

(String userAgent, String? referer) playerHeaders(bool grpc) {
  if (grpc) return const (Constants.userAgentApp, null);
  return const (BrowserUa.pc, HttpString.baseUrl);
}

abstract final class VideoUtils {
  static CDNService cdnService = Pref.defaultCDNService;

  /// 用户选的自定义节点（存储里的原值）。读取时总会再校验一遍，不合法就当没设，
  /// 所以这里放进什么都不会让 [getCdnUrl] 抛异常。界面请用
  /// [applyCustomCDNSelection] 修改，不要直接写这个值或存储。
  static String? customCDNUrl = Pref.customCDNUrl;

  /// 用户填的直播 CDN（存储里的原值）。和 [customCDNUrl] 一样读取时再校验，
  /// 用 [normalizeLiveCdnUrl]。
  static String? liveCdnUrl = Pref.liveCdnUrl;
  static bool disableAudioCDN = Pref.disableAudioCDN;

  /// B 站自己的 Akamai 节点。它的地址带 Akamai 专用签名（hdnts），别家 CDN 签名的
  /// 地址换成这个域名会 403，所以它只能当内置的 Akamai 选项用（上游 #3380）。
  static const String akamaiHost = 'upos-hz-mirrorakam.akamaized.net';

  static bool isAkamaiHost(String host) => host.toLowerCase() == akamaiHost;

  /// 节点表里有十几个域名就是内置选项（ali、cos、Akamai 等）。是内置选项的域名时
  /// 返回那个选项，否则返回 null。[host] 要先用 [normalizeCustomCDNHost] 整理过。
  static CDNService? builtinServiceOf(String host) =>
      CDNService.values.firstWhereOrNull((e) => e.host == host);

  static const _proxyTf = 'proxy-tf-all-ws.bilivideo.com';

  static final _mirrorRegex = RegExp(
    r'^https?://(?:upos-\w+-(?!302)\w+|(?:upos|proxy)-tf-[^/]+)\.(?:bilivideo|akamaized)\.(?:com|net)/upgcxcode',
  );

  static final _mCdnTfRegex = RegExp(
    r'^https?://(?:(?:(?:\d{1,3}\.){3}\d{1,3}|[^/]+\.mcdn\.bilivideo\.(?:com|cn|net))(?:\:\d{1,5})?/v\d/resource)',
  );

  static const _mediaHostSuffixes = [
    '.bilivideo.com',
    '.bilivideo.cn',
    '.acgvideo.com',
    '.akamaized.net',
  ];

  // host 首段为 API/上报类前缀的域名不参与自定义节点替换
  static final _blockedHostPrefix = RegExp(r'^(?:bvc|data|pbp|api)\w*\.');

  static bool _isReplaceableMediaHost(String host) {
    final lower = host.toLowerCase();
    if (_blockedHostPrefix.hasMatch(lower) || lower == akamaiHost) {
      return false;
    }
    return lower == 'edge.mountaintoys.cn' ||
        _mediaHostSuffixes.any(lower.endsWith);
  }

  // 每段 1–63 个字母、数字或连字符，不以连字符开头或结尾
  static final _hostnameRegex = RegExp(
    r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
  );
  static final _whitespaceRegex = RegExp(r'\s');
  static final _numericLabelRegex = RegExp(r'^\d+$');

  // iOS「智能标点」会把连着输入的 `--` 换成破折号；节点里只会是两个连字符
  static final _smartDashRegex = RegExp('[\u2013\u2014]');

  /// 把用户输入（纯域名或整条链接）解析成小写域名；不行时给出中文原因。
  /// [definite] 表示这个错误继续往后输入也改不好（空格、中文、@、端口等），
  /// 打字途中可以马上提示；其余的（格式、域名不在白名单）可能只是还没输完。
  static ({String? host, String? error, bool definite}) _parseCustomHost(
    String? value,
  ) {
    ({String? host, String? error, bool definite}) fail(
      String error, {
      bool definite = false,
    }) => (host: null, error: error, definite: definite);

    final trimmed = value?.trim().replaceAll(_smartDashRegex, '--') ?? '';
    if (trimmed.isEmpty) {
      return fail('请输入节点域名');
    }
    if (_whitespaceRegex.hasMatch(trimmed)) {
      return fail('域名里不能有空格', definite: true);
    }
    if (trimmed.codeUnits.any((c) => c > 0x7e)) {
      return fail('只支持英文域名，不能有中文或全角字符', definite: true);
    }
    if (trimmed.contains('[') || trimmed.contains(']')) {
      return fail('不支持 IP 地址，请填写节点域名', definite: true);
    }
    final hasScheme = trimmed.contains('://');
    final uri = Uri.tryParse(hasScheme ? trimmed : 'https://$trimmed');
    if (uri == null || uri.host.isEmpty) {
      return fail('域名格式不正确');
    }
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      return fail('只支持 http 或 https 链接', definite: true);
    }
    if (uri.userInfo.isNotEmpty) {
      return fail('不能包含用户名或 @', definite: true);
    }
    if (uri.hasPort) {
      return fail('不支持端口号，请只填写域名', definite: true);
    }
    var host = uri.host.toLowerCase();
    if (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (host.length > 253 || !_hostnameRegex.hasMatch(host)) {
      return fail('域名格式不正确');
    }
    if (_numericLabelRegex.hasMatch(
      host.substring(host.lastIndexOf('.') + 1),
    )) {
      return fail('不支持 IP 地址，请填写节点域名');
    }
    if (!CdnNodeStore.isValidNodeHost(host)) {
      return fail('只能填写 B 站的视频节点，例如 xxx.bilivideo.com');
    }
    return (host: host, error: null, definite: false);
  }

  /// 把输入整理成小写的纯域名：可以直接粘贴整条视频链接，会取出其中的域名。
  /// 不是合法域名（带 @ [ ] 空格、端口、IP、中文等）或不是允许的 B 站节点时返回 null。
  static String? normalizeCustomCDNHost(String? value) =>
      _parseCustomHost(value).host;

  /// 输入不能用时的中文原因，可以用时返回 null。[definiteOnly] 为 true 时
  /// 只返回继续输入也改不好的错误，供输入框打字途中提示。
  static String? customCDNHostError(
    String? value, {
    bool definiteOnly = false,
  }) {
    final result = _parseCustomHost(value);
    return !definiteOnly || result.definite ? result.error : null;
  }

  static final _newlineRegex = RegExp(r'[\r\n]+');
  static final _schemeRegex = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');
  static final _trailingSlashRegex = RegExp(r'/+$');
  // 比 [_hostnameRegex] 宽松：允许下划线和没有点的内网主机名
  static final _liveHostRegex = RegExp(r'^(?:[a-z0-9_-]+\.)*[a-z0-9_-]+\.?$');

  /// 把直播 CDN 的输入整理成可以直接拼在直播路径前面的前缀。这里也可能填自建的
  /// 反向代理，所以比点播宽松：保留 http、端口和路径，不限制域名；粘贴的是整条
  /// 直播流链接时只留路径之前的部分。[definite] 的含义同 [_parseCustomHost]。
  static ({String? url, String? error, bool definite}) _parseLiveCdn(
    String? value,
  ) {
    ({String? url, String? error, bool definite}) fail(
      String error, {
      bool definite = false,
    }) => (url: null, error: error, definite: definite);

    var text =
        value
            ?.replaceAll(_newlineRegex, '')
            .trim()
            .replaceAll(_smartDashRegex, '--') ??
        '';
    if (text.isEmpty) {
      return fail('请输入直播节点');
    }
    if (_whitespaceRegex.hasMatch(text)) {
      return fail('地址里不能有空格', definite: true);
    }
    if (text.codeUnits.any((c) => c > 0x7e)) {
      return fail('地址里不能有中文或全角字符', definite: true);
    }
    final hasScheme = _schemeRegex.hasMatch(text);
    if (!hasScheme) {
      text = 'https://$text';
    }
    final uri = Uri.tryParse(text);
    if (uri == null) {
      return fail('地址格式不正确');
    }
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      return fail('只支持 http 或 https 地址', definite: true);
    }
    final host = uri.host.toLowerCase();
    // 带冒号的是 IPv6，Uri 已经检查过
    if (!host.contains(':') && !_liveHostRegex.hasMatch(host)) {
      return fail('地址格式不正确');
    }
    // 没写协议、也没有点和端口的，只可能是还没输完
    if (!hasScheme && !uri.hasPort && !host.contains('.')) {
      return fail('地址格式不正确');
    }
    if (host == 'b23.tv' || '.$host'.endsWith('.bilibili.com')) {
      return fail('这是网页链接，请填写直播节点的域名');
    }
    final pathStart = text.indexOf('/live-bvc/');
    if (_mediaHostSuffixes.any(host.endsWith)) {
      if (pathStart != -1 || uri.hasQuery) {
        text = uri.origin;
      }
    } else if (pathStart != -1) {
      // 代理地址里 /live-bvc/ 之前可能还有别的路径，要留着
      text = text.substring(0, pathStart);
    }
    if (text.contains('#')) {
      return fail('地址里不能有 #', definite: true);
    }
    return (
      url: text.replaceFirst(_trailingSlashRegex, ''),
      error: null,
      definite: false,
    );
  }

  /// 整理直播 CDN 的输入或存储值，结果直接拼在直播路径前面；不能用时返回 null。
  static String? normalizeLiveCdnUrl(String? value) => _parseLiveCdn(value).url;

  /// 直播 CDN 不能用时的中文原因，可以用时返回 null。[definiteOnly] 同
  /// [customCDNHostError]。
  static String? liveCdnUrlError(String? value, {bool definiteOnly = false}) {
    final result = _parseLiveCdn(value);
    return !definiteOnly || result.definite ? result.error : null;
  }

  /// 当前直播 CDN 的展示文本
  static String liveCdnDesc() {
    if (liveCdnUrl == null) {
      return '默认';
    }
    return normalizeLiveCdnUrl(liveCdnUrl) ?? '默认（保存的地址无效，未使用）';
  }

  /// 保存直播 CDN；传空字符串恢复默认。
  static Future<void> applyLiveCdnUrl(String value) async {
    final url = liveCdnUrl = normalizeLiveCdnUrl(value);
    if (url == null) {
      await GStorage.setting.delete(SettingBoxKey.liveCdnUrl);
    } else {
      await GStorage.setting.put(SettingBoxKey.liveCdnUrl, url);
    }
  }

  /// 保存 CDN 节点选择的唯一入口：写存储并更新静态变量。
  /// - null：清除自定义节点；
  /// - 内置选项的域名（ali、cos、Akamai 等）：改用那个内置选项，清除自定义节点；
  /// - 其他：设为自定义节点。不合法的输入不做任何改动（调用前请先用
  ///   [customCDNHostError] 检查）。
  static Future<void> applyCustomCDNSelection(String? host) async {
    if (host == null) {
      customCDNUrl = null;
      _resetCustomHostCache();
      await GStorage.setting.delete(SettingBoxKey.customCDNUrl);
      return;
    }
    final normalized = normalizeCustomCDNHost(host);
    if (normalized == null) {
      assert(false, 'invalid custom CDN host: $host');
      return;
    }
    if (builtinServiceOf(normalized) case final service?) {
      cdnService = service;
      customCDNUrl = null;
      _resetCustomHostCache();
      await GStorage.setting.put(SettingBoxKey.CDNService, service.name);
      await GStorage.setting.delete(SettingBoxKey.customCDNUrl);
      return;
    }
    customCDNUrl = normalized;
    _resetCustomHostCache();
    await GStorage.setting.put(SettingBoxKey.customCDNUrl, normalized);
  }

  /// 启动时调用：旧版本或导入的设置里，内置选项的域名（不只是 Akamai）可能被存成了
  /// 自定义节点。改成对应的内置选项，界面显示和实际播放就只有一种表示。
  static Future<void> migrateStoredAkamaiNode() async {
    final host = normalizeCustomCDNHost(Pref.customCDNUrl);
    if (host != null && builtinServiceOf(host) != null) {
      await applyCustomCDNSelection(host);
    }
  }

  static String? _cachedRaw;
  static String? _cachedHost;

  static void _resetCustomHostCache() {
    _cachedRaw = null;
    _cachedHost = null;
  }

  /// 校验过的自定义节点；没设或不合法时为 null。Akamai 节点也原样返回，由
  /// [getCdnUrl] 当成 Akamai 选项处理。
  static String? get _validCustomHost {
    final raw = customCDNUrl;
    if (raw == null) {
      return null;
    }
    if (raw != _cachedRaw) {
      _cachedRaw = raw;
      _cachedHost = normalizeCustomCDNHost(raw);
    }
    return _cachedHost;
  }

  /// 实际生效的自定义节点（不含被当成 Akamai 选项的 Akamai 节点）。
  static String? get activeCustomHost {
    final host = _validCustomHost;
    return host == null || isAkamaiHost(host) ? null : host;
  }

  /// [getCdnUrl] 给出的这条地址是不是用了用户的自定义节点。
  static bool usesCustomCDN(String url) {
    final custom = activeCustomHost;
    if (custom == null) {
      return false;
    }
    return Uri.tryParse(url)?.host.toLowerCase() == custom;
  }

  /// 当前生效 CDN 的展示文本：自定义节点优先反查节点表标注地区运营商
  static String effectiveCdnDesc() {
    final host = activeCustomHost;
    if (host == null) {
      return cdnService.desc;
    }
    return CdnNodeStore.labelOf(host) ?? '自定义：$host';
  }

  /// 选出播放地址。
  ///
  /// [customHost] 显式指定节点（节点测速用），总是优先于 Akamai；配合
  /// `defaultCDNService: CDNService.backupUrl` 测的就是这个节点本身。没传时按
  /// [applyCustomCDN] 决定是否用全局自定义节点。自定义节点只替换普通镜像，
  /// 带 Akamai 签名的地址、mcdn 中转地址不会被换。自定义节点是 Akamai 节点时
  /// 按内置的 Akamai 选项处理。没有自定义节点时结果和原来完全一样；节点哪条
  /// 地址都换不了时也按原来的规则选，只是有 Akamai 签名的地址时原样用它。
  static String getCdnUrl(
    Iterable<String> urls, {
    CDNService? defaultCDNService,
    String? customHost,
    bool applyCustomCDN = true,
    bool isAudio = false,
  }) {
    defaultCDNService ??= cdnService;
    final audioKeepsOrigin = isAudio && disableAudioCDN;
    String? host;
    if (!audioKeepsOrigin) {
      host = customHost != null
          ? normalizeCustomCDNHost(customHost)
          : applyCustomCDN
          ? _validCustomHost
          : null;
    }
    if (host != null && isAkamaiHost(host)) {
      host = null;
      defaultCDNService = CDNService.akamai;
    }

    if (host == null && defaultCDNService == CDNService.baseUrl) {
      return urls.first;
    }

    if (host == null &&
        defaultCDNService == CDNService.akamai &&
        !audioKeepsOrigin) {
      // Akamai URLs have their own signature (e.g. hdnts). Replacing another
      // CDN's host preserves the wrong signature and results in HTTP 403.
      // Keep the API-provided URL intact, including its encoded query string.
      return urls.firstWhere(
        (url) => Uri.tryParse(url)?.host == CDNService.akamai.host,
        orElse: () => urls.first,
      );
    }

    String? mcdnTf;
    String? mcdnUpgcxcode;
    // 有自定义节点时跳过的 Akamai 签名地址；没有别的可换时原样用它
    String? akamaiSigned;

    String last = '';
    for (final url in urls) {
      last = url;
      if (_mirrorRegex.hasMatch(url)) {
        final uri = Uri.parse(url);
        if (host != null && uri.host == akamaiHost) {
          akamaiSigned ??= url;
          continue;
        }
        if (uri.queryParameters['os'] == 'mcdn') {
          // upos-sz-mirrorcoso1.bilivideo.com os=mcdn
          mcdnUpgcxcode = url;
        } else {
          if (host != null) {
            return uri.replace(host: host).toString();
          }
          if (defaultCDNService == CDNService.backupUrl || audioKeepsOrigin) {
            return url;
          }
          // _mirrorRegex 匹配的地址不带端口，不用像上游 #3761 那样改成 443：
          // http 的地址会变成 http://…:443，连不上
          return uri.replace(host: defaultCDNService.host).toString();
        }
      }

      if (_mCdnTfRegex.hasMatch(url)) {
        mcdnTf = url;
        continue;
      }

      // upos-\w*-302.* & bcache & mcdn host but upgcxcode path
      if (url.contains('/upgcxcode/')) {
        mcdnUpgcxcode = url;
        continue;
      }

      // may be deprecated
      if (url.contains('szbdyd.com')) {
        final uri = Uri.parse(url);
        final hostname =
            uri.queryParameters['xy_usource'] ?? host ?? defaultCDNService.host;
        return uri
            .replace(scheme: 'https', host: hostname, port: 443)
            .toString();
      }

      if (kDebugMode) {
        debugPrint('unknown cdn type: $url');
      }
    }

    if (mcdnUpgcxcode != null) {
      final uri = Uri.parse(mcdnUpgcxcode);
      if (host == null) {
        return _moveToMirror(
          uri,
          defaultCDNService.host ?? CDNService.ali.host!,
        );
      }
      if (_isReplaceableMediaHost(uri.host)) {
        return _moveToMirror(uri, host);
      }
      if (akamaiSigned == null) {
        // 节点用不上（IP、mcdn 等地址）：按没设节点时的规则选，不能把别家签名的
        // 地址挪到 Akamai 等域名上。走到这里 defaultCDNService 一定是原来的选项，
        // 只有节点是 Akamai 时才会改它，而那时 host 已经是 null。
        return getCdnUrl(
          urls,
          defaultCDNService: defaultCDNService,
          applyCustomCDN: false,
          isAudio: isAudio,
        );
      }
    }
    if (akamaiSigned != null) {
      return akamaiSigned;
    }
    return mcdnTf == null
        ? last
        : Uri(
            scheme: 'https',
            host: _proxyTf,
            queryParameters: {'url': mcdnTf},
          ).toString();
  }

  /// PCDN 地址常带 4483、8082 这类端口，镜像站上没有，只换域名会一直连不上
  static String _moveToMirror(Uri uri, String host) =>
      uri.replace(scheme: 'https', host: host, port: 443).toString();

  static String getLiveCdnUrl(CodecItem e, {int index = 0}) {
    final urlInfo = e.urlInfo.getOrFirst(index);
    // 存储里可能有以前没校验就存下的值，不合法时当没设
    return (normalizeLiveCdnUrl(liveCdnUrl) ?? urlInfo.host) +
        e.baseUrl +
        urlInfo.extra;
  }

  static VideoDecodeFormatType selectCodec(
    Iterable<String> codecs,
    List<VideoDecodeFormatType> preferCodecs,
  ) {
    if (preferCodecs.isNotEmpty) {
      int bestIndex = preferCodecs.length;
      for (final e in codecs) {
        for (int i = 0; i < bestIndex; i++) {
          if (preferCodecs[i].codes.any(e.startsWith)) {
            bestIndex = i;
            if (bestIndex == 0) {
              return preferCodecs[0];
            }
            break;
          }
        }
      }
      if (bestIndex < preferCodecs.length) {
        return preferCodecs[bestIndex];
      }
    }
    return VideoDecodeFormatType.fromString(codecs.first);
  }

  static int _findAvailableVideoQuality(
    List<VideoItem> videoList,
    List<int>? acceptQuality,
    int preferQuality,
  ) {
    final highestVideoQa = videoList.first.id;
    if (preferQuality >= highestVideoQa) {
      return highestVideoQa;
    }

    if (acceptQuality != null && acceptQuality.isNotEmpty) {
      return acceptQuality.findTargetMedia((e) => e, preferQuality);
    }

    return videoList.findTargetMedia((e) => e.id, preferQuality).quality.code;
  }

  static (
    int targetQuality,
    FormatItem targetFormat,
    VideoDecodeFormatType targetDecode,
    VideoItem targetVideo,
  )
  findTargetVideo(
    List<VideoItem> videoList,
    int preferQuality,
    List<int>? acceptQuality,
    List<FormatItem> supportFormats,
    List<VideoDecodeFormatType> preferCodecs,
  ) {
    assert(videoList.isNotEmpty);

    final targetQuality = _findAvailableVideoQuality(
      videoList,
      acceptQuality,
      preferQuality,
    );

    final targetFormat = supportFormats.firstWhere(
      (e) => e.quality == targetQuality,
      orElse: () => supportFormats.first,
    );

    final targetDecode = VideoUtils.selectCodec(
      targetFormat.codecs!,
      preferCodecs,
    );

    final targetQaVideoList = videoList
        .where((e) => e.id == targetQuality)
        .toList();

    final targetVideo = targetQaVideoList.firstWhere(
      (e) => targetDecode.codes.any(e.codecs!.startsWith),
      orElse: () => targetQaVideoList.first,
    );

    return (targetVideo.id, targetFormat, targetDecode, targetVideo);
  }

  static AudioItem findTargetAudio(
    List<AudioItem> audioList,
    int preferQuality,
  ) {
    assert(audioList.isNotEmpty);

    final preferredRank = AudioQuality.fromCode(preferQuality).rank;
    return audioList.findTargetMedia(
      (audio) => AudioQuality.fromCode(audio.id).rank,
      preferredRank,
    );
  }
}

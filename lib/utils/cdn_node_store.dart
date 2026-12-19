// 视频 CDN 节点表。
//
// 节点选择和测速功能移植自 Starfallan 的 PiliNara
// （https://github.com/Starfallan/PiliNara ，GPL-3.0，与本仓库相同），
// 由 shiyu-zzy 移植到本仓库（PR #74）。
//
// 节点数据来自 Kanda-Akihito-Kun 的 ccb（Custom CDN of Bilibili）项目
// （https://github.com/Kanda-Akihito-Kun/ccb ，MIT 许可，
// Copyright (c) 2025 鼠鼠今天吃嘉然）的 data/cdn.json。
// assets/cdn_nodes.json 是该文件在提交 704d278172743b78d527c84419e18b80496a1c90
// （2026-11-22）时的原样快照；「更新列表」从同一仓库的 main 分支取最新版。
// MIT 许可全文见仓库根目录的 THIRD_PARTY_NOTICES.md。

import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

typedef CdnNodeFetchResult = ({
  Map<String, List<String>>? nodes,
  String? error,
});

/// 节点列表：先用本地缓存（比内置快照新时），否则用内置快照；可手动刷新。
/// 结构与 ccb 的 cdn.json 一致：{ "地区": ["host", ...] }
abstract final class CdnNodeStore {
  static const sourceRepoUrl = 'https://github.com/Kanda-Akihito-Kun/ccb';

  /// 显示在「更新列表」旁边，说明节点表从哪里来
  static const sourceLabel = '节点表来自 Kanda-Akihito-Kun 的 ccb 项目（MIT 许可）';

  /// 内置快照对应的 ccb 提交时间，比它早的本地缓存不再使用
  static final bundledSnapshotTime = DateTime.utc(2026, 11, 22, 0, 7, 50);

  // ccb 的 region.json 的顺序，未知地区排在末尾
  static const regionOrder = [
    '北京',
    '上海',
    '广东',
    '深圳',
    '福建',
    '河北',
    '黑省',
    '河南',
    '湖北',
    '湖南',
    '江苏',
    '江西',
    '辽宁',
    '内蒙',
    '山东',
    '山西',
    '陕西',
    '四川',
    '重庆',
    '天津',
    '新疆',
    '浙江',
    '外建',
    '香港',
    '海外',
  ];

  // ccb 里的简称换成完整的地区名
  static const _regionNames = {
    '黑省': '黑龙江',
    '内蒙': '内蒙古',
    '外建': '外建（第三方）',
  };

  /// 地区的显示名，例如「黑省」显示为「黑龙江」
  static String regionLabel(String region) => _regionNames[region] ?? region;

  // 只从 ccb 仓库本身取（jsDelivr 是 GitHub 内容的公共 CDN，国内更容易连上），
  // 不经过第三方代理。数据跟着 main 走，安全靠下面的大小上限和逐条校验。
  static const _sources = [
    'https://cdn.jsdelivr.net/gh/Kanda-Akihito-Kun/ccb@main/data/cdn.json',
    'https://raw.githubusercontent.com/Kanda-Akihito-Kun/ccb/main/data/cdn.json',
  ];

  /// 下载的节点表最大字节数（现在约 20 KB）
  static const maxListBytes = 1 << 20;

  static const _connectTimeout = Duration(seconds: 10);
  static const _totalTimeout = Duration(seconds: 20);

  static const _networkError = '更新失败，请检查网络后重试';
  static const _tooLargeError = '更新失败：下载的节点表超过 1 MB，已忽略';
  static const _invalidError = '更新失败：下载的节点表格式不对，已忽略';
  static const _saveError = '更新失败：无法保存节点表';

  static Map<String, List<String>>? _nodes;
  static Future<Map<String, List<String>>>? _loading;
  static bool _fromCache = false;

  static Map<String, List<String>>? get nodesOrNull => _nodes;

  static DateTime? get _cacheTime {
    final ts = GStorage.localCache.get(LocalCacheKey.cdnNodeListTime);
    return ts is int ? DateTime.fromMillisecondsSinceEpoch(ts) : null;
  }

  /// 上次在线更新的时间；正在用内置快照时为 null（快照时间见 [bundledSnapshotTime]）
  static DateTime? get updateTime => _fromCache ? _cacheTime : null;

  static Future<Map<String, List<String>>> load() {
    if (_loading case final loading?) {
      return loading;
    }
    final future = _loading = _load();
    // 加载失败时允许下次重新加载
    future.catchError((Object _) {
      if (identical(_loading, future)) {
        _loading = null;
      }
      return const <String, List<String>>{};
    });
    return future;
  }

  /// 提前在后台加载，让设置页第一次打开时就能显示节点名。出错时忽略，下次再试
  static void preload() => load().ignore();

  static Future<Map<String, List<String>>> _load() async {
    final cached = _readCache();
    if (cached != null) {
      _fromCache = true;
      return _nodes = cached;
    }
    final raw = await rootBundle.loadString('assets/cdn_nodes.json');
    final bundled = parseNodes(jsonDecode(raw));
    if (bundled == null) {
      throw const FormatException('内置节点表为空');
    }
    // 加载期间刷新成功的话，保留刷新后的列表
    return _nodes ??= bundled;
  }

  static Map<String, List<String>>? _readCache() {
    final time = _cacheTime;
    if (time == null || time.isBefore(bundledSnapshotTime)) {
      return null;
    }
    final cached = GStorage.localCache.get(LocalCacheKey.cdnNodeList);
    if (cached is! String) {
      return null;
    }
    try {
      return parseNodes(jsonDecode(cached));
    } catch (_) {
      return null;
    }
  }

  /// 下载最新的节点表，校验通过才替换并保存。成功返回 null，失败返回中文提示，
  /// 原来的列表保持不变
  static Future<String?> refresh() async {
    final result = await fetchLatest();
    final nodes = result.nodes;
    if (nodes == null) {
      return result.error ?? _networkError;
    }
    try {
      await GStorage.localCache.put(
        LocalCacheKey.cdnNodeList,
        jsonEncode(nodes),
      );
      await GStorage.localCache.put(
        LocalCacheKey.cdnNodeListTime,
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {
      return _saveError;
    }
    _nodes = nodes;
    _fromCache = true;
    _loading = Future.value(nodes);
    return null;
  }

  /// 依次尝试各个来源，返回第一个通过校验的节点表；都失败时返回错误提示。
  /// 不写缓存、不改当前列表
  @visibleForTesting
  static Future<CdnNodeFetchResult> fetchLatest({
    HttpClientAdapter? adapter,
    List<String> sources = _sources,
  }) async {
    // 拉的是 GitHub 上的数据，不走带 B 站 cookie 和拦截器的 Request 单例
    final dio = Dio(
      BaseOptions(
        connectTimeout: _connectTimeout,
        receiveTimeout: _connectTimeout,
        responseType: ResponseType.stream,
        // 不跟随跳转，只认上面列出的地址
        followRedirects: false,
        validateStatus: (status) => status == 200,
        headers: {'user-agent': BrowserUa.pc},
      ),
    );
    if (adapter != null) {
      dio.httpClientAdapter = adapter;
    }
    String? contentError;
    try {
      for (final url in sources) {
        try {
          final nodes = decodeNodeList(await _download(dio, url));
          if (nodes != null) {
            return (nodes: nodes, error: null);
          }
          contentError ??= _invalidError;
        } on _NodeListTooLarge {
          contentError ??= _tooLargeError;
        } catch (_) {
          // 网络错误、超时、非 200，换下一个来源
        }
      }
    } finally {
      dio.close(force: true);
    }
    return (nodes: null, error: contentError ?? _networkError);
  }

  static Future<Uint8List> _download(Dio dio, String url) async {
    final cancelToken = CancelToken();
    try {
      return await _readCapped(dio, url, cancelToken).timeout(_totalTimeout);
    } catch (_) {
      cancelToken.cancel();
      rethrow;
    }
  }

  static Future<Uint8List> _readCapped(
    Dio dio,
    String url,
    CancelToken cancelToken,
  ) async {
    final res = await dio.get<ResponseBody>(url, cancelToken: cancelToken);
    final declared = int.tryParse(
      res.headers.value(Headers.contentLengthHeader) ?? '',
    );
    if (declared != null && declared > maxListBytes) {
      throw const _NodeListTooLarge();
    }
    // Content-Length 可能没有或被压缩过，按实际收到的字节再限一次
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res.data!.stream) {
      if (builder.length + chunk.length > maxListBytes) {
        throw const _NodeListTooLarge();
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// 把下载的字节解析成节点表；不是合法的 UTF-8 JSON 或没有有效节点时返回 null
  static Map<String, List<String>>? decodeNodeList(List<int> bytes) {
    if (bytes.length > maxListBytes) {
      return null;
    }
    try {
      return parseNodes(jsonDecode(utf8.decode(bytes)));
    } on FormatException {
      return null;
    }
  }

  /// 解析并校验节点数据，非法条目丢弃，host 统一成小写并去重；
  /// 没有有效数据时返回 null
  static Map<String, List<String>>? parseNodes(dynamic json) {
    if (json is! Map) {
      return null;
    }
    final out = <String, Set<String>>{};
    for (final MapEntry(key: region, :value) in json.entries) {
      if (region is! String || value is! List) {
        continue;
      }
      final name = region.trim();
      if (name.isEmpty || name.length > 20) {
        continue;
      }
      for (final host in value) {
        if (host is! String) {
          continue;
        }
        final normalized = host.trim().toLowerCase();
        if (isValidNodeHost(normalized)) {
          (out[name] ??= {}).add(normalized);
        }
      }
    }
    if (out.isEmpty) {
      return null;
    }
    return {
      for (final MapEntry(:key, :value) in out.entries) key: value.toList(),
    };
  }

  // 标准主机名：每段 1-63 个字母、数字或连字符，不以连字符开头或结尾，
  // 最后一段是字母；不允许端口、IP、下划线、通配符、用户名等
  static final _hostRegex = RegExp(
    r'^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
  );

  static const _allowedSuffixes = ['.bilivideo.com', '.bilivideo.cn'];

  /// 是否是允许使用的 B 站视频节点：bilivideo.com / bilivideo.cn 的子域名，
  /// 或 B 站自己的 Akamai 节点（只认这一个，不放行整个 akamaized.net）。
  /// 防止节点表被篡改或手动输入把播放地址发到别的网站
  static bool isValidNodeHost(String host) {
    final lower = host.toLowerCase();
    if (!_hostRegex.hasMatch(lower)) {
      return false;
    }
    return lower == CDNService.akamai.host ||
        _allowedSuffixes.any(lower.endsWith);
  }

  static List<String> sortedRegions(Map<String, List<String>> nodes) {
    int order(String region) {
      final index = regionOrder.indexOf(region);
      return index == -1 ? regionOrder.length : index;
    }

    return nodes.keys.toList()..sort((a, b) => order(a).compareTo(order(b)));
  }

  static String? ispOf(String host) {
    if (host.contains('bcache')) return 'B站自建';
    if (host.contains('gotcha')) return '外建';
    if (host.contains('-ct-')) return '电信';
    if (host.contains('-cu-')) return '联通';
    if (host.contains('-cm-')) return '移动';
    if (host.contains('-cc-')) return '长城宽带';
    if (host.contains('-fx-')) return '方正宽带';
    if (host.contains('-gd-')) return '鹏博士';
    if (host.contains('-se-')) return '世纪互联';
    if (host.contains('-wasu-')) return '华数';
    if (host.contains('-eq-')) return 'Equinix';
    return null;
  }

  // 节点名里的城市代码。直辖市、香港、新疆和地区同名，不再重复显示
  static const _sameAsRegion = {'bj', 'sh', 'tj', 'cq', 'hk', 'xj'};
  static const _cityNames = {
    'ahwh': '芜湖',
    'fjfz': '福州',
    'fjqz': '泉州',
    'gddg': '东莞',
    'gdfs': '佛山',
    'gdgz': '广州',
    'gdjm': '江门',
    'gdst': '汕头',
    'gdsz': '深圳',
    'hblf': '廊坊',
    'hbsjz': '石家庄',
    'hbwh': '武汉',
    'hbyc': '宜昌',
    'hljheb': '哈尔滨',
    'hncs': '长沙',
    'hnld': '娄底',
    'hnly': '洛阳',
    'hnzz': '郑州',
    'jlcc': '长春',
    'jsnj': '南京',
    'jsnt': '南通',
    'jssz': '苏州',
    'jstz': '泰州',
    'jsyz': '扬州',
    'jxjj': '九江',
    'jxnc': '南昌',
    'lndl': '大连',
    'lnsy': '沈阳',
    'nmghhht': '呼和浩特',
    'scdy': '德阳',
    'sccd': '成都',
    'sdjn': '济南',
    'sdqd': '青岛',
    'sxty': '太原',
    'sxxa': '西安',
    'zjhz': '杭州',
    'zjhz3': '杭州',
    'zjjh': '金华',
  };

  static final _trailingNumbers = RegExp(r'(\d+(?:-\d+)*)$');

  /// 节点短标签，如 cn-gddg-ct-01-01.bilivideo.com → 东莞 电信 01-01，
  /// cn-sh-ct-01-01.bilivideo.com → 电信 01-01
  static String nodeTitleOf(String host) {
    for (final service in CDNService.values) {
      if (service.host == host) {
        return service.desc;
      }
    }
    final label = host.split('.').first;
    // 第三方节点的编号不规律，只留数字会重名，显示原名
    if (label.contains('gotcha')) {
      return label;
    }
    final isp = ispOf(host);
    if (isp == null) {
      return label;
    }
    final parts = label.split('-');
    String? city;
    if (parts.length > 2 && parts.first == 'cn') {
      final code = parts[1];
      if (!_sameAsRegion.contains(code)) {
        city = _cityNames[code] ?? code;
      }
    }
    final numbers = _trailingNumbers.firstMatch(label)?.group(1);
    return [?city, isp, numbers ?? label].join(' ');
  }

  /// 反查列表标注，如 上海·电信 01-01；列表未加载或不在列表中返回 null
  static String? labelOf(String host) {
    final nodes = _nodes;
    if (nodes == null) {
      preload();
      return null;
    }
    for (final entry in nodes.entries) {
      if (entry.value.contains(host)) {
        return '${regionLabel(entry.key)}·${nodeTitleOf(host)}';
      }
    }
    return null;
  }

  /// 该 host 所在地区，用于打开选择器时预选
  static String? regionOf(String host) {
    final nodes = _nodes;
    if (nodes == null) {
      return null;
    }
    for (final entry in nodes.entries) {
      if (entry.value.contains(host)) {
        return entry.key;
      }
    }
    return null;
  }
}

final class _NodeListTooLarge implements Exception {
  const _NodeListTooLarge();
}

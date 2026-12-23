import 'dart:async' show Timer;
import 'dart:io' show HandshakeException, SocketException;

import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/pages/setting/widgets/cdn_node_dialog.dart';
import 'package:PiliPlus/utils/cdn_node_store.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show kDebugMode, debugPrint, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

sealed class CdnSelectResult {
  const CdnSelectResult();
}

final class CdnBuiltinResult extends CdnSelectResult {
  const CdnBuiltinResult(this.service);

  final CDNService service;
}

final class CdnCustomResult extends CdnSelectResult {
  const CdnCustomResult(this.host);

  final String host;
}

final class CdnClearCustomResult extends CdnSelectResult {
  const CdnClearCustomResult();
}

/// 保存 CDN 选择并提示用户。
Future<void> applyCdnSelectResult(
  CdnSelectResult result, {
  String toastSuffix = '',
}) async {
  final message = await saveCdnSelectResult(result);
  SmartDialog.showToast('$message$toastSuffix');
}

/// 保存 CDN 选择的唯一入口，返回给用户看的提示。自定义节点的保存和清除都交给
/// [VideoUtils.applyCustomCDNSelection]（选到内置选项的域名时它会改用那个内置
/// 选项），这里只负责内置 CDN 选项。
Future<String> saveCdnSelectResult(CdnSelectResult result) async {
  switch (result) {
    case CdnBuiltinResult(:final service):
      VideoUtils.cdnService = service;
      await GStorage.setting.put(SettingBoxKey.CDNService, service.name);
      await VideoUtils.applyCustomCDNSelection(null);
      return '已设置为 ${service.desc}';
    case CdnCustomResult(:final host):
      await VideoUtils.applyCustomCDNSelection(host);
      if (VideoUtils.builtinServiceOf(host) case final service?) {
        return '已改用内置的 ${service.desc}';
      }
      return '已设置节点：${CdnNodeStore.labelOf(host) ?? host}';
    case CdnClearCustomResult():
      await VideoUtils.applyCustomCDNSelection(null);
      return '已清除自定义节点，改用 ${VideoUtils.cdnService.desc}';
  }
}

/// 节点连不上时让用户确认要不要用，[reason] 来自 [CdnSpeedTester.probeNode]。
Future<bool> confirmUnreachableNode(
  BuildContext context,
  String host,
  String reason,
) => showConfirmDialog(
  context: context,
  title: const Text('这个节点现在连不上，仍要使用吗？'),
  content: Text('${CdnNodeStore.labelOf(host) ?? host}\n原因：$reason'),
);

/// [context] 所在的对话框还在最上面。关闭动画期间 State 仍是 mounted，这时再
/// pop 关掉的是下面的页面。
bool isCurrentRoute(BuildContext context) =>
    ModalRoute.isCurrentOf(context) ?? false;

/// 下载测速，供内置 CDN 全量测速与节点点按测速复用。
///
/// [cancelAll] 和 [dispose] 会取消进行中的请求和计时器，被取消的测速返回 null。
class CdnSpeedTester {
  CdnSpeedTester({this.sample});

  BaseItem? sample;
  Dio? _dio;
  final Set<CancelToken> _tokens = {};
  final Set<Timer> _timers = {};
  bool _disposed = false;

  /// 从首包开始最多下载的字节数和时长
  static const _maxSize = 2 * 1024 * 1024;
  static const _maxDuration = Duration(seconds: 5);

  /// 建连到出结果的总时限，防止服务器迟迟不给数据
  static const _totalTimeout = Duration(seconds: 12);
  static const _probeTimeout = Duration(seconds: 6);

  /// 测试时换成假的，不发网络请求
  @visibleForTesting
  static HttpClientAdapter? debugAdapter;

  Dio get dio => _dio ??= _createDio();

  static Dio _createDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 6),
        responseType: ResponseType.bytes,
        // 403 等错误页也会触发 onReceiveProgress，不能当成收到了视频数据
        receiveDataWhenStatusError: false,
        headers: {
          'user-agent': BrowserUa.pc,
          'referer': HttpString.baseUrl,
        },
      ),
    );
    if (debugAdapter case final adapter?) {
      dio.httpClientAdapter = adapter;
    }
    return dio;
  }

  /// 播放地址过期后哪个节点都会返回 403，不能拿来测
  static bool _isExpired(BaseItem sample) {
    final url = sample.playUrls.firstOrNull;
    final deadline = int.tryParse(
      (url == null ? null : Uri.tryParse(url))?.queryParameters['deadline'] ??
          '',
    );
    return deadline != null &&
        deadline * 1000 < DateTime.now().millisecondsSinceEpoch;
  }

  Future<BaseItem> getSample() async {
    if (sample case final sample? when !_isExpired(sample)) {
      return sample;
    }
    final result = await VideoHttp.videoUrl(
      cid: 196018899,
      qn: 80,
      bvid: 'BV1fK4y1t7hj',
      tryLook: false,
      videoType: VideoType.ugc,
    );
    final item = result.dataOrNull?.dash?.video?.first;
    if (item == null) throw Exception('无法获取视频流');
    return sample = item;
  }

  Timer _timer(Duration duration, void Function() callback) {
    late final Timer timer;
    timer = Timer(duration, () {
      _timers.remove(timer);
      callback();
    });
    _timers.add(timer);
    return timer;
  }

  /// 测 [host] 这个节点本身用的地址：显式传入的节点优先于当前的 CDN 设置，备用
  /// URL 作底。Akamai 节点由 [VideoUtils.getCdnUrl] 按内置的 Akamai 选项取带签名的
  /// 地址，和选中后实际播放时一致
  static String nodeUrl(BaseItem sample, String host) => VideoUtils.getCdnUrl(
    sample.playUrls,
    defaultCDNService: CDNService.backupUrl,
    customHost: host,
  );

  /// [measure] 的结果是速度，不是错误
  static bool isSpeed(String result) => result.endsWith('MB/s');

  /// 选用自定义节点前看它现在能不能连上，最多等几秒。能连上或没法判断时返回
  /// null，连不上时返回简短的中文原因。内置选项的域名不检查。
  Future<String?> probeNode(String host) async {
    if (VideoUtils.builtinServiceOf(host) != null) return null;
    final String url;
    try {
      url = nodeUrl(await getSample().timeout(_probeTimeout), host);
    } catch (e) {
      // 取不到测试用的视频，不能说明节点有问题
      if (kDebugMode) debugPrint('CDN probe failed: $e');
      return null;
    }
    // 这个视频的地址换不了节点（mcdn、IP 等），测到的不是这个节点
    if (Uri.tryParse(url)?.host != host) return null;
    final result = await measure(url, probeOnly: true);
    return result == null || isSpeed(result) ? null : result;
  }

  /// 从首包到达开始计时（剔除建连与首字节耗时），下载 2MB 或 5s 即出结果。
  /// 返回速度或简短的中文错误；被 [cancelAll] / [dispose] 取消时返回 null。
  /// [probeOnly] 为 true 时只看能不能收到数据，收到首包就结束。
  Future<String?> measure(String url, {bool probeOnly = false}) async {
    if (_disposed) return null;
    final token = CancelToken();
    _tokens.add(token);
    int received = 0;
    int baseline = 0;
    int? dataStart;
    String? result;
    final requestStart = DateTime.now().microsecondsSinceEpoch;
    String format(int bytes, int duration) =>
        '${(bytes / duration).toStringAsPrecision(3)} MB/s';
    // 首包后无增量（如单包完成）时退回全程计时
    String? snapshot() {
      final now = DateTime.now().microsecondsSinceEpoch;
      final bytes = received - baseline;
      if (bytes > 0 && dataStart != null && now > dataStart!) {
        return format(bytes, now - dataStart!);
      }
      if (received > 0 && now > requestStart) {
        return format(received, now - requestStart);
      }
      return null;
    }

    // 先写结果再取消，catch 里据此区分「测完了」和「被外部取消」
    void finish(String value) {
      result ??= value;
      if (!token.isCancelled) token.cancel();
    }

    Timer? capTimer;
    final totalTimer = _timer(
      probeOnly ? _probeTimeout : _totalTimeout,
      () => finish(snapshot() ?? '超时'),
    );

    try {
      await dio.get<List<int>>(
        url,
        cancelToken: token,
        onReceiveProgress: (count, total) {
          received = count;
          if (dataStart == null) {
            dataStart = DateTime.now().microsecondsSinceEpoch;
            baseline = count;
            if (probeOnly && count > 0) {
              finish(snapshot() ?? format(0, 1));
              return;
            }
            // 服务器发了首包后停住时，也按时出结果
            capTimer = _timer(
              _maxDuration,
              () => finish(snapshot() ?? '测速失败'),
            );
            return;
          }
          if (count - baseline >= _maxSize ||
              DateTime.now().microsecondsSinceEpoch - dataStart! >
                  _maxDuration.inMicroseconds) {
            finish(snapshot() ?? '测速失败');
          }
        },
      );
      result ??= snapshot() ?? '测速失败';
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        // 外部取消（关闭对话框、暂停测速）：不给结果
        if (result == null) return null;
      } else {
        result ??= describeError(e);
      }
    } catch (e) {
      result ??= describeError(e);
    } finally {
      _tokens.remove(token);
      totalTimer.cancel();
      _timers.remove(totalTimer);
      if (capTimer case final timer?) {
        timer.cancel();
        _timers.remove(timer);
      }
    }
    return result;
  }

  /// 测速失败的简短中文原因，节点列表里只有约 96pt 宽的位置
  static String describeError(Object error) {
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.transformTimeout:
          return '超时';
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode;
          return code == null ? '请求失败' : 'HTTP $code';
        case DioExceptionType.badCertificate:
          return '证书无效';
        case DioExceptionType.connectionError:
          return '连接失败';
        case DioExceptionType.cancel:
          return '已取消';
        case DioExceptionType.unknown:
          return describeError(error.error ?? '');
      }
    }
    if (error is HandshakeException) return '证书无效';
    if (error is SocketException) return '连接失败';
    return '测速失败';
  }

  /// 取消进行中的请求和计时器，之后还可以继续测
  void cancelAll() {
    for (final timer in List.of(_timers)) {
      timer.cancel();
    }
    _timers.clear();
    for (final token in List.of(_tokens)) {
      token.cancel();
    }
    _tokens.clear();
  }

  void dispose() {
    _disposed = true;
    cancelAll();
    _dio?.close(force: true);
    _dio = null;
  }
}

/// CDN 对话框共用列表项：选项使用 radio 明确单选状态，选中项使用强调色。
class M3eOptionItem extends StatelessWidget {
  const M3eOptionItem({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.selected = false,
    this.selectionControl = false,
    this.onTap,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool selected;

  /// 单选项：显示 radio 图标，读屏时报告「已选中」，且属于同一组互斥选项
  final bool selectionControl;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final textTheme = TextTheme.of(context);
    final foreground = selected
        ? colorScheme.onSecondaryContainer
        : colorScheme.onSurface;
    final secondary = selected
        ? colorScheme.onSecondaryContainer
        : colorScheme.onSurfaceVariant;
    final effectiveLeading =
        leading ??
        (selectionControl
            ? Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              )
            : null);
    return Semantics(
      container: true,
      button: onTap != null,
      selected: selectionControl ? selected : null,
      inMutuallyExclusiveGroup: selectionControl ? true : null,
      child: Material(
        color: selected ? colorScheme.secondaryContainer : Colors.transparent,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: subtitle == null ? 56 : 72,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  if (effectiveLeading case final effectiveLeading?) ...[
                    IconTheme(
                      data: IconThemeData(size: 20, color: secondary),
                      child: effectiveLeading,
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DefaultTextStyle(
                          style: textTheme.bodyLarge!.copyWith(
                            color: foreground,
                          ),
                          child: title,
                        ),
                        if (subtitle case final subtitle?)
                          DefaultTextStyle(
                            style: textTheme.bodyMedium!.copyWith(
                              color: secondary,
                            ),
                            child: subtitle,
                          ),
                      ],
                    ),
                  ),
                  if (trailing case final trailing?) ...[
                    const SizedBox(width: 8),
                    IconTheme(
                      data: IconThemeData(size: 20, color: foreground),
                      child: trailing,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CdnSelectDialog extends StatefulWidget {
  const CdnSelectDialog({
    super.key,
    this.sample,
  });

  final BaseItem? sample;

  @override
  State<CdnSelectDialog> createState() => _CdnSelectDialogState();
}

class _CdnSelectDialogState extends State<CdnSelectDialog> {
  late final bool _cdnSpeedTest = Pref.cdnSpeedTest;
  CdnSpeedTester? _tester;
  late final List<ValueNotifier<String?>> _speedResults;

  /// 每轮测速的编号；加一即让进行中的那一轮停下
  int _testRun = 0;

  /// 打开节点列表或手动输入时暂停内置 CDN 测速，免得两边抢带宽
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    if (_cdnSpeedTest) {
      _tester = CdnSpeedTester(sample: widget.sample);
      _speedResults = List.generate(
        CDNService.values.length,
        (_) => ValueNotifier<String?>(null),
      );
      _startTests();
    }
    // 节点表还没加载时，自定义节点先只能显示 host，加载完再刷新成地区名
    if (VideoUtils.customCDNUrl != null && CdnNodeStore.nodesOrNull == null) {
      CdnNodeStore.load().then((_) {
        if (mounted) setState(() {});
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    _testRun++;
    _tester?.dispose();
    if (_cdnSpeedTest) {
      for (final notifier in _speedResults) {
        notifier.dispose();
      }
    }
    super.dispose();
  }

  void _startTests() {
    _testAll(++_testRun);
  }

  void _pauseTests() {
    if (_tester == null) return;
    setState(() => _paused = true);
    _testRun++;
    _tester!.cancelAll();
  }

  void _resumeTests() {
    if (_tester == null || !mounted) return;
    setState(() => _paused = false);
    _startTests();
  }

  /// 依次测还没有结果的内置 CDN；暂停后重新开始时接着测剩下的
  Future<void> _testAll(int run) async {
    final tester = _tester!;
    bool stopped() => !mounted || run != _testRun;
    final BaseItem sample;
    try {
      sample = await tester.getSample();
    } catch (e) {
      if (kDebugMode) debugPrint('CDN speed test failed: $e');
      if (stopped()) return;
      for (final notifier in _speedResults) {
        notifier.value ??= '无法获取测速用的视频';
      }
      return;
    }
    for (final service in CDNService.values) {
      if (stopped()) return;
      final notifier = _speedResults[service.index];
      if (notifier.value != null) continue;
      // 显式绕过全局自定义节点，否则每行测到的都是同一个自定义 host
      final url = VideoUtils.getCdnUrl(
        sample.playUrls,
        defaultCDNService: service,
        applyCustomCDN: false,
      );
      final result = await tester.measure(url);
      if (stopped() || result == null) return;
      notifier.value = result;
    }
  }

  Future<void> _pickNode() async {
    _pauseTests();
    final host = await showDialog<String>(
      context: context,
      builder: (context) =>
          CdnNodeDialog(sample: _tester?.sample ?? widget.sample),
    );
    if (!mounted) return;
    if (host != null) {
      Navigator.pop(context, CdnCustomResult(host));
    } else {
      _resumeTests();
    }
  }

  Future<void> _inputCustom() async {
    _pauseTests();
    final host = await showDialog<String>(
      context: context,
      builder: (context) => CdnInputDialog(
        initialValue: VideoUtils.activeCustomHost,
        sample: _tester?.sample ?? widget.sample,
      ),
    );
    if (!mounted) return;
    if (host != null) {
      Navigator.pop(context, CdnCustomResult(host));
    } else {
      _resumeTests();
    }
  }

  Widget _buildSectionLabel(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: TextTheme.of(context).labelMedium!.copyWith(
            color: ColorScheme.of(context).primary,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final customRaw = VideoUtils.customCDNUrl;
    // 校验过的自定义节点；存储值不合法或是 Akamai 节点（按内置选项处理）时为 null
    final customHost = VideoUtils.activeCustomHost;
    return AlertDialog(
      clipBehavior: Clip.hardEdge,
      title: const Text('CDN 设置'),
      constraints: const BoxConstraints.tightFor(width: 320),
      contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 自定义节点和两个入口放在最前面，合上的 Duo 上不用滚动就能看到
            if (customRaw != null)
              M3eOptionItem(
                selected: customHost != null,
                selectionControl: true,
                title: Text(
                  customHost == null
                      ? '自定义节点无效，未使用'
                      : CdnNodeStore.labelOf(customHost) ?? '自定义节点',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  customHost ?? customRaw,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: '清除自定义节点',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: () =>
                      Navigator.pop(context, const CdnClearCustomResult()),
                ),
              ),
            M3eOptionItem(
              leading: const Icon(Icons.travel_explore_outlined),
              title: const Text('从节点列表选择'),
              subtitle: const Text('按地区挑选 B 站视频节点'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickNode,
            ),
            M3eOptionItem(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('手动输入'),
              subtitle: const Text('填写节点域名或粘贴视频链接'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _inputCustom,
            ),
            const Divider(height: 17, indent: 8, endIndent: 8),
            _buildSectionLabel(context, '内置 CDN'),
            for (final service in CDNService.values)
              M3eOptionItem(
                selected:
                    customHost == null && service == VideoUtils.cdnService,
                selectionControl: true,
                title: Text(service.desc),
                subtitle: _cdnSpeedTest
                    ? ValueListenableBuilder(
                        valueListenable: _speedResults[service.index],
                        builder: (context, value, _) => Text(
                          value ?? (_paused ? '等待测速' : '测速中'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      )
                    : null,
                onTap: () => Navigator.pop(context, CdnBuiltinResult(service)),
              ),
          ],
        ),
      ),
    );
  }
}

/// 输入节点的对话框。点播返回节点域名；直播返回拼在直播路径前面的地址，
/// 留空时返回空字符串，表示恢复默认。
class CdnInputDialog extends StatefulWidget {
  const CdnInputDialog({
    super.key,
    this.initialValue,
    this.sample,
    this.isLive = false,
  });

  final String? initialValue;

  /// 检查点播节点能不能连上时用的视频
  final BaseItem? sample;
  final bool isLive;

  @override
  State<CdnInputDialog> createState() => _CdnInputDialogState();
}

class _CdnInputDialogState extends State<CdnInputDialog> {
  late final TextEditingController _controller;

  /// 上一次的输入，用来认出一次粘贴进来的整段文字
  late String _lastText;

  /// 格式、域名不对的错误先不显示（可能只是还没输完），等按了键盘上的完成键，
  /// 或者一次粘贴进来整段文字时再显示。空格、中文、@、端口这类一定不对的
  /// 字符，打字时马上提示。
  late bool _showAllErrors;

  CdnSpeedTester? _tester;

  /// 点了「确定」，正在检查节点能不能连上
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _lastText = widget.initialValue ?? '';
    // 以前存下的值不合法时，打开就说明原因
    _showAllErrors = _lastText.trim().isNotEmpty && _errorOf(_lastText) != null;
    _controller = TextEditingController(text: _lastText);
  }

  @override
  void dispose() {
    _tester?.dispose();
    _controller.dispose();
    super.dispose();
  }

  String? _normalize(String text) => widget.isLive
      ? VideoUtils.normalizeLiveCdnUrl(text)
      : VideoUtils.normalizeCustomCDNHost(text);

  String? _errorOf(String text, {bool definiteOnly = false}) => widget.isLive
      ? VideoUtils.liveCdnUrlError(text, definiteOnly: definiteOnly)
      : VideoUtils.customCDNHostError(text, definiteOnly: definiteOnly);

  bool _canConfirm(String text) =>
      _normalize(text) != null || (widget.isLive && text.trim().isEmpty);

  void _onChanged(String text) {
    final pasted = text.length - _lastText.length > 1;
    _lastText = text;
    if (text.trim().isEmpty) {
      if (_showAllErrors) setState(() => _showAllErrors = false);
    } else if (pasted && !_showAllErrors) {
      setState(() => _showAllErrors = true);
    }
  }

  Future<void> _onConfirm() async {
    if (_checking) return;
    final text = _controller.text;
    if (!_canConfirm(text)) {
      if (text.trim().isNotEmpty) {
        setState(() => _showAllErrors = true);
      }
      return;
    }
    final host = _normalize(text) ?? '';
    // 测试用的是点播视频，测不了直播节点
    if (!widget.isLive) {
      setState(() => _checking = true);
      final tester = _tester ??= CdnSpeedTester(sample: widget.sample);
      final error = await tester.probeNode(host);
      if (!mounted) return;
      if (!isCurrentRoute(context)) {
        setState(() => _checking = false);
        return;
      }
      if (error != null) {
        setState(() => _checking = false);
        if (!await confirmUnreachableNode(context, host, error)) return;
        if (!mounted || !isCurrentRoute(context)) return;
      }
    }
    Navigator.pop(context, host);
  }

  Future<void> _pickLiveNode() async {
    final node = await showDialog<String>(
      context: context,
      builder: (context) => const CdnNodeDialog(isLive: true),
    );
    if (node != null && mounted) {
      Navigator.pop(context, node);
    }
  }

  /// 输入可用时，说明实际会用哪个节点
  String _describe(String input, String host) {
    if (widget.isLive) {
      return input.trim() == host ? '可以使用' : '将使用：$host';
    }
    if (VideoUtils.builtinServiceOf(host) case final service?) {
      return '会改用内置选项：${service.desc}';
    }
    if (CdnNodeStore.labelOf(host) case final label?) {
      return '节点：$label';
    }
    if (input.trim().toLowerCase() != host) {
      return '将使用：$host';
    }
    return '可以使用';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // 横屏弹出键盘后高度放不下全部内容
      scrollable: true,
      title: Text(widget.isLive ? '直播 CDN 设置' : '手动输入节点'),
      constraints: const BoxConstraints.tightFor(width: 320),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (context, value, _) {
              final text = value.text;
              // 还没输入时不提示错误；点播这时「确定」不可点
              final error = text.trim().isEmpty
                  ? null
                  : _errorOf(text, definiteOnly: !_showAllErrors);
              final host = _normalize(text);
              return TextField(
                controller: _controller,
                readOnly: _checking,
                autofocus: true,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                // 关掉「智能标点」，否则节点里的 `--` 会被换成破折号
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  hintText: widget.isLive
                      ? 'd1--cn-gotcha204.bilivideo.com'
                      : 'upos-sz-mirrorali.bilivideo.com',
                  helperText: host != null
                      ? _describe(text, host)
                      : widget.isLive
                      ? '填写直播节点的域名，也可以粘贴整条直播流链接；留空恢复默认'
                      : '填写 B 站视频节点的域名，也可以粘贴整条视频链接',
                  helperMaxLines: 3,
                  errorText: error,
                  errorMaxLines: 3,
                ),
                onChanged: _onChanged,
                onSubmitted: (_) => _onConfirm(),
              );
            },
          ),
          if (widget.isLive) ...[
            const SizedBox(height: 4),
            TextButton.icon(
              icon: const Icon(Icons.travel_explore_outlined, size: 18),
              label: const Text('从节点列表选择'),
              onPressed: _pickLiveNode,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            '取消',
            style: TextStyle(color: ColorScheme.of(context).outline),
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) => TextButton(
            onPressed: !_checking && _canConfirm(value.text)
                ? _onConfirm
                : null,
            child: Text(_checking ? '检查中…' : '确定'),
          ),
        ),
      ],
    );
  }
}

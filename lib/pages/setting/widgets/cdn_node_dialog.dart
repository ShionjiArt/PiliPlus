import 'package:PiliPlus/common/widgets/loading_widget/m3e_loading_indicator.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/pages/setting/widgets/cdn_select_dialog.dart';
import 'package:PiliPlus/utils/cdn_node_store.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 二级对话框：按地区浏览 CDN 节点，返回选中的 host
class CdnNodeDialog extends StatefulWidget {
  const CdnNodeDialog({
    super.key,
    this.sample,
    this.isLive = false,
  });

  final BaseItem? sample;
  final bool isLive;

  @override
  State<CdnNodeDialog> createState() => _CdnNodeDialogState();
}

class _CdnNodeDialogState extends State<CdnNodeDialog> {
  late final Future<Map<String, List<String>>> _future = CdnNodeStore.load();
  String? _region;
  CdnSpeedTester? _tester;
  final Map<String, ValueNotifier<String?>> _speedResults = {};
  bool _refreshing = false;
  bool _disposed = false;

  /// 节点测速一个接一个地跑，同时测几个会互相抢带宽，结果不准
  Future<void> _testQueue = Future.value();

  static const _sampleError = '获取视频失败';

  /// 点选后正在检查能不能连上的节点
  String? _checking;

  String? get _currentHost {
    if (widget.isLive) {
      final url = VideoUtils.liveCdnUrl;
      final host = url == null ? null : Uri.tryParse(url)?.host;
      return host == null || host.isEmpty ? null : host;
    }
    if (VideoUtils.activeCustomHost case final custom?) {
      return custom;
    }
    // 列表里也有内置选项的域名（ali、cos、Akamai 等），用着内置选项时选中那一行
    return VideoUtils.cdnService.host;
  }

  @override
  void dispose() {
    _disposed = true;
    _tester?.dispose();
    for (final notifier in _speedResults.values) {
      notifier.dispose();
    }
    super.dispose();
  }

  String _initRegion(Map<String, List<String>> nodes) {
    if (_currentHost case final host?) {
      if (CdnNodeStore.regionOf(host) case final region?) {
        return region;
      }
    }
    final saved = GStorage.localCache.get(LocalCacheKey.cdnNodeRegion);
    if (saved is String && nodes.containsKey(saved)) {
      return saved;
    }
    return CdnNodeStore.sortedRegions(nodes).first;
  }

  void _selectRegion(String region) {
    setState(() => _region = region);
    GStorage.localCache.put(LocalCacheKey.cdnNodeRegion, region);
  }

  Future<void> _select(String host) async {
    // 测试用的是点播视频，测不了直播节点
    if (widget.isLive) {
      Navigator.pop(context, host);
      return;
    }
    if (_checking == host) return;
    setState(() => _checking = host);
    // 刚测过速的不用再检查
    final measured = _speedResults[host]?.value;
    final String? error;
    if (measured == null || measured.isEmpty || measured == _sampleError) {
      final tester = _tester ??= CdnSpeedTester(sample: widget.sample);
      error = await tester.probeNode(host);
      // 检查期间改点了别的节点
      if (!mounted || _checking != host) return;
    } else {
      error = CdnSpeedTester.isSpeed(measured) ? null : measured;
    }
    // 对话框正在关闭，或者上面盖了别的页面
    if (!isCurrentRoute(context)) {
      setState(() => _checking = null);
      return;
    }
    if (error != null) {
      setState(() => _checking = null);
      if (!await confirmUnreachableNode(context, host, error)) return;
      if (!mounted || !isCurrentRoute(context)) return;
    }
    Navigator.pop(context, host);
  }

  void _testNode(String host) {
    final notifier = _speedResults[host]!;
    if (notifier.value == '') {
      return;
    }
    notifier.value = '';
    _testQueue = _testQueue.then((_) => _runTest(host, notifier));
  }

  Future<void> _runTest(String host, ValueNotifier<String?> notifier) async {
    if (_disposed) return;
    String? result;
    try {
      final tester = _tester ??= CdnSpeedTester(sample: widget.sample);
      final sample = await tester.getSample();
      if (_disposed) return;
      result = await tester.measure(CdnSpeedTester.nodeUrl(sample, host));
    } catch (_) {
      result = _sampleError;
    }
    // 关闭对话框时被取消的测速不再更新
    if (_disposed || result == null) return;
    notifier.value = result;
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    final error = await CdnNodeStore.refresh();
    if (!mounted) {
      return;
    }
    setState(() => _refreshing = false);
    SmartDialog.showToast(error ?? '节点列表已更新');
  }

  String _formatTime(DateTime time) {
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${pad(time.month)}-${pad(time.day)} '
        '${pad(time.hour)}:${pad(time.minute)}';
  }

  Widget _buildProgress(String label) => Semantics(
    label: label,
    child: const Padding(
      padding: EdgeInsets.all(8),
      child: SizedBox.square(
        dimension: 20,
        child: M3ELoadingIndicator(),
      ),
    ),
  );

  Widget _buildTrailing(String host) {
    if (_checking == host) {
      return _buildProgress('正在检查节点');
    }
    final notifier = _speedResults.putIfAbsent(
      host,
      () => ValueNotifier<String?>(null),
    );
    return ValueListenableBuilder(
      valueListenable: notifier,
      builder: (context, value, _) {
        if (value == null) {
          return IconButton(
            tooltip: '测速',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.speed),
            onPressed: () => _testNode(host),
          );
        }
        if (value.isEmpty) {
          return _buildProgress('正在测速');
        }
        final colorScheme = ColorScheme.of(context);
        final failed = !CdnSpeedTester.isSpeed(value);
        return Semantics(
          button: true,
          label: '测速结果 $value',
          hint: '点按重新测速',
          excludeSemantics: true,
          child: InkWell(
            borderRadius: const BorderRadius.all(Radius.circular(8)),
            onTap: () => _testNode(host),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: 96,
                minHeight: 36,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 11,
                      color: failed ? colorScheme.error : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHint(BuildContext context, String text) {
    final colorScheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 14,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final textTheme = TextTheme.of(context);
    return AlertDialog(
      clipBehavior: Clip.hardEdge,
      title: Text(widget.isLive ? '选择直播节点' : '选择节点'),
      constraints: const BoxConstraints.tightFor(width: 320),
      contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      content: FutureBuilder(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(
              height: 120,
              child: Center(child: M3ELoadingIndicator()),
            );
          }
          final nodes = CdnNodeStore.nodesOrNull ?? snapshot.data;
          if (nodes == null || nodes.isEmpty) {
            return const SizedBox(
              height: 80,
              child: Center(child: Text('节点列表加载失败')),
            );
          }
          final regions = CdnNodeStore.sortedRegions(nodes);
          var region = _region ??= _initRegion(nodes);
          if (!nodes.containsKey(region)) {
            region = _region = regions.first;
          }
          final hosts = nodes[region]!;
          final currentHost = _currentHost;
          final updateTime = CdnNodeStore.updateTime;
          final secondaryStyle = textTheme.bodySmall!.copyWith(
            color: colorScheme.onSurfaceVariant,
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Flexible(
                      child: PopupMenuButton<String>(
                        tooltip: '选择地区',
                        initialValue: region,
                        // 检查期间又去翻别的地区，就不再选用刚才点的节点
                        onOpened: () {
                          if (_checking != null) {
                            setState(() => _checking = null);
                          }
                        },
                        onSelected: _selectRegion,
                        itemBuilder: (context) => [
                          for (final item in regions)
                            PopupMenuItem(
                              value: item,
                              child: Text(CdnNodeStore.regionLabel(item)),
                            ),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  CdnNodeStore.regionLabel(region),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.labelLarge,
                                ),
                              ),
                              const Icon(Icons.arrow_drop_down, size: 20),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('${hosts.length} 个节点', style: secondaryStyle),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              if (widget.isLive)
                _buildHint(context, '列表节点对直播的有效性未经验证，无法观看请清除设置')
              else if (region == '外建')
                _buildHint(context, '该分组多为直播节点，点播大概率无效'),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: hosts.length,
                  itemBuilder: (context, index) {
                    final host = hosts[index];
                    // 选了会改用内置选项；直播没有内置选项
                    final isBuiltin =
                        !widget.isLive &&
                        VideoUtils.builtinServiceOf(host) != null;
                    return M3eOptionItem(
                      selected: host == currentHost,
                      selectionControl: true,
                      title: Text(
                        isBuiltin
                            ? '${CdnNodeStore.nodeTitleOf(host)}（内置选项）'
                            : CdnNodeStore.nodeTitleOf(host),
                        maxLines: isBuiltin ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        host,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: widget.isLive ? null : _buildTrailing(host),
                      onTap: () => _select(host),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            updateTime == null
                                ? '内置快照，可在线更新'
                                : '更新于 ${_formatTime(updateTime)}',
                            style: secondaryStyle,
                          ),
                          Text(
                            CdnNodeStore.sourceLabel,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall!.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (_refreshing)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox.square(
                          dimension: 18,
                          child: M3ELoadingIndicator(),
                        ),
                      )
                    else
                      TextButton(
                        onPressed: _refresh,
                        child: const Text('更新列表'),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

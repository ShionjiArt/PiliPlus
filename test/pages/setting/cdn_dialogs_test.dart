import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/pages/setting/widgets/cdn_node_dialog.dart';
import 'package:PiliPlus/pages/setting/widgets/cdn_select_dialog.dart';
import 'package:PiliPlus/utils/cdn_node_store.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const _node = 'cn-sh-ct-01-01.bilivideo.com';

Widget _app(
  Widget dialog, {
  Brightness brightness = Brightness.light,
  void Function(Object?)? onResult,
}) => MaterialApp(
  // 确认对话框用 Get.back 关闭
  navigatorKey: Get.key,
  theme: ThemeData(brightness: brightness),
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => showDialog(
            context: context,
            builder: (_) => dialog,
          ).then((res) => onResult?.call(res)),
          child: const Text('open'),
        ),
      ),
    ),
  ),
);

Future<void> _setView(WidgetTester tester, Size size) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

VoidCallback? _confirmOf(WidgetTester tester) =>
    tester.widget<TextButton>(find.widgetWithText(TextButton, '确定')).onPressed;

InputDecoration _decorationOf(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).decoration!;

Future<void> _openInput(WidgetTester tester) async {
  await _setView(tester, const Size(466, 678));
  await tester.pumpWidget(_app(const CdnSelectDialog()));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('手动输入'));
  await tester.pumpAndSettle();
}

/// 检查节点时的请求都由测试给出结果
class _FakeAdapter implements HttpClientAdapter {
  final hosts = <String>[];

  /// 这些节点返回 403
  final bad = <String>{};

  /// 停住，等测试放行
  Completer<void>? hold;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final host = options.uri.host;
    hosts.add(host);
    await hold?.future;
    return bad.contains(host)
        ? ResponseBody.fromString('<html>403 Forbidden</html>', 403)
        : ResponseBody.fromBytes([1, 2, 3], 200);
  }

  @override
  void close({bool force = false}) {}
}

VideoItem _sample() => VideoItem(
  id: 80,
  baseUrl:
      'https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/1.m4s'
      '?os=cosbv&deadline=9999999999',
  quality: VideoQuality.values.first,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('cdn_dialogs_test');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    // 选地区时会在 fakeAsync 里写入，写文件的话永远等不到完成，所以放在内存里
    GStorage.localCache = await Hive.openBox('localCache', bytes: Uint8List(0));
    // 不测速，避免组件测试发网络请求
    await GStorage.setting.put(SettingBoxKey.cdnSpeedTest, false);
    // 在 fakeAsync 外面先加载节点表：在 testWidgets 里第一次加载时 rootBundle
    // 的 Future 不会完成，且会被 CdnNodeStore 缓存住
    await CdnNodeStore.load();
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() {
    VideoUtils.cdnService = CDNService.ali;
    VideoUtils.customCDNUrl = null;
  });

  // 合上的 Duo 竖屏与横屏
  for (final size in const [Size(466, 678), Size(678, 466)]) {
    for (final brightness in Brightness.values) {
      testWidgets('CDN 对话框 ${size.width.toInt()}x${size.height.toInt()} '
          '${brightness.name}', (tester) async {
        await _setView(tester, size);
        VideoUtils.customCDNUrl = _node;
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          _app(const CdnSelectDialog(), brightness: brightness),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 两个入口不用滚动就能看到
        for (final text in ['从节点列表选择', '手动输入']) {
          final rect = tester.getRect(find.text(text));
          expect(rect.bottom, lessThanOrEqualTo(size.height), reason: text);
        }

        // 当前自定义节点那一行读屏为已选中
        final row = tester.getSemantics(
          find
              .ancestor(of: find.text(_node), matching: find.byType(Semantics))
              .first,
        );
        expect(
          row,
          isSemantics(isSelected: true, isInMutuallyExclusiveGroup: true),
        );
        semantics.dispose();
      });
    }
  }

  testWidgets('手动输入：URL 键盘、非法输入不能确定、Akamai 提示', (tester) async {
    await _openInput(tester);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.keyboardType, TextInputType.url);
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    // 「智能标点」会把节点里的 `--` 换成破折号
    expect(field.smartDashesType, SmartDashesType.disabled);
    expect(field.smartQuotesType, SmartQuotesType.disabled);

    // 空输入不报错，但不能确定
    expect(_confirmOf(tester), isNull);

    for (final bad in ['evil@example.com', 'example.com', '1.2.3.4']) {
      await tester.enterText(find.byType(TextField), bad);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_confirmOf(tester), isNull, reason: bad);
      expect(
        find.text(VideoUtils.customCDNHostError(bad)!),
        findsOneWidget,
        reason: bad,
      );
    }

    await tester.enterText(
      find.byType(TextField),
      'https://$_node/upgcxcode/1.m4s?a=b',
    );
    await tester.pump();
    expect(_confirmOf(tester), isNotNull);

    await tester.enterText(
      find.byType(TextField),
      'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/1.m4s?a=b',
    );
    await tester.pump();
    expect(_confirmOf(tester), isNotNull);
    expect(find.textContaining('Akamai'), findsWidgets);

    // 示例里的 ali 就是内置选项
    await tester.enterText(find.byType(TextField), CDNService.ali.host!);
    await tester.pump();
    expect(find.text('会改用内置选项：${CDNService.ali.desc}'), findsOneWidget);
  });

  testWidgets('手动输入：打字途中只提示一定不对的字符', (tester) async {
    await _openInput(tester);
    const helper = '填写 B 站视频节点的域名，也可以粘贴整条视频链接';

    // 一个字一个字地输入：还没输完时不报错，说明文字一直在
    for (var i = 1; i <= _node.length; i++) {
      await tester.enterText(find.byType(TextField), _node.substring(0, i));
      await tester.pump();
      final decoration = _decorationOf(tester);
      expect(decoration.errorText, isNull, reason: _node.substring(0, i));
      if (i < _node.length) {
        expect(decoration.helperText, helper);
        expect(_confirmOf(tester), isNull);
      }
    }
    expect(_confirmOf(tester), isNotNull);

    // 一定不对的字符马上提示
    await tester.enterText(find.byType(TextField), 'cn-sh');
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'cn-sh ');
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'cn-sh c');
    await tester.pump();
    expect(_decorationOf(tester).errorText, '域名里不能有空格');

    // 没输完就按完成键：显示完整的错误
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'c');
    await tester.pump();
    expect(_decorationOf(tester).errorText, isNull);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(
      _decorationOf(tester).errorText,
      VideoUtils.customCDNHostError('c'),
    );
    expect(find.byType(TextField), findsOneWidget);

    // 清空后重新输入，又回到只提示一定不对的字符
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'c');
    await tester.pump();
    expect(_decorationOf(tester).errorText, isNull);
  });

  // 合上的 Duo 横屏与普通 iPhone 横屏
  for (final size in const [Size(678, 466), Size(874, 402)]) {
    for (final isLive in [false, true]) {
      testWidgets('键盘弹出时${isLive ? '直播' : '点播'}的输入对话框不重叠 '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        await _setView(tester, size);
        tester.view.viewInsets = const FakeViewPadding(bottom: 200);
        await tester.pumpWidget(_app(CdnInputDialog(isLive: isLive)));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        // 说明文字最多三行时
        await tester.enterText(find.byType(TextField), 'https://a.example/ b');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final bottom = size.height - 200;
        final confirm = tester.getRect(find.widgetWithText(TextButton, '确定'));
        expect(confirm.bottom, lessThanOrEqualTo(bottom));
        // 输入框、说明和按钮都在可滚动的区域里，画不到「确定」上
        final scroll = tester.getRect(
          find
              .ancestor(
                of: find.byType(TextField),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        );
        expect(scroll.bottom, lessThanOrEqualTo(confirm.top));
        // 正在输入的那一行看得见
        final input = tester.getRect(find.byType(EditableText));
        expect(input.top, greaterThanOrEqualTo(scroll.top));
        expect(input.bottom, lessThanOrEqualTo(scroll.bottom));
        if (isLive) {
          await tester.ensureVisible(find.text('从节点列表选择'));
          await tester.pumpAndSettle();
          expect(
            tester.getRect(find.text('从节点列表选择')).bottom,
            lessThanOrEqualTo(confirm.top),
          );
        }
      });
    }
  }

  group('直播 CDN', () {
    const live = 'https://d1--cn-gotcha204.bilivideo.com';
    final results = <Object?>[];

    Future<void> open(WidgetTester tester, [String? initialValue]) async {
      results.clear();
      await _setView(tester, const Size(466, 678));
      await tester.pumpWidget(
        _app(
          CdnInputDialog(isLive: true, initialValue: initialValue),
          onResult: results.add,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('不合法时说明原因并禁用「确定」', (tester) async {
      await open(tester);
      // 留空表示恢复默认，可以确定
      expect(_confirmOf(tester), isNotNull);
      expect(_decorationOf(tester).errorText, isNull);

      await tester.enterText(find.byType(TextField), 'd1 cn.bilivideo.com');
      await tester.pump();
      expect(_decorationOf(tester).errorText, '地址里不能有空格');
      expect(_confirmOf(tester), isNull);
      // 键盘上的完成键也一样
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(results, isEmpty);

      await tester.enterText(find.byType(TextField), '$live/live-bvc/1.flv?a');
      await tester.pump();
      expect(_decorationOf(tester).errorText, isNull);
      expect(_decorationOf(tester).helperText, '将使用：$live');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(results, [live]);
    });

    testWidgets('以前存下的不合法的值，打开就提示，清空后可以恢复默认', (tester) async {
      await open(tester, 'https://live.bilibili.com/1');
      expect(_decorationOf(tester).errorText, contains('网页链接'));
      expect(_confirmOf(tester), isNull);

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(_decorationOf(tester).errorText, isNull);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(results, ['']);
    });

    test('保存和恢复默认', () async {
      await VideoUtils.applyLiveCdnUrl('d1--cn-gotcha204.bilivideo.com');
      expect(VideoUtils.liveCdnUrl, live);
      expect(Pref.liveCdnUrl, live);
      await VideoUtils.applyLiveCdnUrl('');
      expect(VideoUtils.liveCdnUrl, isNull);
      expect(GStorage.setting.containsKey(SettingBoxKey.liveCdnUrl), isFalse);
    });
  });

  testWidgets('节点对话框：用着内置选项时选中列表里对应的那一行', (tester) async {
    await _setView(tester, const Size(466, 678));
    VideoUtils.cdnService = CDNService.cosov;
    await tester.pumpWidget(_app(const CdnNodeDialog()));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final region = CdnNodeStore.regionOf(CDNService.cosov.host!)!;
    expect(find.text(CdnNodeStore.regionLabel(region)), findsOneWidget);
    final row = tester.widget<M3eOptionItem>(
      find.ancestor(
        of: find.text(CDNService.cosov.host!),
        matching: find.byType(M3eOptionItem),
      ),
    );
    expect(row.selected, isTrue);
    expect(find.text('${CDNService.cosov.desc}（内置选项）'), findsOneWidget);
    expect(
      tester
          .widgetList<M3eOptionItem>(find.byType(M3eOptionItem))
          .where((item) => item.selected),
      hasLength(1),
    );
  });

  testWidgets('节点对话框：合上横屏能看到「更新列表」', (tester) async {
    await _setView(tester, const Size(678, 466));
    VideoUtils.cdnService = CDNService.akamai;
    await tester.pumpWidget(_app(const CdnNodeDialog()));
    await tester.tap(find.text('open'));
    await tester.pump();
    // 节点表的 Future 是在 setUpAll 的真实 zone 里完成的，它的回调要让真实的
    // 事件循环跑一下才会执行
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('更新列表'), findsOneWidget);
    expect(
      tester.getRect(find.text('更新列表')).bottom,
      lessThanOrEqualTo(466),
    );
  });

  testWidgets('节点对话框：在地区菜单里换地区', (tester) async {
    await _setView(tester, const Size(466, 678));
    VideoUtils.customCDNUrl = _node;
    await tester.pumpWidget(_app(const CdnNodeDialog()));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text(_node), findsOneWidget);

    final nodes = CdnNodeStore.nodesOrNull!;
    final region = CdnNodeStore.sortedRegions(
      nodes,
    ).firstWhere((e) => e != CdnNodeStore.regionOf(_node));
    await tester.tap(find.byTooltip('选择地区'));
    await tester.pumpAndSettle();
    final item = find.text(CdnNodeStore.regionLabel(region));
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(find.text(CdnNodeStore.regionLabel(region)), findsOneWidget);
    expect(find.text(nodes[region]!.first), findsOneWidget);
    expect(find.text(_node), findsNothing);
  });

  group('选用前检查节点', () {
    const other = 'cn-sh-ct-01-06.bilivideo.com';
    const question = '这个节点现在连不上，仍要使用吗？';
    final results = <Object?>[];
    late _FakeAdapter adapter;

    setUp(() {
      results.clear();
      CdnSpeedTester.debugAdapter = adapter = _FakeAdapter();
      // 打开列表时停在上海
      VideoUtils.customCDNUrl = _node;
    });

    tearDown(() => CdnSpeedTester.debugAdapter = null);

    Future<void> open(WidgetTester tester, Widget dialog) async {
      await _setView(tester, const Size(466, 678));
      await tester.pumpWidget(_app(dialog, onResult: results.add));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    testWidgets('列表：连得上时直接选用', (tester) async {
      await open(tester, CdnNodeDialog(sample: _sample()));
      await tester.tap(find.text(other));
      await tester.pumpAndSettle();
      expect(adapter.hosts, [other]);
      expect(find.text(question), findsNothing);
      expect(results, [other]);
    });

    testWidgets('列表：连不上时先确认，取消后留在列表里', (tester) async {
      adapter.bad.add(other);
      await open(tester, CdnNodeDialog(sample: _sample()));
      await tester.tap(find.text(other));
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
      expect(find.textContaining('HTTP 403'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(results, isEmpty);
      expect(find.text(other), findsOneWidget);

      await tester.tap(find.text(other));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(results, [other]);
    });

    testWidgets('列表：检查期间改点别的节点，以后点的为准', (tester) async {
      adapter.bad.add(other);
      final hold = adapter.hold = Completer();
      final semantics = tester.ensureSemantics();
      await open(tester, CdnNodeDialog(sample: _sample()));
      await tester.tap(find.text(other));
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('正在检查节点')), findsOneWidget);
      await tester.tap(find.text(_node));
      await tester.pump();
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text(question), findsNothing);
      expect(results, [_node]);
      semantics.dispose();
    });

    testWidgets('列表：检查期间关掉对话框', (tester) async {
      final hold = adapter.hold = Completer();
      await open(tester, CdnNodeDialog(sample: _sample()));
      await tester.tap(find.text(other));
      await tester.pump();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      hold.complete();
      await tester.pumpAndSettle();
      expect(results, [null]);
      expect(find.text(question), findsNothing);
    });

    for (final reachable in [true, false]) {
      testWidgets('列表：检查期间打开地区菜单，不再选用'
          '${reachable ? '连得上' : '连不上'}的那个节点', (tester) async {
        if (!reachable) adapter.bad.add(other);
        final hold = adapter.hold = Completer();
        final semantics = tester.ensureSemantics();
        await open(tester, CdnNodeDialog(sample: _sample()));
        final region = CdnNodeStore.regionOf(other)!;
        await tester.runAsync(
          () => GStorage.localCache.put(LocalCacheKey.cdnNodeRegion, region),
        );
        await tester.tap(find.text(other));
        await tester.pump();
        await tester.tap(find.byTooltip('选择地区'));
        await tester.pump();
        expect(find.bySemanticsLabel(RegExp('正在检查节点')), findsNothing);
        await tester.pump(const Duration(milliseconds: 500));

        hold.complete();
        await tester.pumpAndSettle();
        // 菜单还开着，没有被当成对话框关掉
        final item = find.widgetWithText(
          PopupMenuItem<String>,
          CdnNodeStore.regionLabel(region),
        );
        expect(item, findsOneWidget);
        expect(find.text(question), findsNothing);
        expect(results, isEmpty);
        expect(GStorage.localCache.get(LocalCacheKey.cdnNodeRegion), region);

        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
        await tester.tap(find.text(other));
        await tester.pumpAndSettle();
        if (!reachable) {
          await tester.tap(find.text('确认'));
          await tester.pumpAndSettle();
        }
        expect(results, [other]);
        semantics.dispose();
      });

      // 关闭动画期间对话框的 State 还在
      testWidgets('列表：对话框正在关闭时查出${reachable ? '连得上' : '连不上'}，'
          '不影响下面的对话框', (tester) async {
        if (!reachable) adapter.bad.add(other);
        final hold = adapter.hold = Completer();
        await open(tester, CdnSelectDialog(sample: _sample()));
        await tester.tap(find.text('从节点列表选择'));
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        await tester.tap(find.text(other));
        await tester.pump();
        await tester.tapAt(const Offset(5, 5));
        await tester.pump(const Duration(milliseconds: 20));
        expect(find.byType(CdnNodeDialog), findsOneWidget);
        hold.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(CdnNodeDialog), findsNothing);
        expect(find.byType(CdnSelectDialog), findsOneWidget);
        expect(find.text(question), findsNothing);
        expect(results, isEmpty);
      });

      testWidgets('手动输入：对话框正在关闭时查出${reachable ? '连得上' : '连不上'}，'
          '不影响下面的对话框', (tester) async {
        if (!reachable) adapter.bad.add(other);
        final hold = adapter.hold = Completer();
        await open(tester, CdnSelectDialog(sample: _sample()));
        await tester.tap(find.text('手动输入'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), other);
        await tester.pump();
        await tester.tap(find.text('确定'));
        await tester.pump();
        expect(find.text('检查中…'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pump(const Duration(milliseconds: 20));
        expect(find.byType(CdnInputDialog), findsOneWidget);
        hold.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(CdnInputDialog), findsNothing);
        expect(find.byType(CdnSelectDialog), findsOneWidget);
        expect(find.text(question), findsNothing);
        expect(results, isEmpty);
      });
    }

    testWidgets('手动输入：打开期间暂停内置 CDN 测速，取消后接着测', (tester) async {
      await tester.runAsync(
        () => GStorage.setting.put(SettingBoxKey.cdnSpeedTest, true),
      );
      addTearDown(
        () => GStorage.setting.put(SettingBoxKey.cdnSpeedTest, false),
      );
      final hold = adapter.hold = Completer();
      await open(tester, CdnSelectDialog(sample: _sample()));
      expect(adapter.hosts, hasLength(1));

      await tester.tap(find.text('手动输入'));
      await tester.pumpAndSettle();
      hold.complete();
      await tester.pumpAndSettle();
      expect(adapter.hosts, hasLength(1));

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(adapter.hosts.length, greaterThan(CDNService.values.length));
      expect(find.text('测速中'), findsNothing);
    });

    testWidgets('列表：直播节点不检查', (tester) async {
      VideoUtils.liveCdnUrl = 'https://$_node';
      addTearDown(() => VideoUtils.liveCdnUrl = null);
      await open(tester, const CdnNodeDialog(isLive: true));
      await tester.tap(find.text(other));
      await tester.pumpAndSettle();
      expect(adapter.hosts, isEmpty);
      expect(results, [other]);
    });

    testWidgets('手动输入：连不上时先确认，取消后可以改', (tester) async {
      adapter.bad.add(other);
      await open(tester, CdnInputDialog(sample: _sample()));
      await tester.enterText(find.byType(TextField), other);
      await tester.pump();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(results, isEmpty);
      expect(_confirmOf(tester), isNotNull);

      await tester.enterText(find.byType(TextField), _node);
      await tester.pump();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(adapter.hosts, [other, _node]);
      expect(results, [_node]);
    });

    test('不检查内置选项的域名，也不检查换不上节点的地址', () async {
      final tester = CdnSpeedTester(sample: _sample());
      expect(await tester.probeNode(CDNService.ali.host!), isNull);
      tester.sample = VideoItem(
        id: 80,
        baseUrl: 'http://1.2.3.4:4483/upgcxcode/1.m4s?os=bcache',
        quality: VideoQuality.values.first,
      );
      expect(await tester.probeNode(other), isNull);
      expect(adapter.hosts, isEmpty);
      tester.dispose();
    });
  });

  group('保存 CDN 选择', () {
    setUp(() async {
      await GStorage.setting.delete(SettingBoxKey.customCDNUrl);
      await GStorage.setting.put(SettingBoxKey.CDNService, CDNService.ali.name);
    });

    bool hasStoredNode() =>
        GStorage.setting.containsKey(SettingBoxKey.customCDNUrl);

    test('普通节点存成自定义节点', () async {
      await VideoUtils.applyCustomCDNSelection('https://$_node/x');
      expect(VideoUtils.customCDNUrl, _node);
      expect(VideoUtils.activeCustomHost, _node);
      expect(GStorage.setting.get(SettingBoxKey.customCDNUrl), _node);
      expect(VideoUtils.cdnService, CDNService.ali);
    });

    test('内置选项的域名改用那个内置选项', () async {
      for (final service in CDNService.values) {
        final host = service.host;
        if (host == null) continue;
        await VideoUtils.applyCustomCDNSelection(_node);
        await VideoUtils.applyCustomCDNSelection('https://$host/upgcxcode/1');
        expect(VideoUtils.cdnService, service);
        expect(VideoUtils.customCDNUrl, isNull);
        expect(
          GStorage.setting.get(SettingBoxKey.CDNService),
          service.name,
        );
        expect(hasStoredNode(), isFalse);
      }
    });

    test('选内置 CDN 会清掉自定义节点', () async {
      await VideoUtils.applyCustomCDNSelection(_node);
      expect(
        await saveCdnSelectResult(const CdnBuiltinResult(CDNService.cos)),
        contains(CDNService.cos.desc),
      );
      expect(VideoUtils.cdnService, CDNService.cos);
      expect(VideoUtils.customCDNUrl, isNull);
      expect(GStorage.setting.get(SettingBoxKey.CDNService), 'cos');
      expect(hasStoredNode(), isFalse);
    });

    test('从列表选内置选项的域名时提示改用内置选项', () async {
      for (final service in [CDNService.ali, CDNService.akamai]) {
        expect(
          await saveCdnSelectResult(CdnCustomResult(service.host!)),
          '已改用内置的 ${service.desc}',
        );
        expect(VideoUtils.cdnService, service);
        expect(hasStoredNode(), isFalse);
      }
    });

    test('不合法的输入不改动设置', () async {
      await VideoUtils.applyCustomCDNSelection(_node);
      // debug 下用 assert 提醒调用方先校验
      await expectLater(
        VideoUtils.applyCustomCDNSelection('evil@example.com'),
        throwsA(isA<AssertionError>()),
      );
      expect(VideoUtils.customCDNUrl, _node);
      expect(GStorage.setting.get(SettingBoxKey.customCDNUrl), _node);
      expect(VideoUtils.cdnService, CDNService.ali);
    });

    test('启动时把存成自定义节点的内置域名改成内置选项', () async {
      for (final (stored, service) in [
        ('UPOS-HZ-MirrorAkam.Akamaized.net', CDNService.akamai),
        ('upos-sz-mirrorcosov.bilivideo.com', CDNService.cosov),
      ]) {
        await GStorage.setting.put(SettingBoxKey.customCDNUrl, stored);
        VideoUtils.customCDNUrl = Pref.customCDNUrl;
        await VideoUtils.migrateStoredAkamaiNode();
        expect(VideoUtils.cdnService, service);
        expect(VideoUtils.customCDNUrl, isNull);
        expect(VideoUtils.effectiveCdnDesc(), service.desc);
        expect(hasStoredNode(), isFalse);
      }
    });

    test('启动时其他节点保持不变', () async {
      await GStorage.setting.put(SettingBoxKey.customCDNUrl, _node);
      VideoUtils.customCDNUrl = Pref.customCDNUrl;
      await VideoUtils.migrateStoredAkamaiNode();
      expect(VideoUtils.cdnService, CDNService.ali);
      expect(VideoUtils.customCDNUrl, _node);
      expect(GStorage.setting.get(SettingBoxKey.customCDNUrl), _node);
    });
  });

  test('测速错误显示为中文短句', () {
    final req = RequestOptions(path: 'https://x');
    expect(
      CdnSpeedTester.describeError(
        DioException.badResponse(
          statusCode: 403,
          requestOptions: req,
          response: Response(requestOptions: req, statusCode: 403),
        ),
      ),
      'HTTP 403',
    );
    expect(
      CdnSpeedTester.describeError(
        DioException.connectionTimeout(
          timeout: const Duration(seconds: 1),
          requestOptions: req,
        ),
      ),
      '超时',
    );
    expect(
      CdnSpeedTester.describeError(
        DioException.connectionError(requestOptions: req, reason: 'x'),
      ),
      '连接失败',
    );
    expect(
      CdnSpeedTester.describeError(
        DioException(requestOptions: req, error: const SocketException('x')),
      ),
      '连接失败',
    );
  });
}

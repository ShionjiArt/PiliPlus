import 'dart:io';

import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/pages/setting/widgets/cdn_node_dialog.dart';
import 'package:PiliPlus/pages/setting/widgets/cdn_select_dialog.dart';
import 'package:PiliPlus/utils/cdn_node_store.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const _node = 'cn-sh-ct-01-01.bilivideo.com';

Widget _app(
  Widget dialog, {
  Brightness brightness = Brightness.light,
  void Function(Object?)? onResult,
}) => MaterialApp(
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('cdn_dialogs_test');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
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

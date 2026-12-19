import 'dart:io';

import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/pages/setting/widgets/cdn_node_dialog.dart';
import 'package:PiliPlus/pages/setting/widgets/cdn_select_dialog.dart';
import 'package:PiliPlus/utils/cdn_node_store.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const _node = 'cn-sh-ct-01-01.bilivideo.com';

Widget _app(Widget dialog, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => dialog,
              ),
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
    await _setView(tester, const Size(466, 678));
    await tester.pumpWidget(_app(const CdnSelectDialog()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动输入'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.keyboardType, TextInputType.url);
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);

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

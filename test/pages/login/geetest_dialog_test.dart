import 'dart:convert';
import 'dart:io' show Platform;

import 'package:PiliPlus/pages/login/geetest/geetest_webview_dialog.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    show
        InAppWebViewPlatform,
        PlatformInAppWebViewControllerCreationParams,
        PlatformInAppWebViewWidget;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 假的网页：[state] 是页面里脚本读到的状态
class _FakeWeb extends InAppWebViewPlatform {
  Map<String, Object?> state = {'host': ''};

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _FakeWidget(params, this);

  @override
  PlatformInAppWebViewController createPlatformInAppWebViewController(
    PlatformInAppWebViewControllerCreationParams params,
  ) => _FakeController(params, this);
}

class _FakeController extends PlatformInAppWebViewController {
  _FakeController(super.params, this.web) : super.implementation();

  final _FakeWeb web;

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async => source.contains('location.host,') ? jsonEncode(web.state) : null;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {}

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {}

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _FakeWidget extends PlatformInAppWebViewWidget {
  _FakeWidget(super.params, this.web) : super.implementation();

  final _FakeWeb web;
  bool _created = false;

  @override
  Widget build(BuildContext context) {
    if (!_created) {
      _created = true;
      final controller = _FakeController(
        const PlatformInAppWebViewControllerCreationParams(id: 0),
        web,
      );
      params.onWebViewCreated?.call(
        params.controllerFromPlatform?.call(controller) ?? controller,
      );
    }
    return const SizedBox.expand();
  }

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      throw UnimplementedError();

  @override
  void dispose() {}
}

// Linux 上弹窗用的是另一个网页组件，这几个测试只在 Mac 上跑
final _skip = Platform.isLinux;

void main() {
  late _FakeWeb web;
  setUp(() => InAppWebViewPlatform.instance = web = _FakeWeb());

  const loading = '正在加载验证码…';
  const failed = '验证码加载失败，请检查网络后重试';

  Future<Future<Map<String, dynamic>?>> open(WidgetTester tester) async {
    await tester.pumpWidget(
      GetMaterialApp(theme: ThemeData.dark(), home: const Scaffold()),
    );
    final res = GeetestWebviewDialog.geetest('gt', 'challenge');
    await tester.pump(const Duration(milliseconds: 300));
    return res;
  }

  testWidgets('一直加载不出来时提示失败，不会一直转圈', (tester) async {
    final res = await open(tester);
    expect(find.text(loading), findsOne);
    await tester.pump(const Duration(seconds: 13));
    expect(find.text(loading), findsNothing);
    expect(find.text(failed), findsOne);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(await res, isNull);
  }, skip: _skip);

  testWidgets('提示失败后又加载出来，照常验证', (tester) async {
    final res = await open(tester);
    await tester.pump(const Duration(seconds: 13));
    expect(find.text(failed), findsOne);

    web.state = {
      'host': 'passport.bilibili.com',
      'gt': {'step': 'ready'},
    };
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text(failed), findsNothing);

    web.state = {
      'host': 'passport.bilibili.com',
      'gt': {
        'step': 'success',
        'result': {'pass_token': 'token'},
      },
    };
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(await res, {'pass_token': 'token'});
  }, skip: _skip);

  testWidgets('正常加载时不提示失败；深色模式下关闭按钮在白底上看得清', (tester) async {
    web.state = {
      'host': 'passport.bilibili.com',
      'gt': {'step': 'ready'},
    };
    await open(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(loading), findsNothing);
    await tester.pump(const Duration(seconds: 13));
    expect(find.text(failed), findsNothing);

    final icon = tester.widget<RichText>(
      find.descendant(
        of: find.byIcon(Icons.close),
        matching: find.byType(RichText),
      ),
    );
    expect(icon.text.style!.color!.computeLuminance(), lessThan(0.2));

    // 点旁边关掉后没有留下定时器
    Get.back();
    await tester.pumpAndSettle();
  }, skip: _skip);
}

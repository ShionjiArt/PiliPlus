import 'dart:async';

import 'package:PiliPlus/pages/dlna/view.dart';
import 'package:PiliPlus/utils/dlna_searcher.dart';
import 'package:dlna_dart/dlna.dart';
import 'package:dlna_dart/xmlParser.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 不发网络请求的电视，记下收到的指令
class _FakeDevice extends DLNADevice {
  _FakeDevice(String name)
    : super(DeviceInfo('http://$name/', '', name, const []));

  final calls = <String>[];

  /// 不为 null 时，setUrl 等它完成
  Completer<void>? hold;
  bool fail = false;

  @override
  Future<String> setUrl(
    String url, {
    String title = '',
    PlayType type = VideoMime.any,
  }) async {
    calls.add('setUrl');
    await hold?.future;
    if (fail) throw TimeoutException('no answer');
    return '';
  }

  @override
  Future<String> play() async {
    calls.add('play');
    return '';
  }

  /// 电视关机后没有控制地址时，会同步抛出异常
  @override
  Future<String> pause() {
    calls.add('pause');
    throw Exception('not found controlURL');
  }
}

class _FakeSearcher extends DlnaSearcher {
  _FakeSearcher(this.devices);

  final List<_FakeDevice> devices;
  DeviceManager? _manager;

  @override
  Future<DeviceManager> start() async {
    final manager = _manager = DeviceManager();
    // 页面开始监听之后才发
    Timer.run(() {
      if (manager.devices.isClosed) return;
      manager.devices.add({
        for (final device in devices) device.info.URLBase: device,
      });
    });
    return manager;
  }

  @override
  void stop() {
    _manager?.dispose();
    _manager = null;
  }
}

void main() {
  late _FakeDevice a;
  late _FakeDevice b;

  setUp(() {
    a = _FakeDevice('TV A');
    b = _FakeDevice('TV B');
    Get.parameters = {'url': 'https://example.com/video.mp4'};
  });

  Future<void> showDevices(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: FlutterSmartDialog.init(),
        home: DLNAPage(searcher: _FakeSearcher([a, b])),
      ),
    );
    await showDevices(tester);
  }

  /// 关掉页面，等搜索和提示的定时器结束
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Finder tile(_FakeDevice device) =>
      find.widgetWithText(ListTile, device.info.friendlyName);

  Future<void> tap(WidgetTester tester, _FakeDevice device) async {
    await tester.tap(tile(device));
    await tester.pump();
    await tester.pump();
  }

  bool isSelected(WidgetTester tester, _FakeDevice device) =>
      (tester.widget<ListTile>(tile(device)).title! as Text).style != null;

  testWidgets('投屏失败时提示，取消选中，可以再点', (tester) async {
    await pump(tester);
    a.fail = true;
    await tap(tester, a);
    expect(a.calls, ['setUrl']);
    expect(isSelected(tester, a), isFalse);
    expect(find.text('投屏失败'), findsOneWidget);

    a.fail = false;
    await tap(tester, a);
    expect(a.calls, ['setUrl', 'setUrl', 'play']);
    expect(isSelected(tester, a), isTrue);
    await close(tester);
  });

  testWidgets('投屏成功后再点同一台会重投，等待响应时不会重复投', (tester) async {
    await pump(tester);
    final hold = a.hold = Completer();
    await tap(tester, a);
    await tap(tester, a);
    expect(a.calls, ['setUrl']);

    hold.complete();
    await tester.pump();
    expect(a.calls, ['setUrl', 'play']);
    await tap(tester, a);
    expect(a.calls, ['setUrl', 'play', 'setUrl', 'play']);
    await close(tester);
  });

  testWidgets('改投另一台后，前一台迟到的响应不起作用', (tester) async {
    await pump(tester);
    final hold = a.hold = Completer();
    await tap(tester, a);
    await tap(tester, b);
    // 前一台暂停失败不影响这一台
    expect(a.calls, ['setUrl', 'pause']);
    expect(b.calls, ['setUrl', 'play']);

    a.fail = true;
    hold.complete();
    await tester.pump();
    await tester.pump();
    expect(a.calls, ['setUrl', 'pause']);
    expect(isSelected(tester, b), isTrue);
    expect(find.text('投屏失败'), findsNothing);
    await close(tester);
  });

  testWidgets('刷新后不再标记上次的设备', (tester) async {
    await pump(tester);
    await tap(tester, a);
    expect(isSelected(tester, a), isTrue);

    // 搜索 20 秒后停止，这时才能刷新
    await tester.pump(const Duration(seconds: 20));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.refresh));
    await showDevices(tester);
    expect(isSelected(tester, a), isFalse);
    await close(tester);
  });

  testWidgets('等待响应时离开页面，投屏照常进行', (tester) async {
    await pump(tester);
    final holdA = a.hold = Completer();
    await tap(tester, a);
    await tester.pumpWidget(const SizedBox());
    holdA.complete();
    await tester.pump();
    expect(a.calls, ['setUrl', 'play']);
    await close(tester);
  });
}

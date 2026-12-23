import 'dart:io';

import 'package:PiliPlus/common/widgets/flutter/text_field/text_field.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/stream.dart';
import 'package:PiliPlus/pages/live_room/controller.dart';
import 'package:PiliPlus/pages/live_room/send_danmaku/view.dart';
import 'package:PiliPlus/pages/live_room/widgets/header_control.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart' hide TextField;
import 'package:media_kit/media_kit.dart' show NativePlayer;

/// 合上手机时：竖状态栏在右边，隐藏后安全区仍是 84
const _portrait = Size(466, 678);
const _landscape = Size(678, 466);
const _padding = FakeViewPadding(right: 84, bottom: 21);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('full_screen_sheets_test');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  tearDown(() => IOSNativeTabBar.verticalBarHidden.value = false);

  Future<void> pump(WidgetTester tester, Size size, Widget child) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = _padding
      ..viewPadding = _padding;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: child));
    await tester.pumpAndSettle();
  }

  group('发弹幕面板', () {
    Future<void> open(WidgetTester tester, Size size) => pump(
      tester,
      size,
      Material(
        type: .transparency,
        child: LiveSendDmPanel(
          autofocus: false,
          liveRoomController: _LiveController(),
        ),
      ),
    );

    Rect panel(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byType(LiveSendDmPanel),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );

    testWidgets('竖状态栏隐藏时铺满它的位置', (tester) async {
      IOSNativeTabBar.verticalBarHidden.value = true;
      await open(tester, _portrait);
      expect(panel(tester).left, 0);
      expect(panel(tester).right, _portrait.width);
    });

    testWidgets('横屏隐藏时在整个屏幕里居中', (tester) async {
      IOSNativeTabBar.verticalBarHidden.value = true;
      await open(tester, _landscape);
      expect(panel(tester).width, 640);
      expect(panel(tester).center.dx, _landscape.width / 2);
    });

    testWidgets('竖状态栏显示时让开它，隐藏与否变化时输入框不重建', (tester) async {
      await open(tester, _portrait);
      expect(panel(tester).right, _portrait.width - 84);
      final state = tester.state(find.byType(RichTextField));

      IOSNativeTabBar.verticalBarHidden.value = true;
      await tester.pumpAndSettle();
      expect(panel(tester).right, _portrait.width);
      expect(tester.state(find.byType(RichTextField)), same(state));
    });
  });

  group('切换路线弹窗', () {
    Future<Rect> open(WidgetTester tester) async {
      final toolbarAnimCtr = AnimationController(vsync: tester);
      addTearDown(toolbarAnimCtr.dispose);
      await pump(
        tester,
        _portrait,
        Material(
          child: LiveHeaderControl(
            title: null,
            upName: null,
            isPortrait: true,
            onlineWidget: const SizedBox.shrink(),
            onPlayAudio: () {},
            onSendDanmaku: () {},
            liveController: _LiveController(),
            toolbarAnimCtr: toolbarAnimCtr,
            plPlayerController: _PlayerController(),
          ),
        ),
      );
      await tester.tap(find.byType(PopupMenuButton<dynamic>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换路线'));
      await tester.pumpAndSettle();
      return tester.getRect(find.byType(BottomSheet));
    }

    testWidgets('竖状态栏隐藏时铺满它的位置，内容也不再偏向一侧', (tester) async {
      IOSNativeTabBar.verticalBarHidden.value = true;
      final rect = await open(tester);
      expect(rect.left, 0);
      expect(rect.right, _portrait.width);
      expect(tester.getRect(find.byType(ListTile).first).right, rect.right);
    });

    testWidgets('竖状态栏显示时让开它', (tester) async {
      final rect = await open(tester);
      expect(rect.left, 0);
      expect(rect.right, _portrait.width - 84);
    });
  });
}

class _LiveController extends Fake implements LiveRoomController {
  @override
  int roomId = 1;

  @override
  bool get isMainLogin => false;

  @override
  final title = '直播'.obs;

  @override
  List<Stream> stream = [
    Stream(protocolName: 'http_stream', format: []),
    Stream(protocolName: 'http_hls', format: []),
  ];

  @override
  int streamIndex = 0;

  @override
  int formatIndex = 0;

  @override
  int codecIndex = 0;

  @override
  int liveUrlIndex = 0;
}

class _PlayerController extends Fake implements PlPlayerController {
  @override
  bool get horizontalScreen => false;

  @override
  bool get isDesktopPip => false;

  @override
  final isFullScreen = false.obs;

  @override
  final isAlwaysOnTop = false.obs;

  @override
  final showControls = true.obs;

  @override
  final controlsLock = false.obs;

  @override
  final onlyPlayAudio = false.obs;

  @override
  final continuePlayInBackground = false.obs;

  @override
  final NativePlayer videoPlayerController = _Player();
}

class _Player extends Fake implements NativePlayer {}

import 'dart:io';

import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/utils/ios/foldable_helper.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

const _outer = Size(466, 678);
const _outerLandscape = Size(678, 466);
const _inner = Size(669, 951);

/// 按朝向事件和窗口尺寸变化的先后，检查播放器自动进出全屏和写的方向锁。
/// 测试跑在 macOS 上，进出全屏本身不改方向，只看 [PlPlayerController.isFullScreen]
void main() {
  late Directory dir;
  late PlPlayerController player;

  /// 发给系统的方向锁
  final locks = <List<String>>[];

  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('player_orientation_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          locks.add([
            for (final e in call.arguments as List)
              (e as String).replaceFirst('DeviceOrientation.', ''),
          ]);
        }
        return null;
      },
    );
  });

  tearDownAll(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    await Hive.close();
    await dir.delete(recursive: true);
  });

  void resize(Size size) {
    binding.platformDispatcher.views.first
      ..devicePixelRatio = 1
      ..physicalSize = size;
    IOSFoldableHelper.onMetricsChanged();
  }

  Future<void> rotate(DeviceOrientation orientation) {
    player.onOrientationChanged((orientation: orientation, isAutoRotate: null));
    return pumpEventQueue();
  }

  setUp(() async {
    await GStorage.setting.clear();
    IOSFoldableHelper.debugIsIPhone = true;
    IOSFoldableHelper.debugResetFold();
    Get.routing.current = '/videoV';
    player = PlPlayerController.getInstance();
    resize(_outer);
    portraitUpMode();
    locks.clear();
  });

  tearDown(() {
    IOSFoldableHelper.debugIsIPhone = false;
    IOSFoldableHelper.debugResetFold();
    binding.platformDispatcher.views.first.reset();
  });

  // PlPlayerController 是单例，且 isManualFS 默认为 true
  Future<void> leaveFullScreen() => player.triggerFullScreen(status: false);

  group('合上或直板 iPhone', () {
    test('横过来立刻进全屏，竖起来退出', () async {
      player.onOrientationChanged(
        (orientation: DeviceOrientation.landscapeLeft, isAutoRotate: null),
      );
      // 不等计时器：直板 iPhone 不能加延迟
      await pumpEventQueue();
      expect(player.isFullScreen.value, isTrue);
      expect(player.isManualFS, isFalse);

      await rotate(DeviceOrientation.portraitUp);
      expect(player.isFullScreen.value, isFalse);

      await rotate(DeviceOrientation.landscapeRight);
      expect(player.isFullScreen.value, isTrue);
      await leaveFullScreen();
    });

    test('手动进的全屏竖起来不退出', () async {
      await player.triggerFullScreen();
      await rotate(DeviceOrientation.portraitUp);
      expect(player.isFullScreen.value, isTrue);
      await leaveFullScreen();
    });

    test('倒着拿不写倒置的锁', () async {
      await GStorage.setting.putAll({
        SettingBoxKey.foldableAutoHorizontal: false,
        SettingBoxKey.horizontalScreen: true,
      });
      await rotate(DeviceOrientation.portraitDown);
      expect(locks, isEmpty);

      // iPad 支持倒置
      IOSFoldableHelper.debugIsIPhone = false;
      await rotate(DeviceOrientation.portraitDown);
      expect(locks, [
        ['portraitDown'],
      ]);
    });
  });

  group('视频页被别的页面盖住', () {
    test('横过来不进全屏，回来后照常', () async {
      Get.routing.current = '/member';
      await rotate(DeviceOrientation.landscapeLeft);
      expect(player.isFullScreen.value, isFalse);
      expect(locks, isEmpty);

      Get.routing.current = '/liveRoom';
      await rotate(DeviceOrientation.landscapeRight);
      expect(player.isFullScreen.value, isTrue);
      await leaveFullScreen();
    });

    test('横屏适配开启时，眼前的页面仍跟着手机转', () async {
      IOSFoldableHelper.debugIsIPhone = false;
      await GStorage.setting.put(SettingBoxKey.horizontalScreen, true);
      Get.routing.current = '/member';
      await rotate(DeviceOrientation.landscapeLeft);
      expect(player.isFullScreen.value, isFalse);
      expect(locks, [
        ['landscapeLeft'],
      ]);
    });
  });

  group('展开', () {
    test('转手机不进全屏，也不写单一方向的锁', () async {
      resize(_inner);
      expect(locks, hasLength(1));
      expect(locks.single, hasLength(4));

      for (final e in DeviceOrientation.values) {
        await rotate(e);
      }
      expect(player.isFullScreen.value, isFalse);
      expect(locks, hasLength(1));
    });

    test('「开启」时放开合上时留下的锁', () async {
      await GStorage.setting.putAll({
        SettingBoxKey.foldableAutoHorizontal: false,
        SettingBoxKey.horizontalScreen: true,
      });
      resize(_inner);
      await rotate(DeviceOrientation.landscapeLeft);
      expect(player.isFullScreen.value, isFalse);
      expect(locks.single, hasLength(4));
    });

    test('朝向事件比尺寸变化先到：退出刚自动进的全屏', () async {
      await rotate(DeviceOrientation.landscapeLeft);
      expect(player.isFullScreen.value, isTrue);

      resize(_inner);
      await pumpEventQueue();
      expect(player.isFullScreen.value, isFalse);
      // 之后的事件也不再进
      await rotate(DeviceOrientation.landscapeRight);
      expect(player.isFullScreen.value, isFalse);
    });

    test('手动进的全屏不受开合影响', () async {
      await player.triggerFullScreen();
      resize(_inner);
      await pumpEventQueue();
      expect(player.isFullScreen.value, isTrue);
      resize(_outerLandscape);
      await pumpEventQueue();
      expect(player.isFullScreen.value, isTrue);
      expect(IOSFoldableHelper.consumePendingOrientation(), isTrue);
      await leaveFullScreen();
    });

    test('「关闭」时稳定后转手机仍会进全屏', () async {
      await GStorage.setting.putAll({
        SettingBoxKey.foldableAutoHorizontal: false,
        SettingBoxKey.horizontalScreen: false,
      });
      resize(_inner);
      await rotate(DeviceOrientation.landscapeLeft);
      expect(player.isFullScreen.value, isFalse, reason: '刚展开');

      IOSFoldableHelper.debugResetFold();
      await rotate(DeviceOrientation.landscapeRight);
      expect(player.isFullScreen.value, isTrue);
      await leaveFullScreen();
    });
  });

  group('侧着拿合上', () {
    test('只锁回竖屏，再转一次手机才进全屏', () async {
      resize(_inner);
      locks.clear();

      resize(_outerLandscape);
      expect(locks, [
        ['portraitUp'],
      ]);
      // 合上后 0.2 秒、0.6 秒各来一次
      await rotate(DeviceOrientation.landscapeLeft);
      await rotate(DeviceOrientation.landscapeRight);
      expect(player.isFullScreen.value, isFalse);
      expect(locks, hasLength(1));

      // 过了开合的时间，用户竖起来再横过来
      IOSFoldableHelper.debugResetFold();
      await rotate(DeviceOrientation.portraitUp);
      await rotate(DeviceOrientation.landscapeLeft);
      expect(player.isFullScreen.value, isTrue);
      await leaveFullScreen();
    });

    test('只有刚开合的一小段时间算开合', () async {
      resize(_inner);
      expect(IOSFoldableHelper.isFoldSettling, isTrue);
      await Future<void>.delayed(
        IOSFoldableHelper.foldSettleDuration + const Duration(milliseconds: 50),
      );
      expect(IOSFoldableHelper.isFoldSettling, isFalse);
    });
  });

  test('直板 iPhone 永远不算刚开合', () {
    resize(_outerLandscape);
    resize(_outer);
    expect(IOSFoldableHelper.isFoldSettling, isFalse);
  });
}

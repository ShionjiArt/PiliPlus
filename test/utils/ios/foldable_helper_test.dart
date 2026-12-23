import 'dart:io';

import 'package:PiliPlus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:PiliPlus/utils/ios/foldable_helper.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory dir;
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('foldable_helper_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() async {
    await GStorage.setting.clear();
    IOSFoldableHelper.debugIsIPhone = true;
    IOSFoldableHelper.debugResetFold();
  });

  tearDown(() {
    IOSFoldableHelper.debugIsIPhone = false;
    IOSFoldableHelper.debugResetFold();
    binding.platformDispatcher.views.first.reset();
  });

  void resize(double width, double height) {
    binding.platformDispatcher.views.first
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, height);
    IOSFoldableHelper.onMetricsChanged();
  }

  test('uses automatic mode on a new install', () {
    expect(IOSFoldableHelper.isAuto, isTrue);
  });

  test(
    'keeps 横屏适配 on for a user who enabled it before automatic mode',
    () async {
      await GStorage.setting.put(SettingBoxKey.horizontalScreen, true);

      expect(IOSFoldableHelper.isAuto, isFalse);
      expect(Pref.horizontalScreen, isTrue);
    },
  );

  test('uses automatic mode when the old switch was off', () async {
    await GStorage.setting.put(SettingBoxKey.horizontalScreen, false);

    expect(IOSFoldableHelper.isAuto, isTrue);
  });

  test('a choice made in settings wins over the old switch', () async {
    await GStorage.setting.putAll({
      SettingBoxKey.horizontalScreen: true,
      SettingBoxKey.foldableAutoHorizontal: true,
    });

    expect(IOSFoldableHelper.isAuto, isTrue);
  });

  test('is never automatic on other devices', () {
    IOSFoldableHelper.debugIsIPhone = false;

    expect(IOSFoldableHelper.isAuto, isFalse);
  });

  group('settings written on a tablet', () {
    /// What the original app writes by itself on a tablet-sized screen.
    Future<void> restoreTabletBackup() => GStorage.setting.putAll({
      SettingBoxKey.horizontalScreen: true,
      SettingBoxKey.fullScreenMode: FullScreenMode.none.index,
    });

    test('go back to automatic once the phone unfolds', () async {
      await restoreTabletBackup();
      resize(466, 678);
      expect(IOSFoldableHelper.isAuto, isFalse, reason: 'any iPhone so far');

      resize(669, 951);
      expect(IOSFoldableHelper.isAuto, isTrue);
      expect(Pref.horizontalScreen, isTrue);
      expect(Pref.fullScreenMode, FullScreenMode.auto);

      resize(466, 678);
      expect(Pref.horizontalScreen, isFalse);
    });

    test('go back to automatic when imported while unfolded', () async {
      resize(669, 951);
      await restoreTabletBackup();

      resize(466, 678);
      expect(IOSFoldableHelper.isAuto, isTrue);
      expect(Pref.horizontalScreen, isFalse);
      expect(Pref.fullScreenMode, FullScreenMode.auto);
    });

    test('keep another fullscreen orientation', () async {
      await restoreTabletBackup();
      await GStorage.setting.put(
        SettingBoxKey.fullScreenMode,
        FullScreenMode.horizontal.index,
      );
      resize(669, 951);
      expect(IOSFoldableHelper.isAuto, isTrue);
      expect(Pref.fullScreenMode, FullScreenMode.horizontal);
    });

    test('do not override a choice made in settings', () async {
      await restoreTabletBackup();
      await GStorage.setting.put(SettingBoxKey.foldableAutoHorizontal, false);
      resize(466, 678);
      resize(669, 951);
      expect(IOSFoldableHelper.isAuto, isFalse);
      expect(Pref.fullScreenMode, FullScreenMode.none);
    });

    test('stay as they are on other iPhones and on iPads', () async {
      await restoreTabletBackup();
      resize(440, 956);
      resize(956, 440);
      expect(IOSFoldableHelper.isAuto, isFalse);
      expect(Pref.fullScreenMode, FullScreenMode.none);

      IOSFoldableHelper.debugIsIPhone = false;
      IOSFoldableHelper.debugResetFold();
      resize(1024, 1366);
      expect(
        GStorage.setting.get(SettingBoxKey.foldableAutoHorizontal),
        isNull,
      );
      expect(Pref.fullScreenMode, FullScreenMode.none);
    });
  });
}

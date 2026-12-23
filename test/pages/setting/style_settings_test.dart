import 'dart:io';

import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/pages/setting/models/model.dart';
import 'package:PiliPlus/pages/setting/models/style_settings.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

class _MainController extends GetxController implements MainController {
  @override
  bool useNativeTabBar = false;

  @override
  bool nativeTabBarTakesOver = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 只作用于 Flutter 底栏和侧边栏的设置
const _navKeys = {
  SettingBoxKey.hideSideBarLabel,
  SettingBoxKey.optTabletNav,
  SettingBoxKey.enableMYBar,
  SettingBoxKey.floatingNavBar,
  SettingBoxKey.hideBottomBar,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late _MainController mainController;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('style_settings_test');
    // Linux 上多一项「使用SSD」，要读这个目录
    appSupportDirPath = tempDir.path;
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    mainController = _MainController();
    Get.put<MainController>(mainController);
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Set<String> switchKeys() =>
      styleSettings.whereType<SwitchModel>().map((e) => e.setKey).toSet();

  test('系统标签栏接管导航时不显示只作用于底栏、侧边栏的设置', () {
    mainController
      ..nativeTabBarTakesOver = true
      ..useNativeTabBar = true;
    final keys = switchKeys();
    expect(keys.intersection(_navKeys), isEmpty);
    // 仍然有用的设置还在
    expect(
      keys,
      containsAll([
        SettingBoxKey.useSideBar,
        SettingBoxKey.mainTabBarView,
        SettingBoxKey.hideTopBar,
      ]),
    );
    expect(styleSettings.map((e) => e.title), contains('顶/底栏收起类型'));
  });

  test('原生标签栏没挂上、退回 Flutter 底栏时照常显示', () {
    mainController
      ..nativeTabBarTakesOver = true
      ..useNativeTabBar = false;
    expect(switchKeys(), containsAll(_navKeys));
  });
}

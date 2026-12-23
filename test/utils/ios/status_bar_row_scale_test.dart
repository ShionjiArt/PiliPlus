import 'dart:io';

import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('status_bar_row_scale_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  // iPhone Duo 展开竖屏时原生层发来的值（原生 pt）
  const nativeRegion = {
    'height': 59.0,
    'top': 8.0,
    'left': 24.0,
    'right': 150.0,
    'extent': 44.0,
    'center': 30.0,
    'minTop': 4.0,
  };

  setUp(
    () => IOSNativeTabBar.safeArea.value = const EdgeInsets.only(top: 59),
  );

  tearDown(() {
    IOSNativeTabBar.safeArea.value = null;
    IOSNativeTabBar.setTopBarRegion(null);
  });

  /// 界面缩放为 [uiScale] 时标题栏放进状态栏那一行的位置。组件和 MyApp 一样，
  /// 尺寸也除以缩放；安全区和这一行的位置都来自原生层
  Future<EdgeInsets?> rowPadding(
    WidgetTester tester,
    Size window,
    double uiScale,
  ) async {
    tester.view
      ..physicalSize = window
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    EdgeInsets? result;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: window / uiScale),
        child: TopBarRegionScope(
          child: NativeSafeArea(
            scale: uiScale,
            child: Builder(
              builder: (context) {
                result = IOSNativeTabBar.statusBarRowPadding(context, 56);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return result;
  }

  // 写文件是真的异步操作，在测试的假时钟里等不到它完成
  Future<void> setScale(WidgetTester tester, double uiScale) => tester.runAsync(
    () => GStorage.setting.put(SettingBoxKey.uiScale, uiScale),
  );

  // 和 IOSFoldableHelper.isUnfolded 一样按实际尺寸判断，不受界面缩放影响
  for (final uiScale in [0.7, 1.0, 1.2]) {
    testWidgets('界面缩放 $uiScale：展开竖屏时标题栏放进状态栏那一行，合上时不放', (
      tester,
    ) async {
      await setScale(tester, uiScale);
      IOSNativeTabBar.setTopBarRegion(nativeRegion);
      expect(
        await rowPadding(tester, const Size(626, 890), uiScale),
        isNotNull,
      );
      expect(await rowPadding(tester, const Size(890, 626), uiScale), isNull);
      expect(await rowPadding(tester, const Size(466, 678), uiScale), isNull);
    });
  }

  // 改缩放时原生 pt 没变，原生层不会重发
  testWidgets('展开竖屏时直接改界面缩放，标题栏仍在状态栏那一行，让开同样的宽度', (
    tester,
  ) async {
    await setScale(tester, 1);
    IOSNativeTabBar.setTopBarRegion(nativeRegion);
    for (final uiScale in [1.0, 1.2, 0.8, 1.0]) {
      await setScale(tester, uiScale);
      final padding = await rowPadding(tester, const Size(626, 890), uiScale);
      expect(padding, isNotNull, reason: '缩放 $uiScale');
      expect(padding!.right * uiScale, moreOrLessEquals(150));
      expect(padding.left * uiScale, moreOrLessEquals(24));
    }
  });

  testWidgets('改界面缩放时如果已经没有这一行，不会把旧的位置写回来', (tester) async {
    await setScale(tester, 1);
    IOSNativeTabBar.setTopBarRegion(nativeRegion);
    IOSNativeTabBar.setTopBarRegion(null);
    await setScale(tester, 1.2);
    expect(await rowPadding(tester, const Size(626, 890), 1.2), isNull);
    expect(IOSNativeTabBar.topBarRegion.value, isNull);
  });
}

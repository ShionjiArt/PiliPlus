import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(() => IOSNativeTabBar.topBarRegion.value = null);

  /// 界面缩放为 [uiScale] 时标题栏放进状态栏那一行的位置，尺寸和 MyApp 一样
  /// 除以缩放
  Future<EdgeInsets?> rowPadding(
    WidgetTester tester,
    Size window,
    double uiScale,
  ) async {
    tester.view
      ..physicalSize = window
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    IOSNativeTabBar.topBarRegion.value = TopBarRegion(
      height: 59 / uiScale,
      padding: EdgeInsets.zero,
      extent: 44 / uiScale,
      center: 30 / uiScale,
      minTop: 0,
    );
    EdgeInsets? result;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: window / uiScale,
          padding: EdgeInsets.only(top: 59 / uiScale),
        ),
        child: TopBarRegionScope(
          child: Builder(
            builder: (context) {
              result = IOSNativeTabBar.statusBarRowPadding(context, 56);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return result;
  }

  // 和 IOSFoldableHelper.isUnfolded 一样按实际尺寸判断，不受界面缩放影响
  for (final uiScale in [0.7, 1.0, 1.2]) {
    testWidgets('界面缩放 $uiScale：展开竖屏时标题栏放进状态栏那一行，合上时不放', (
      tester,
    ) async {
      expect(
        await rowPadding(tester, const Size(626, 890), uiScale),
        isNotNull,
      );
      expect(await rowPadding(tester, const Size(890, 626), uiScale), isNull);
      expect(await rowPadding(tester, const Size(466, 678), uiScale), isNull);
    });
  }
}

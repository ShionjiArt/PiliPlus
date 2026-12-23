import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const box = Key('box');

  /// 和播放器全屏时的锁定按钮一样：贴左边，可以铺到竖状态栏上
  Widget page({bool left = true, bool right = false}) => MediaQuery(
    data: const MediaQueryData(size: Size(800, 400)),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: NativeSafeArea(
        scale: 1,
        child: Row(
          children: [
            Expanded(
              child: ViewSafeArea.only(
                left: left,
                right: right,
                overVerticalBar: true,
                child: const Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(key: box, width: 40, height: 40),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  double boxLeft(WidgetTester tester) => tester.getTopLeft(find.byKey(box)).dx;

  tearDown(() => IOSNativeTabBar.safeArea.value = null);

  testWidgets('sits over the vertical status bar on the left', (tester) async {
    IOSNativeTabBar.safeArea.value = const EdgeInsets.only(left: 84);
    await tester.pumpWidget(page());

    expect(boxLeft(tester), 0);
  });

  testWidgets('keeps clear of the Dynamic Island on a normal iPhone', (
    tester,
  ) async {
    IOSNativeTabBar.safeArea.value = const EdgeInsets.only(left: 62);
    await tester.pumpWidget(page());

    expect(boxLeft(tester), 62);
  });

  testWidgets('follows the inset when folding or rotating', (tester) async {
    IOSNativeTabBar.safeArea.value = const EdgeInsets.only(left: 62);
    await tester.pumpWidget(page());
    expect(boxLeft(tester), 62);

    IOSNativeTabBar.safeArea.value = const EdgeInsets.only(left: 84);
    await tester.pump();
    expect(boxLeft(tester), 0);

    IOSNativeTabBar.safeArea.value = EdgeInsets.zero;
    await tester.pump();
    expect(boxLeft(tester), 0);
  });

  testWidgets('sits over the vertical status bar on the right', (
    tester,
  ) async {
    IOSNativeTabBar.safeArea.value = const EdgeInsets.only(right: 84);
    await tester.pumpWidget(page(left: false, right: true));

    expect(
      tester
          .widget<Padding>(
            find.descendant(
              of: find.byType(ViewSafeArea),
              matching: find.byType(Padding),
            ),
          )
          .padding,
      EdgeInsets.zero,
    );
  });

  /// 和播放器底部那一排按钮一样：左右都让开，但竖状态栏那一侧不让开
  testWidgets('horizontal leaves out only the vertical status bar', (
    tester,
  ) async {
    IOSNativeTabBar.safeArea.value = const EdgeInsets.only(left: 62, right: 84);
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(800, 400)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: NativeSafeArea(
            scale: 1,
            child: ViewSafeArea.horizontal(
              minLeft: 8,
              minRight: 8,
              overVerticalBar: true,
              child: SizedBox.expand(),
            ),
          ),
        ),
      ),
    );

    expect(
      tester
          .widget<Padding>(
            find.descendant(
              of: find.byType(ViewSafeArea),
              matching: find.byType(Padding),
            ),
          )
          .padding,
      const EdgeInsets.only(left: 70, right: 8),
    );
  });

  group('a widget at the bottom edge', () {
    /// 进度条右边让开的宽度
    late double progressInset;

    Widget bottomRow({bool avoidBottomCamera = true}) => Builder(
      builder: (context) {
        progressInset = ViewSafeArea.bottomCameraInset(context);
        return ViewSafeArea.horizontal(
          overVerticalBar: true,
          avoidBottomCamera: avoidBottomCamera,
          child: const SizedBox.expand(),
        );
      },
    );

    // 每次用同一个实例，只有它依赖的 MediaQuery 变了才会重建
    final row = bottomRow();

    /// 和播放器底部那一排按钮一样，返回按钮两边让开的宽度
    Future<EdgeInsets> pump(
      WidgetTester tester, {
      required Size size,
      required EdgeInsets insets,
      double scale = 1,
      Widget? child,
    }) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = size * 3;
      addTearDown(tester.view.reset);
      IOSNativeTabBar.safeArea.value = insets;

      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: size / scale),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: NativeSafeArea(scale: scale, child: child ?? row),
          ),
        ),
      );
      final padding = tester.widget<Padding>(
        find.descendant(
          of: find.byType(ViewSafeArea),
          matching: find.byType(Padding),
        ),
      );
      return padding.padding as EdgeInsets;
    }

    const outerPortrait = Size(466, 678);
    const outerLandscape = Size(678, 466);
    const innerLandscape = Size(890, 626);
    const barOnRight = EdgeInsets.only(right: 84);
    const barOnLeft = EdgeInsets.only(left: 84);

    testWidgets('keeps clear of the camera below a bar on the right', (
      tester,
    ) async {
      final buttons = await pump(
        tester,
        size: outerLandscape,
        insets: barOnRight,
      );
      expect(buttons, barOnRight);
      expect(progressInset, 84);
    });

    testWidgets('sits over the bar when the camera is at its top', (
      tester,
    ) async {
      for (final (size, insets) in [
        (outerLandscape, barOnLeft),
        (outerPortrait, barOnRight),
        (innerLandscape, barOnRight),
        (innerLandscape, barOnLeft),
      ]) {
        final buttons = await pump(tester, size: size, insets: insets);
        expect(buttons, EdgeInsets.zero, reason: '$size $insets');
        expect(progressInset, 0, reason: '$size $insets');
      }
    });

    testWidgets('follows turning to landscape with the same insets', (
      tester,
    ) async {
      await pump(tester, size: outerPortrait, insets: barOnRight);
      expect(progressInset, 0);

      var buttons = await pump(
        tester,
        size: outerLandscape,
        insets: barOnRight,
      );
      expect(buttons, barOnRight);
      expect(progressInset, 84);

      buttons = await pump(tester, size: outerLandscape, insets: barOnLeft);
      expect(buttons, EdgeInsets.zero);
      expect(progressInset, 0);
    });

    testWidgets('leaves a normal iPhone as it was', (tester) async {
      final buttons = await pump(
        tester,
        size: const Size(874, 402),
        insets: const EdgeInsets.only(left: 62, right: 62),
      );
      expect(buttons, const EdgeInsets.only(left: 62, right: 62));
      expect(progressInset, 0);
    });

    testWidgets('works with a smaller interface scale', (tester) async {
      // 界面缩小后逻辑尺寸的最短边超过 600，仍是合上
      await pump(
        tester,
        size: outerLandscape,
        insets: barOnRight,
        scale: 0.7,
      );
      expect(progressInset, moreOrLessEquals(120));
    });

    testWidgets('a widget in the middle of the side still sits over the bar', (
      tester,
    ) async {
      final buttons = await pump(
        tester,
        size: outerLandscape,
        insets: barOnRight,
        child: bottomRow(avoidBottomCamera: false),
      );
      expect(buttons, EdgeInsets.zero);
    });
  });

  testWidgets('keeps the old behavior without the flag', (tester) async {
    IOSNativeTabBar.safeArea.value = const EdgeInsets.only(left: 84);
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(800, 400)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: NativeSafeArea(
            scale: 1,
            child: ViewSafeArea.only(
              left: true,
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(key: box, width: 40, height: 40),
              ),
            ),
          ),
        ),
      ),
    );

    expect(boxLeft(tester), 84);
  });
}

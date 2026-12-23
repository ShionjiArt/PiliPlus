import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // iPhone Duo 合上竖屏：右边是 84pt 的竖状态栏，顶部安全区由原生层设成 0
  const folded = Size(466, 678);
  const foldedPadding = FakeViewPadding(right: 84, bottom: 34);
  // 展开竖屏：状态栏在顶部，没有竖状态栏
  const unfolded = Size(626, 890);
  const unfoldedPadding = FakeViewPadding(top: 59, bottom: 34);

  tearDown(() => IOSNativeTabBar.verticalBarHidden.value = false);

  void setView(WidgetTester tester, Size size, FakeViewPadding padding) {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = padding
      ..viewPadding = padding;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpApp(
    WidgetTester tester,
    void Function(BuildContext context) open, {
    ThemeData? theme,
    double uiScale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        // 和 MyApp 一样按界面缩放换算
        builder: (context, child) {
          final data = MediaQuery.of(context);
          return MediaQuery(
            data: data.copyWith(
              size: data.size / uiScale,
              padding: data.padding / uiScale,
              viewPadding: data.viewPadding / uiScale,
              devicePixelRatio: data.devicePixelRatio * uiScale,
            ),
            child: child!,
          );
        },
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// 占满能用的全部空间的弹窗
  void openFull(BuildContext context) => IOSNativeTabBar.showSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: const BoxConstraints(),
    builder: (_) => const _Stateful(),
  );

  Rect sheetRect(WidgetTester tester) =>
      tester.getRect(find.byType(BottomSheet));

  testWidgets('avoids the safe area like useSafeArea while the bar is shown', (
    tester,
  ) async {
    setView(
      tester,
      folded,
      const FakeViewPadding(top: 20, right: 84, bottom: 34),
    );
    await pumpApp(tester, openFull);

    expect(sheetRect(tester), const Rect.fromLTRB(0, 20, 466 - 84, 678));
  });

  testWidgets('follows folding and unfolding while it is open', (
    tester,
  ) async {
    // 展开竖屏的视频页里打开弹窗，不关直接合上：竖状态栏从“没有”变成“隐藏”
    setView(tester, unfolded, unfoldedPadding);
    await pumpApp(tester, openFull);
    expect(sheetRect(tester), const Rect.fromLTRB(0, 59, 626, 890));
    final state = tester.state(find.byType(_Stateful));

    setView(tester, folded, foldedPadding);
    await tester.pumpAndSettle();
    IOSNativeTabBar.verticalBarHidden.value = true;
    await tester.pumpAndSettle();
    expect(
      sheetRect(tester),
      const Rect.fromLTRB(0, 72, 466, 678),
      reason: '右边不能空出一条',
    );

    IOSNativeTabBar.verticalBarHidden.value = false;
    setView(tester, unfolded, unfoldedPadding);
    await tester.pumpAndSettle();
    expect(sheetRect(tester), const Rect.fromLTRB(0, 59, 626, 890));
    expect(tester.state(find.byType(_Stateful)), same(state));
  });

  // 摄像头在右上角（y 29–66），全高的弹窗右上角的按钮不能落到它下面
  testWidgets('keeps a full-height sheet below the camera in folded portrait', (
    tester,
  ) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    setView(tester, folded, foldedPadding);
    await pumpApp(tester, openFull);
    expect(sheetRect(tester), const Rect.fromLTRB(0, 72, 466, 678));

    // 转成横屏后摄像头不在顶部
    final state = tester.state(find.byType(_Stateful));
    setView(
      tester,
      folded.flipped,
      const FakeViewPadding(left: 84, bottom: 21),
    );
    await tester.pumpAndSettle();
    expect(sheetRect(tester), const Rect.fromLTRB(0, 0, 678, 466));
    expect(tester.state(find.byType(_Stateful)), same(state));
  });

  testWidgets('converts the camera inset with the UI scale', (tester) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    setView(tester, folded, foldedPadding);
    await pumpApp(tester, openFull, uiScale: 1.2);
    expect(sheetRect(tester).top, moreOrLessEquals(72 / 1.2));
  });

  testWidgets('has no camera inset on the inner display', (tester) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    setView(
      tester,
      unfolded.flipped,
      const FakeViewPadding(right: 84, bottom: 21),
    );
    await pumpApp(tester, openFull);
    expect(sheetRect(tester), const Rect.fromLTRB(0, 0, 890, 626));
  });

  testWidgets('does not move a short sheet', (tester) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    setView(tester, folded, foldedPadding);
    await pumpApp(
      tester,
      (context) => IOSNativeTabBar.showSheet<void>(
        context: context,
        builder: (_) => const SizedBox(width: double.infinity, height: 100),
      ),
    );
    expect(sheetRect(tester), const Rect.fromLTRB(0, 578, 466, 678));
  });

  // showSheet 自己推路由，默认值要和 showModalBottomSheet 保持一致
  for (final theme in [
    ThemeData(),
    ThemeData(useMaterial3: false),
    ThemeData(
      bottomSheetTheme: const BottomSheetThemeData(
        modalBarrierColor: Color(0x12345678),
      ),
    ),
  ]) {
    testWidgets('has the same defaults as showModalBottomSheet '
        '(M3 ${theme.useMaterial3}, '
        'barrier ${theme.bottomSheetTheme.modalBarrierColor})', (tester) async {
      setView(tester, folded, foldedPadding);
      final routes = <ModalBottomSheetRoute<void>>[];
      Widget content(BuildContext context) {
        routes.add(ModalRoute.of(context)! as ModalBottomSheetRoute<void>);
        return const SizedBox(height: 100);
      }

      await pumpApp(
        tester,
        (context) => showModalBottomSheet<void>(
          context: context,
          useSafeArea: true,
          builder: content,
        ),
        theme: theme,
      );
      final expected = routes.last;
      final expectedRect = sheetRect(tester);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();

      await pumpApp(
        tester,
        (context) =>
            IOSNativeTabBar.showSheet<void>(context: context, builder: content),
        theme: theme,
      );
      final route = routes.last;
      expect(route, isNot(same(expected)));
      expect(route.barrierColor.toARGB32(), expected.barrierColor.toARGB32());
      expect(route.barrierLabel, expected.barrierLabel);
      expect(route.barrierOnTapHint, expected.barrierOnTapHint);
      expect(route.barrierDismissible, expected.barrierDismissible);
      expect(route.enableDrag, expected.enableDrag);
      expect(route.isScrollControlled, expected.isScrollControlled);
      expect(route.capturedThemes, isNotNull);
      expect(sheetRect(tester), expectedRect);
    });
  }

  testWidgets('stays on one side of a hinge like showModalBottomSheet', (
    tester,
  ) async {
    // 安卓折叠屏：先选铰链一侧的屏幕，再让开安全区
    setView(tester, const Size(1000, 600), const FakeViewPadding(top: 30));
    tester.view.displayFeatures = const [
      DisplayFeature(
        bounds: Rect.fromLTRB(480, 0, 520, 600),
        type: DisplayFeatureType.hinge,
        state: DisplayFeatureState.unknown,
      ),
    ];
    await pumpApp(
      tester,
      (context) => showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => const _Stateful(),
      ),
    );
    final expected = sheetRect(tester);
    expect(expected.width, lessThanOrEqualTo(480));
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();

    await pumpApp(
      tester,
      (context) => IOSNativeTabBar.showSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => const _Stateful(),
      ),
    );
    expect(sheetRect(tester), expected);
  });
}

class _Stateful extends StatefulWidget {
  const _Stateful();

  @override
  State<_Stateful> createState() => _StatefulState();
}

class _StatefulState extends State<_Stateful> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

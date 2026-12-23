import 'package:PiliPlus/common/widgets/flutter/dyn_tab_bar.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// 合上横屏时动态详情右栏的宽度
  const width = 226.0;

  late TabController controller;
  late List<int> tapped;

  // 测试字体每个字都是正方形，用小字号，总宽和真机上接近（206、256、267）
  Future<void> pump(
    WidgetTester tester,
    List<int> counts, {
    bool scrollable = true,
  }) async {
    controller = TabController(length: 3, initialIndex: 1, vsync: tester);
    addTearDown(controller.dispose);
    tapped = [];
    final labels = ['转发', '评论', '赞'];
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: 40,
            child: DynTabBar(
              padding: EdgeInsets.zero,
              isScrollable: scrollable,
              minLabelBarWidth: scrollable ? width : null,
              indicatorSize: TabBarIndicatorSize.tab,
              tabAlignment: TabAlignment.start,
              controller: controller,
              labelStyle: const TextStyle(fontSize: 8),
              unselectedLabelStyle: const TextStyle(fontSize: 8),
              labelPadding: const EdgeInsets.symmetric(horizontal: 12),
              onTap: tapped.add,
              tabs: [
                for (var i = 0; i < 3; i++)
                  Tab(
                    child: Text(
                      '${labels[i]} ${NumUtils.numFormat(counts[i])}',
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Rect tab(WidgetTester tester, int index) =>
      tester.getRect(find.byType(InkWell).at(index));

  /// 指示条的位置（屏幕坐标）
  Rect indicator(WidgetTester tester, int index) {
    final finder = find.byWidgetPredicate(
      (e) => e is CustomPaint && e.painter is IndicatorPainter,
    );
    final box = tester.renderObject<RenderBox>(finder);
    final painter =
        tester.widget<CustomPaint>(finder).painter! as IndicatorPainter;
    return painter
        .indicatorRect(box.size, index)
        .shift(box.localToGlobal(Offset.zero));
  }

  testWidgets('放得下时和原来一样，「赞」贴在最右边', (tester) async {
    await pump(tester, [5, 23, 156], scrollable: false);
    final expected = [for (var i = 0; i < 3; i++) tab(tester, i)];
    final expectedIndicators = [
      for (var i = 0; i < 3; i++) indicator(tester, i),
    ];
    expect(expected.last.right, width);

    await pump(tester, [5, 23, 156]);
    expect([for (var i = 0; i < 3; i++) tab(tester, i)], expected);
    expect([
      for (var i = 0; i < 3; i++) indicator(tester, i),
    ], expectedIndicators);
    // 不能滑动
    await tester.drag(find.byType(DynTabBar), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(tab(tester, 0).left, 0);
  });

  for (final counts in [
    [1234, 1234, 1234],
    [12000, 34000, 123000],
  ]) {
    testWidgets('放不下时标签不重叠，可以左右滑动：$counts', (tester) async {
      await pump(tester, counts);
      expect(tester.takeException(), isNull);

      void expectNoOverlap() {
        expect(tab(tester, 1).left, moreOrLessEquals(tab(tester, 0).right));
        expect(tab(tester, 2).left, moreOrLessEquals(tab(tester, 1).right));
        for (var i = 0; i < 3; i++) {
          expect(indicator(tester, i).left, tab(tester, i).left);
          expect(indicator(tester, i).right, tab(tester, i).right);
        }
      }

      expectNoOverlap();
      expect(
        tab(tester, 2).right - tab(tester, 0).left,
        greaterThan(width),
      );

      // 点「评论」的右边缘不会切到「赞」
      await tester.tapAt(tab(tester, 1).centerRight - const Offset(2, 0));
      await tester.pumpAndSettle();
      expect(tapped, [1]);

      // 滑到最右边，「赞」完整露出来
      await tester.drag(find.byType(DynTabBar), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(tab(tester, 2).right, moreOrLessEquals(width));
      expectNoOverlap();
      await tester.tapAt(tab(tester, 2).center);
      await tester.pumpAndSettle();
      expect(controller.index, 2);
      expectNoOverlap();
    });
  }
}

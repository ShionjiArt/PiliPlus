import 'package:PiliPlus/pages/live_room/widgets/input_hint.dart';
import 'package:PiliPlus/pages/member/widget/medal_widget.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pump(WidgetTester tester, double width, {Widget? medal}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: LiveInputHint(color: Colors.white, medal: medal),
              ),
            ),
          ),
        ),
      );

  const medal = MedalWidget(
    medalName: '粉丝牌',
    level: 21,
    backgroundColor: Colors.pink,
    nameColor: Colors.white,
    padding: MedalWidget.mediumPadding,
  );

  Rect text(WidgetTester tester) => tester.getRect(find.text('发送弹幕'));

  testWidgets('放得下时勋章是原大小，文字紧跟在后面', (tester) async {
    await pump(tester, 300);
    final textWidth = text(tester).width;
    await pump(tester, 300, medal: medal);
    final rect = tester.getRect(find.byType(MedalWidget));
    expect(rect.size, tester.getSize(find.byType(MedalWidget)));
    expect(rect.left, 0);
    expect(text(tester).left, moreOrLessEquals(rect.right + 6));
    expect(text(tester).width, textWidth);
  });

  testWidgets('放不下时缩小勋章，文字仍完整显示在一行', (tester) async {
    await pump(tester, 300);
    final textWidth = text(tester).width;
    await pump(tester, 100, medal: medal);
    final rect = tester.getRect(find.byType(MedalWidget));
    expect(rect.width, lessThan(100 - textWidth));
    expect(rect.width, greaterThan(0));
    expect(text(tester).width, textWidth);
    expect(text(tester).right, moreOrLessEquals(100));
    expect(text(tester).height, lessThan(30));
  });

  testWidgets('比文字还窄时不溢出、不换行', (tester) async {
    for (final medal in [null, medal, const SizedBox.shrink()]) {
      await pump(tester, 30, medal: medal);
      expect(tester.takeException(), isNull);
      expect(text(tester).width, lessThanOrEqualTo(30));
      expect(text(tester).height, lessThan(30));
    }
  });
}

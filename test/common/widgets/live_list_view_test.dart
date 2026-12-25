import 'package:PiliPlus/common/widgets/flutter/live_list_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 直播间的弹幕列表：裁掉的旧消息留着位置，但 itemBuilder 对它们返回 null
void main() {
  const total = 300;
  const itemHeight = 40.0;
  const separatorHeight = 8.0;

  Widget list(ScrollController controller, {required int trimmed}) =>
      Directionality(
        textDirection: .ltr,
        child: LiveListView.separated(
          controller: controller,
          // 分隔也算一项
          initialIndex: trimmed * 2,
          physics: const ClampingScrollPhysics(),
          separatorBuilder: (_, _) => const SizedBox(height: separatorHeight),
          itemCount: total,
          itemBuilder: (_, index) => index < trimmed
              ? null
              : SizedBox(height: itemHeight, child: Text('$index')),
        ),
      );

  testWidgets('旧消息被裁掉后，慢慢滑或直接到顶都能看到剩下的第一条', (
    tester,
  ) async {
    const trimmed = 100;
    final controller = ScrollController();
    addTearDown(controller.dispose);

    // 先在底部看着，再裁掉前面的
    await tester.pumpWidget(list(controller, trimmed: 0));
    for (var i = 0; i < 5; i++) {
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
    }
    expect(find.text('${total - 1}'), findsOneWidget);
    await tester.pumpWidget(list(controller, trimmed: trimmed));
    await tester.pump();
    expect(find.text('${total - 1}'), findsOneWidget);

    // 往上滑到不能再滑
    double? last;
    for (var i = 0; i < 400 && last != controller.offset; i++) {
      last = controller.offset;
      await tester.drag(find.byType(LiveListView), const Offset(0, 100));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    expect(find.text('$trimmed'), findsOneWidget);
    expect(find.text('${trimmed - 1}'), findsNothing);

    // 直接跳到顶，列表不能变空白
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    controller.jumpTo(0);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('$trimmed'), findsOneWidget);
  });

  testWidgets('重建后从裁剪后的第一条附近开始排，不去建前面的', (tester) async {
    const trimmed = 200;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(list(controller, trimmed: trimmed));
    expect(tester.takeException(), isNull);
    expect(find.text('$trimmed'), findsOneWidget);
  });
}

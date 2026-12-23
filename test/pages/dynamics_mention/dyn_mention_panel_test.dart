import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/dynamic/dyn_mention/group.dart';
import 'package:PiliPlus/pages/dynamics_mention/controller.dart';
import 'package:PiliPlus/pages/dynamics_mention/view.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 不发网络请求
class _Controller extends DynMentionController {
  @override
  Future<LoadingState<List<MentionGroup>?>> customGetData() async =>
      const Success(null);
}

void main() {
  // iPhone Duo 合上竖屏：竖状态栏在右边，顶部安全区由原生层设成 0
  const folded = Size(466, 678);
  const foldedPadding = FakeViewPadding(right: 84, bottom: 34);
  // 展开竖屏
  const unfolded = Size(626, 890);
  const unfoldedPadding = FakeViewPadding(top: 59, bottom: 34);

  setUp(() => Get.put<DynMentionController>(_Controller()));

  tearDown(() {
    IOSNativeTabBar.verticalBarHidden.value = false;
    Get.reset();
  });

  void setView(WidgetTester tester, Size size, FakeViewPadding padding) {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = padding
      ..viewPadding = padding;
    addTearDown(tester.view.reset);
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => DynMentionPanel.onDynMention(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  double panelTop(WidgetTester tester) =>
      tester.getTopLeft(find.byType(DynMentionPanel)).dy;

  testWidgets('合上竖屏的视频页：让开摄像头后面板不变矮，键盘盖不住搜索框', (
    tester,
  ) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    setView(tester, folded, foldedPadding);
    await open(tester);
    expect(panelTop(tester), moreOrLessEquals(678 * 0.35));
    // 带候选栏的中文键盘按 346pt 算
    expect(
      tester.getBottomLeft(find.byType(TextField)).dy,
      lessThan(678 - 346),
    );

    // 拉到最高时仍在摄像头下面
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(panelTop(tester), 72);
  });

  testWidgets('其他时候面板占可用高度的 65%，开合时跟着变', (tester) async {
    setView(tester, unfolded, unfoldedPadding);
    await open(tester);
    expect(panelTop(tester), moreOrLessEquals(890 - (890 - 59) * 0.65));

    setView(tester, folded, foldedPadding);
    await tester.pumpAndSettle();
    IOSNativeTabBar.verticalBarHidden.value = true;
    await tester.pumpAndSettle();
    expect(panelTop(tester), moreOrLessEquals(678 * 0.35));

    IOSNativeTabBar.verticalBarHidden.value = false;
    setView(tester, unfolded, unfoldedPadding);
    await tester.pumpAndSettle();
    expect(panelTop(tester), moreOrLessEquals(890 - (890 - 59) * 0.65));
  });
}

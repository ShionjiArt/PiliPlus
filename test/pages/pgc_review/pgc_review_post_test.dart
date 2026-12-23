import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/pgc_review_type.dart';
import 'package:PiliPlus/models_new/pgc/pgc_review/data.dart';
import 'package:PiliPlus/pages/pgc_review/child/controller.dart';
import 'package:PiliPlus/pages/pgc_review/post/view.dart';
import 'package:PiliPlus/pages/pgc_review/view.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 不发网络请求
class _Controller extends PgcReviewController {
  _Controller(PgcReviewType type) : super(type: type, mediaId: 1);

  @override
  Future<LoadingState<PgcReviewData>> customGetData() async =>
      Success(PgcReviewData(list: [], count: 0));
}

void main() {
  setUp(() {
    for (final type in PgcReviewType.values) {
      Get.put<PgcReviewController>(_Controller(type), tag: '1${type.name}');
    }
  });

  tearDown(() {
    IOSNativeTabBar.verticalBarHidden.value = false;
    Get.reset();
  });

  // iPhone Duo 合上竖屏的视频页：竖状态栏已隐藏，弹窗顶部让开摄像头
  testWidgets('写短评：弹出键盘后输入框不被压扁，发布按钮在键盘上方', (tester) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    tester.view
      ..physicalSize = const Size(466, 678)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(right: 84, bottom: 34)
      ..viewPadding = const FakeViewPadding(right: 84, bottom: 34);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const GetMaterialApp(
        home: Scaffold(body: PgcReviewPage(name: '番剧', mediaId: 1)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('写短评'));
    await tester.pumpAndSettle();

    final field = find.byType(EditableText);
    final height = tester.getSize(field).height;
    final sheet = tester.getRect(find.byType(BottomSheet));
    // 没有键盘时弹窗只有内容那么高，不滚动
    expect(tester.getRect(find.byType(PgcReviewPostPanel)), sheet);

    await tester.tap(field);
    for (final keyboard in [291.0, 336.0, 346.0]) {
      tester.view
        ..padding = const FakeViewPadding(right: 84)
        ..viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      final keyboardTop = 678 - keyboard;
      final rect = tester.getRect(field);
      expect(rect.height, height, reason: '键盘 $keyboard');
      expect(rect.top, greaterThan(72));
      expect(rect.bottom, lessThan(keyboardTop));
      final post = find.widgetWithText(FilledButton, '发布');
      expect(post.hitTestable(), findsOneWidget);
      expect(tester.getCenter(post).dy, lessThan(keyboardTop));
    }

    // 往下拉能看到标题栏和关闭按钮
    await tester.drag(find.byType(PgcReviewPostPanel), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byIcon(Icons.clear)).top,
      greaterThanOrEqualTo(72),
    );
    expect(tester.takeException(), isNull);
  });
}

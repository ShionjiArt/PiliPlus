import 'package:PiliPlus/pages/video/widgets/video_layout_builder.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 视频页横屏布局（HLH）在 VideoLayoutBuilder 的布局回调里给播放器、右栏和
  // 简介包 MediaQuery.removePadding（lib/pages/video/view.dart 的
  // removeSidePadding）。布局不变时 _isSameLayout 不会重跑回调，所以
  // removePadding 要用一层 Builder 自己的 context 读 MediaQuery，外层安全区
  // 变了（例如全屏转 180° 后竖栏换到另一侧）里面才能拿到新值
  testWidgets(
    'side padding removal inside the layout callback follows MediaQuery',
    (tester) async {
      var builderCalls = 0;
      late EdgeInsets seen;

      Widget page(EdgeInsets viewPadding) => MediaQuery(
        data: MediaQueryData(
          size: const Size(800, 600),
          padding: viewPadding,
          viewPadding: viewPadding,
        ),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: VideoLayoutBuilder(
            theme: 0,
            isVertical: false,
            horizontalScreen: true,
            padding: EdgeInsets.zero,
            builder: (context, layoutInfo) {
              builderCalls++;
              // 同 view.dart 的 removeSidePadding(child, remove: false)，
              // 即全屏时的写法
              return Builder(
                builder: (context) => MediaQuery.removePadding(
                  context: context,
                  removeLeft: false,
                  removeRight: false,
                  child: Builder(
                    builder: (context) {
                      seen = MediaQuery.viewPaddingOf(context);
                      return const SizedBox.expand();
                    },
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.pumpWidget(page(const EdgeInsets.only(left: 84)));
      expect(seen, const EdgeInsets.only(left: 84));

      await tester.pumpWidget(page(const EdgeInsets.only(right: 84)));
      // 布局没变，回调没有重跑
      expect(builderCalls, 1);
      // 但里面读到的是新的安全区
      expect(seen, const EdgeInsets.only(right: 84));
    },
  );
}

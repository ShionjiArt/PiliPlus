import 'package:PiliPlus/common/widgets/progress_bar/audio_video_progress_bar.dart';
import 'package:PiliPlus/common/widgets/progress_bar/segment_progress_bar.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/bottom_control.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _FakePlayer extends Fake implements PlPlayerController {
  @override
  final RxBool showControls = true.obs;

  @override
  int get progress => 0;

  @override
  final RxInt buffered = 0.obs;

  @override
  final RxInt duration = 100.obs;

  @override
  final bool enableBlock = false;

  @override
  final bool showViewPoints = false;

  @override
  final bool showSeekPreview = false;
}

class _FakeVideoDetail extends Fake implements VideoDetailController {
  @override
  final RxList<Segment> segmentProgressList = <Segment>[].obs;

  @override
  final RxBool showDmTrendChart = false.obs;

  // GetX 控制器混入了 diagnostics，Fake 自带的 toString 参数不同
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) => '';
}

void main() {
  const buttons = Key('buttons');

  tearDown(() => IOSNativeTabBar.safeArea.value = null);

  /// 播放器在 [screen] 大小的屏幕左上角，宽 [playerWidth]
  Future<double> pump(
    WidgetTester tester, {
    required Size screen,
    double? playerWidth,
    EdgeInsets insets = EdgeInsets.zero,
    bool removeSafeArea = false,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = screen;
    addTearDown(tester.view.reset);
    IOSNativeTabBar.safeArea.value = insets;

    late double width;
    await tester.pumpWidget(
      MaterialApp(
        home: NativeSafeArea(
          scale: 1,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: playerWidth ?? screen.width,
              child: BottomControl(
                isFullScreen: playerWidth == null,
                toolbarAnimCtr: AnimationController(vsync: tester),
                controller: _FakePlayer(),
                videoDetailController: _FakeVideoDetail(),
                removeSafeArea: removeSafeArea,
                buildBottomControl: (playerWidth) {
                  width = playerWidth;
                  return const SizedBox(
                    key: buttons,
                    width: double.infinity,
                    height: 30,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    return width;
  }

  Rect progressBar(WidgetTester tester) =>
      tester.getRect(find.byType(ProgressBar));
  Rect buttonRow(WidgetTester tester) => tester.getRect(find.byKey(buttons));

  testWidgets('passes the width of the player, not of the screen', (
    tester,
  ) async {
    expect(
      await pump(tester, screen: const Size(890, 626), playerWidth: 530),
      530,
    );
    expect(
      await pump(tester, screen: const Size(466, 678), playerWidth: 466),
      466,
    );
    // 安全区、内边距都不扣
    expect(
      await pump(
        tester,
        screen: const Size(678, 466),
        insets: const EdgeInsets.only(right: 84),
      ),
      678,
    );
  });

  testWidgets('keeps clear of the camera at the bottom right', (tester) async {
    await pump(
      tester,
      screen: const Size(678, 466),
      insets: const EdgeInsets.only(right: 84),
    );
    expect(progressBar(tester).left, 20);
    expect(progressBar(tester).right, 678 - 84 - 20);
    expect(buttonRow(tester).left, 10);
    expect(buttonRow(tester).right, 678 - 84 - 10);
  });

  testWidgets('reaches over the vertical status bar otherwise', (tester) async {
    for (final (screen, insets) in const [
      // 合上横屏，竖栏在左边：摄像头在上端
      (Size(678, 466), EdgeInsets.only(left: 84)),
      // 合上竖屏：摄像头在顶部
      (Size(466, 678), EdgeInsets.only(right: 84)),
      // 展开横屏
      (Size(890, 626), EdgeInsets.only(right: 84)),
    ]) {
      await pump(tester, screen: screen, insets: insets);
      final reason = '$screen $insets';
      expect(progressBar(tester).left, 20, reason: reason);
      expect(progressBar(tester).right, screen.width - 20, reason: reason);
      expect(buttonRow(tester).left, 10, reason: reason);
      expect(buttonRow(tester).right, screen.width - 10, reason: reason);
    }
  });

  testWidgets('ignores the camera when the safe area is turned off', (
    tester,
  ) async {
    await pump(
      tester,
      screen: const Size(678, 466),
      insets: const EdgeInsets.only(right: 84),
      removeSafeArea: true,
    );
    expect(progressBar(tester).right, 678 - 20);
    expect(buttonRow(tester).right, 678 - 10);
  });
}

import 'dart:io';

import 'package:PiliPlus/common/widgets/scroll_physics.dart';
import 'package:PiliPlus/models/common/video/source_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/pages/video/widgets/video_header.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart' show kToolbarHeight;

BiliDownloadEntryInfo _entry(
  int cid,
  int width,
  int height, {
  int rotate = 0,
}) => BiliDownloadEntryInfo(
  isCompleted: true,
  totalBytes: 1,
  downloadedBytes: 1,
  title: '',
  cover: '',
  preferedVideoQuality: 80,
  guessedTotalBytes: 1,
  totalTimeMilli: 60000,
  danmakuCount: 0,
  avid: 1,
  bvid: 'BV1',
  pageData: PageInfo(
    cid: cid,
    page: 1,
    from: '',
    part: '',
    vid: '',
    hasAlias: false,
    tid: 0,
    width: width,
    height: height,
    rotate: rotate,
  ),
);

/// 展开横屏时没有竖屏布局的 VideoHeader，播放器高度一直没有值，视频的横竖
/// 判断也要照常更新
void main() {
  late Directory dir;
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('video_orientation_test');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox<dynamic>('setting');
    GStorage.video = await Hive.openBox<dynamic>('video');
    GStorage.localCache = await Hive.openBox<dynamic>('localCache');
    GStorage.watchProgress = await Hive.openBox<int>('watchProgress');
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  VideoDetailController open(BiliDownloadEntryInfo entry) {
    Get.routing.args = {
      'videoType': VideoType.ugc,
      'sourceType': SourceType.file,
      'bvid': entry.bvid,
      'aid': entry.avid,
      'cid': entry.cid,
      'heroTag': 'test',
      'entry': entry,
    };
    return VideoDetailController()..onInit();
  }

  test('高度还没有值时，打开和切换视频都更新横竖判断', () {
    final controller = open(_entry(1, 1080, 1920));
    expect(controller.isVertical.value, isTrue);

    controller.initFileSource(_entry(2, 1920, 1080));
    expect(controller.isVertical.value, isFalse);

    controller.initFileSource(_entry(3, 1080, 1920));
    expect(controller.isVertical.value, isTrue);
  });

  test('记着旋转前宽高的缓存按旋转后的算', () {
    final controller = open(_entry(1, 1920, 1080, rotate: 1));
    expect(controller.isVertical.value, isTrue);
    expect(controller.firstVideo.width, 1080);
    expect(controller.firstVideo.height, 1920);
  });

  /// 和视频页竖屏布局一样的头部（见 view.dart 的 `_layoutV`）。
  /// 466 x 678 是 Duo 合上竖屏，678 x 932 是展开竖屏
  const folded = Size(466, 678);
  const unfolded = Size(678, 932);
  bool isFullScreen = false;
  bool isPlaying = false;

  double pinnedHeight(VideoDetailController controller, double viewport) =>
      isFullScreen
      ? viewport
      : isPlaying
      ? controller.minVideoHeight
      : kToolbarHeight;

  Future<void> pumpPage(
    WidgetTester tester,
    VideoDetailController controller, {
    Size size = folded,
    bool fullScreen = false,
    bool playing = false,
  }) async {
    isFullScreen = fullScreen;
    isPlaying = playing;
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: .ltr,
        child: ExtendedNestedScrollView(
          onlyOneScrollInBody: true,
          physics: platformClampingPhysics,
          key: controller.nestedKey,
          controller: controller.nestedScrollController,
          pinnedHeaderSliverHeightBuilder: (viewport) =>
              pinnedHeight(controller, viewport),
          headerSliverBuilder: (_, _) => [
            VideoHeader(
              padding: EdgeInsets.zero,
              ratio: controller.ratio,
              isVertical:
                  controller.isVertical.value || controller.verticalLayout,
              isFullScreen: fullScreen,
              callback: controller.onSetVideoConstraints,
              controller: controller.nestedScrollController,
              isPlaying: () => isPlaying,
              child: const _Player(),
            ),
          ],
          body: ListView(children: const [SizedBox(height: 2000)]),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  double playerHeight(WidgetTester tester) =>
      tester.getSize(find.byType(_Player)).height;

  testWidgets('竖屏布局下切换视频，播放器高度跟着变', (tester) async {
    final controller = open(_entry(1, 1920, 1080));
    await pumpPage(tester, controller);
    final outer = controller.nestedScrollController;
    expect(playerHeight(tester), closeTo(466 * 9 / 16, 0.1));

    outer.jumpTo(100);
    await tester.pump();
    controller.initFileSource(_entry(2, 1080, 1920));
    expect(controller.isVertical.value, isTrue);
    // 播放器高度变了，滚回顶部重新排版
    expect(outer.offset, 0);
    await tester.pumpAndSettle();
    expect(playerHeight(tester), closeTo(678 * 0.65, 0.1));

    // 4:3 不算竖屏视频，但比 16:9 高，全屏方向仍按横屏
    controller.initFileSource(_entry(3, 1440, 1080));
    expect(controller.isVertical.value, isFalse);
    await tester.pumpAndSettle();
    expect(playerHeight(tester), closeTo(466 * 3 / 4, 0.1));

    controller.initFileSource(_entry(4, 1920, 1080));
    await tester.pumpAndSettle();
    expect(playerHeight(tester), closeTo(466 * 9 / 16, 0.1));
  });

  testWidgets('开合后播放器高度按新的宽度算', (tester) async {
    final controller = open(_entry(1, 1920, 1080));
    await pumpPage(tester, controller);
    await pumpPage(tester, controller, size: unfolded);
    expect(playerHeight(tester), closeTo(678 * 9 / 16, 0.1));
    expect(controller.minVideoHeight, closeTo(678 * 9 / 16, 0.1));
    await pumpPage(tester, controller);
    expect(playerHeight(tester), closeTo(466 * 9 / 16, 0.1));
  });

  testWidgets('滚上去再全屏，退出后回到原来的位置', (tester) async {
    final controller = open(_entry(1, 1080, 1920));
    for (final playing in [false, true]) {
      await pumpPage(tester, controller, playing: playing);
      final outer = controller.nestedScrollController..jumpTo(100);
      await tester.pumpAndSettle();
      await pumpPage(tester, controller, fullScreen: true, playing: playing);
      expect(playerHeight(tester), folded.height);
      await pumpPage(tester, controller, playing: playing);
      expect(outer.offset, 100, reason: '播放中：$playing');
    }
  });

  testWidgets('播放中刚好滚到 16:9，暂停后再播放不算被遮住', (tester) async {
    final controller = open(_entry(1, 1080, 1920));
    for (final size in [folded, unfolded]) {
      await pumpPage(tester, controller, size: size, playing: true);
      final position = controller.nestedScrollController.position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(playerHeight(tester), closeTo(size.width * 9 / 16, 0.1));
      expect(controller.isPlayerOverlapped(position.pixels), isFalse);
      expect(controller.isPlayerOverlapped(position.pixels + 1), isTrue);
    }
  });

  for (final size in [folded, unfolded]) {
    testWidgets('滚上去全屏后开始播放${size == unfolded ? '并展开' : ''}，退出时播放器不会被遮住', (
      tester,
    ) async {
      final controller = open(_entry(1, 1920, 1080));
      await pumpPage(tester, controller);
      final outer = controller.nestedScrollController..jumpTo(200);
      await tester.pumpAndSettle();
      expect(playerHeight(tester), lessThan(controller.minVideoHeight));

      await pumpPage(tester, controller, fullScreen: true);
      await pumpPage(
        tester,
        controller,
        size: size,
        fullScreen: true,
        playing: true,
      );
      await pumpPage(tester, controller, size: size, playing: true);
      expect(controller.isPlayerOverlapped(outer.offset), isFalse);
      expect(playerHeight(tester), closeTo(size.width * 9 / 16, 0.1));
    });
  }

  testWidgets('竖屏视频滚到 16:9 后全屏，换成横屏视频再退出，播放器不会被遮住', (
    tester,
  ) async {
    final controller = open(_entry(1, 1080, 1920));
    await pumpPage(tester, controller, playing: true);
    final outer = controller.nestedScrollController;
    outer.jumpTo(controller.maxVideoHeight - controller.minVideoHeight);
    await tester.pumpAndSettle();
    expect(playerHeight(tester), closeTo(466 * 9 / 16, 0.1));

    await pumpPage(tester, controller, fullScreen: true, playing: true);
    controller.initFileSource(_entry(2, 1920, 1080));
    await pumpPage(tester, controller, fullScreen: true, playing: true);
    await pumpPage(tester, controller, playing: true);
    expect(outer.offset, 0);
    expect(playerHeight(tester), closeTo(466 * 9 / 16, 0.1));
  });

  testWidgets('展开时滚上去全屏再合上，退出时标题栏还在', (tester) async {
    final controller = open(_entry(1, 1920, 1080));
    await pumpPage(tester, controller, size: unfolded);
    final outer = controller.nestedScrollController..jumpTo(320);
    await tester.pumpAndSettle();
    await pumpPage(tester, controller, size: unfolded, fullScreen: true);
    await pumpPage(tester, controller, fullScreen: true);
    await pumpPage(tester, controller);
    expect(outer.offset, closeTo(466 * 9 / 16 - kToolbarHeight, 0.1));
    expect(playerHeight(tester), closeTo(kToolbarHeight, 0.1));
  });

  testWidgets('全屏时才换成竖屏布局，高度没有值也能播放、切换和退出全屏', (tester) async {
    final controller = open(_entry(1, 1920, 1080));
    // 展开横屏全屏后合上：VideoHeader 一出现就是全屏
    await pumpPage(tester, controller, fullScreen: true);
    expect(controller.isPlayerOverlapped(0), isTrue);

    controller.initFileSource(_entry(2, 1080, 1920));
    expect(controller.isVertical.value, isTrue);
    await tester.pumpAndSettle();

    await pumpPage(tester, controller);
    expect(controller.nestedScrollController.offset, 0);
    expect(controller.isPlayerOverlapped(0), isFalse);
    expect(playerHeight(tester), closeTo(678 * 0.65, 0.1));
  });
}

class _Player extends LeafRenderObjectWidget {
  const _Player();

  @override
  RenderObject createRenderObject(BuildContext context) => RenderConstrainedBox(
    additionalConstraints: const BoxConstraints.expand(),
  );
}

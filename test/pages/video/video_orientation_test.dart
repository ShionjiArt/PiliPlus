import 'dart:io';

import 'package:PiliPlus/models/common/video/source_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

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

  testWidgets('竖屏布局下切换视频，播放器高度跟着变', (tester) async {
    final controller = open(_entry(1, 1920, 1080));
    await tester.pumpWidget(
      Directionality(
        textDirection: .ltr,
        child: ExtendedNestedScrollView(
          onlyOneScrollInBody: true,
          key: controller.nestedKey,
          controller: controller.nestedScrollController,
          pinnedHeaderSliverHeightBuilder: (_) => 56,
          headerSliverBuilder: (_, _) => const [
            SliverToBoxAdapter(child: SizedBox(height: 440)),
          ],
          body: ListView(children: const [SizedBox(height: 2000)]),
        ),
      ),
    );
    final outer = controller.nestedScrollController;

    // 滚动控制器挂上了，VideoHeader 还没排过版
    outer.jumpTo(100);
    controller.initFileSource(_entry(2, 1080, 1920));
    expect(controller.isVertical.value, isTrue);
    // 高度还没有值，不去动滚动位置
    expect(outer.offset, 100);

    controller
      ..onSetVideoConstraints(440, 262, 440)
      ..initFileSource(_entry(3, 1920, 1080));
    expect(controller.isVertical.value, isFalse);
    expect(controller.videoHeight, 262);
    // 播放器高度变了，滚回顶部重新排版
    expect(outer.offset, 0);
    await tester.pump();

    controller.initFileSource(_entry(4, 1080, 1920));
    expect(controller.isVertical.value, isTrue);
    expect(controller.videoHeight, 440);
  });
}

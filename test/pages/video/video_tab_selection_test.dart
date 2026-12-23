import 'package:PiliPlus/pages/video/widgets/video_tab_selection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 番剧、关了「相关视频」的视频
  const portrait = ['简介', '评论'];
  const landscape = ['评论', '播放列表'];
  // 普通视频
  const related = ['相关视频', '评论', '播放列表'];

  late VideoTabSelection selection;
  late int index;
  late DateTime now;

  void wait(Duration duration) => now = now.add(duration);

  /// 和 buildTabBar 一样：返回 null 时沿用原来的 TabController
  int show(List<String> tabs, {bool isFullScreen = false}) => index =
      selection.update(tabs, index: index, isFullScreen: isFullScreen) ?? index;

  void open({bool preferComment = false}) {
    now = DateTime(2026);
    selection = VideoTabSelection(preferComment: preferComment, now: () => now);
    // VideoDetailController.onInit 里写死的初始序号
    index = preferComment ? 1 : 0;
  }

  test('keeps the comments when unfolding and folding', () {
    open();
    show(portrait);
    index = 1;
    expect(show(landscape), 0);
    expect(show(portrait), 1);

    expect(show(related), 1);
    expect(show(portrait), 1);
  });

  test('the comments shown after unfolding stay when folding', () {
    open();
    expect(show(landscape), 0);
    expect(show(portrait), 1);
  });

  test('the intro and the related videos stand for each other', () {
    open();
    show(portrait);
    expect(show(related), 0);
    expect(show(portrait), 0);
  });

  test('a tab without a counterpart falls back to the first one', () {
    open();
    show(portrait);
    expect(show(landscape), 0);
    index = 1;
    expect(show(portrait), 0);

    show(related);
    index = 2;
    expect(show(portrait), 0);
  });

  test('opens on the comments by name when preferred', () {
    open(preferComment: true);
    expect(show(landscape), 0);

    open(preferComment: true);
    expect(show(portrait), 1);

    open(preferComment: true);
    expect(show(related), 1);

    // 没有评论时选第一个，而不是写死的第 2 个
    open(preferComment: true);
    expect(show(['相关视频', '播放列表']), 0);

    open(preferComment: true);
    expect(show(['离线视频']), 0);
  });

  test('returns null while the tabs stay the same', () {
    open();
    show(portrait);
    expect(
      selection.update([...portrait], index: 1, isFullScreen: false),
      isNull,
    );
  });

  test('the list tab appearing later keeps the selected tab', () {
    open(preferComment: true);
    show(['相关视频', '评论']);
    expect(show(related), 1);
  });

  test('works without any tab', () {
    open();
    show(portrait);
    expect(show([]), 0);
    expect(show(portrait), 0);
  });

  group('fullscreen rotates to landscape and back', () {
    test('keeps the intro, which landscape does not have', () {
      open();
      show(portrait);
      expect(show(landscape, isFullScreen: true), 0);
      // 先退出全屏，隔几帧才转回竖屏
      show(landscape);
      wait(const Duration(milliseconds: 500));
      show(landscape);
      wait(const Duration(milliseconds: 500));
      expect(show(portrait), 0);
    });

    test('keeps the comments seen for a while after leaving fullscreen', () {
      open();
      show(portrait);
      // 全屏中展开成横屏，看多久都不算看到了标签
      show(landscape, isFullScreen: true);
      wait(const Duration(minutes: 10));
      // 退出全屏，右栏是「评论」，看一会儿再合上
      expect(show(landscape), 0);
      wait(const Duration(seconds: 5));
      expect(show(portrait), 1);
    });

    test('time in fullscreen does not count', () {
      open();
      show(portrait);
      show(landscape, isFullScreen: true);
      show(landscape);
      wait(const Duration(seconds: 1));
      show(landscape, isFullScreen: true);
      wait(const Duration(minutes: 10));
      show(landscape);
      wait(const Duration(seconds: 1));
      expect(show(portrait), 0);
    });

    test('the comments seen before entering fullscreen again stay', () {
      open();
      show(portrait);
      show(landscape, isFullScreen: true);
      show(landscape);
      wait(const Duration(seconds: 5));
      show(landscape, isFullScreen: true);
      expect(show(portrait, isFullScreen: true), 1);
      expect(show(portrait), 1);
    });

    test('the intro seen for a while replaces the list', () {
      open();
      show(related);
      index = 2;
      expect(show(portrait, isFullScreen: true), 0);
      show(portrait);
      wait(const Duration(seconds: 5));
      expect(show(related), 0);
    });

    test('keeps the intro when the tabs change in fullscreen', () {
      open();
      show(portrait);
      show(['评论'], isFullScreen: true);
      show(landscape, isFullScreen: true);
      expect(show(portrait), 0);
    });

    test('keeps the comments', () {
      open();
      show(portrait);
      index = 1;
      expect(show(landscape, isFullScreen: true), 0);
      expect(show(portrait), 1);
    });

    test('a tab picked afterwards wins', () {
      open();
      show(portrait);
      show(landscape, isFullScreen: true);
      show(landscape);
      index = 1;
      expect(show(related), 2);
    });

    test('is forgotten after going back', () {
      open();
      show(portrait);
      show(landscape, isFullScreen: true);
      show(portrait);
      show(landscape);
      expect(show(portrait), 1);
    });
  });
}

import 'package:PiliPlus/common/widgets/selection_text.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/music/bgm_detail.dart';
import 'package:PiliPlus/pages/music/controller.dart';
import 'package:PiliPlus/pages/music/view.dart';
import 'package:PiliPlus/pages/video/reply/widgets/reply_item_grpc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../common/dyn/dyn_page_tester.dart';

class _MusicController extends MusicDetailController {
  @override
  Future<void> queryData([bool isRefresh = true]) async {}

  @override
  Future<void> getMusicDetail() async {
    oid = 1;
    replyType = 47;
    count.value = 60;
    isEnd = true;
    loadingState.value = Success(fakeReplies(60));
    infoState.value = Success(
      MusicDetail.fromJson({
        'music_title': '歌名',
        'mv_cover': '',
        'album': List.generate(60, (i) => '第$i行').join('\n'),
      }),
    );
  }
}

void main() {
  initDynPageTest();

  Future<void> open(WidgetTester tester, Size size) {
    tester.setSize(size);
    return tester.openPage(
      () => const MusicDetailPage(),
      parameters: {'musicId': 'MA1'},
      put: () => Get.put<MusicDetailController>(_MusicController(), tag: 'MA1'),
    );
  }

  /// 歌曲卡片里的文字
  final card = find.byType(SelectionText, skipOffstage: false).first;

  ScrollPosition body(WidgetTester tester) => tester.positionOf(card);

  ScrollPosition replies(WidgetTester tester) =>
      tester.positionOf(find.byType(ReplyItemGrpc).first);

  bool titleShown(WidgetTester tester) => Get.find<MusicDetailController>(
    tag: 'MA1',
  ).showTitle.value;

  testWidgets('开合、旋转后歌曲卡片停在原来的位置，状态不丢', (tester) async {
    await open(tester, unfoldedLandscape);
    final element = tester.element(card);
    await tester.dragFrom(const Offset(200, 500), const Offset(0, -300));
    await tester.pumpAndSettle();
    final offset = body(tester).pixels;
    expect(offset, greaterThan(200));

    for (final size in [foldedPortrait, unfoldedPortrait, unfoldedLandscape]) {
      await tester.changeSize(size);
      expect(body(tester).pixels, offset, reason: '$size');
      expect(tester.element(card), same(element), reason: '$size');
    }
  });

  testWidgets(
    '竖屏滚到评论后转横屏，正文立刻停在末尾，不从空白处弹回来',
    (tester) async {
      await open(tester, unfoldedPortrait);
      body(tester).jumpTo(3000);
      await tester.pumpAndSettle();

      tester.setSize(unfoldedLandscape);
      await tester.pump();
      expect(body(tester).extentAfter, 0);
      expect(body(tester).outOfRange, isFalse);
      final offset = body(tester).pixels;
      await tester.pumpAndSettle();
      expect(body(tester).pixels, offset);
    },
    variant: const TargetPlatformVariant({.iOS, .android}),
  );

  testWidgets('竖屏滚到评论后被别的页面盖住，转横屏再返回，正文立刻停在末尾', (tester) async {
    await open(tester, unfoldedPortrait);
    body(tester).jumpTo(3000);
    await tester.pumpAndSettle();
    final offset = body(tester).pixels;

    Get.toNamed('/other');
    await tester.pumpAndSettle();
    // 盖住时转了一圈，位置不变
    await tester.changeSize(unfoldedLandscape);
    await tester.changeSize(unfoldedPortrait);
    Get.back();
    await tester.pumpAndSettle();
    expect(body(tester).pixels, offset);

    Get.toNamed('/other');
    await tester.pumpAndSettle();
    await tester.changeSize(unfoldedLandscape);
    Get.back();
    await tester.pump();
    expect(body(tester).extentAfter, 0);
    expect(body(tester).outOfRange, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('横屏右栏的评论，合上再展开后回到原来的位置', (tester) async {
    await open(tester, unfoldedLandscape);
    await tester.dragFrom(const Offset(700, 500), const Offset(0, -400));
    await tester.pumpAndSettle();
    final offset = replies(tester).pixels;
    expect(offset, greaterThan(300));
    expect(body(tester).pixels, 0);

    await tester.changeSize(foldedPortrait);
    await tester.changeSize(unfoldedLandscape);
    expect(replies(tester).pixels, offset);
    expect(body(tester).pixels, 0);
  });

  testWidgets('合上后换了排序，再展开时右栏从头开始', (tester) async {
    await open(tester, unfoldedLandscape);
    for (var i = 0; i < 8; i++) {
      await tester.dragFrom(const Offset(700, 500), const Offset(0, -450));
      await tester.pumpAndSettle();
    }
    expect(replies(tester).pixels, greaterThan(3000));

    await tester.changeSize(foldedPortrait);
    final controller = Get.find<MusicDetailController>(tag: 'MA1');
    controller.loadingState.value = Success(fakeReplies(20, prefix: '最新'));
    await tester.pumpAndSettle();
    await tester.changeSize(unfoldedLandscape);
    expect(replies(tester).pixels, 0);

    // 之后照常记住新的位置
    await tester.dragFrom(const Offset(700, 500), const Offset(0, -400));
    await tester.pumpAndSettle();
    final offset = replies(tester).pixels;
    expect(offset, greaterThan(300));
    await tester.changeSize(foldedPortrait);
    await tester.changeSize(unfoldedLandscape);
    expect(replies(tester).pixels, offset);
  });

  testWidgets('横屏打开后合上，滚过歌曲卡片时标题照常显示', (tester) async {
    await open(tester, unfoldedLandscape);
    expect(titleShown(tester), isFalse);
    await tester.changeSize(foldedPortrait);
    expect(titleShown(tester), isFalse);
    await tester.dragFrom(const Offset(200, 500), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(titleShown(tester), isTrue);
    await tester.dragFrom(const Offset(200, 200), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(titleShown(tester), isFalse);
  });
}

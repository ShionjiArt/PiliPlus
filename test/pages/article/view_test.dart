import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/dynamic/article_type.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/article/controller.dart';
import 'package:PiliPlus/pages/article/view.dart';
import 'package:PiliPlus/pages/video/reply/widgets/reply_item_grpc.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../common/dyn/dyn_page_tester.dart';

class _ArticleController extends ArticleController {
  @override
  Future<bool> queryOpus(String opusId) async {
    opusData = DynamicItemModel.fromOpusJson({
      'item': {
        'id_str': '1',
        'modules': [
          {
            'module_type': 'MODULE_TYPE_CONTENT',
            'module_content': {
              'paragraphs': [
                for (var i = 0; i < 40; i++)
                  {
                    'para_type': 1,
                    'text': {
                      'nodes': [
                        {
                          'type': 'TEXT_NODE_TYPE_WORD',
                          'word': {'words': '第$i段'},
                        },
                      ],
                    },
                  },
              ],
            },
          },
        ],
      },
    });
    commentId = 1;
    summary.title = '标题';
    return true;
  }

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isEnd) return;
    isEnd = true;
    count.value = 60;
    loadingState.value = Success(fakeReplies(60));
  }
}

void main() {
  initDynPageTest();

  Future<void> open(
    WidgetTester tester,
    Size size, {
    bool viewComment = false,
  }) {
    tester.setSize(size);
    return tester.openPage(
      () => const ArticlePage(),
      arguments: {
        'id': '1',
        'type': ArticleType.opus,
        if (viewComment) 'viewComment': true,
      },
      put: () => Get.put<ArticleController>(_ArticleController(), tag: 'opus1'),
    );
  }

  Finder paragraph(int i) =>
      find.textContaining('第$i段', findRichText: true, skipOffstage: false);

  double top(WidgetTester tester, Finder finder) =>
      tester.getTopLeft(finder).dy;

  ScrollPosition body(WidgetTester tester) => tester.positionOf(
    find.textContaining('段', findRichText: true, skipOffstage: false).first,
  );

  final reply = find.byType(ReplyItemGrpc);

  ScrollPosition replies(WidgetTester tester) => tester.positionOf(reply.first);

  const left = Offset(200, 500);
  const right = Offset(700, 500);

  testWidgets('设置里关掉操作栏时只留发评论按钮', (tester) async {
    Future<void> openWithStats() async {
      await open(tester, foldedPortrait);
      Get.find<ArticleController>(tag: 'opus1')
          .stats
          .value = ModuleStatModel.fromJson(
        const {},
      );
      await tester.pumpAndSettle();
    }

    await openWithStats();
    expect(find.text('收藏'), findsOne);
    expect(find.byType(FloatingActionButton), findsOne);
    Get.back();
    await tester.pumpAndSettle();

    // 不能 await：测试的假时钟里等不到写盘完成，值已经在内存里了
    GStorage.setting.put(SettingBoxKey.showDynActionBar, false);
    addTearDown(() {
      GStorage.setting.delete(SettingBoxKey.showDynActionBar);
    });
    await openWithStats();
    for (final size in [unfoldedPortrait, unfoldedLandscape]) {
      await tester.changeSize(size);
      expect(find.text('收藏'), findsNothing, reason: '$size');
      expect(find.byType(FloatingActionButton), findsOne, reason: '$size');
    }
  });

  testWidgets('横屏右栏的评论，合上再展开后回到原来的位置', (tester) async {
    await open(tester, unfoldedLandscape);
    await tester.dragFrom(right, const Offset(0, -400));
    await tester.pumpAndSettle();
    final offset = replies(tester).pixels;
    expect(offset, greaterThan(300));

    await tester.changeSize(foldedPortrait);
    await tester.changeSize(unfoldedLandscape);
    expect(replies(tester).pixels, offset);
    expect(body(tester).pixels, 0);
  });

  testWidgets('合上后换了排序，再展开时右栏从头开始', (tester) async {
    await open(tester, unfoldedLandscape);
    for (var i = 0; i < 8; i++) {
      await tester.dragFrom(right, const Offset(0, -450));
      await tester.pumpAndSettle();
    }
    expect(replies(tester).pixels, greaterThan(3000));

    await tester.changeSize(foldedPortrait);
    final controller = Get.find<ArticleController>(tag: 'opus1');
    controller.loadingState.value = Success(fakeReplies(20, prefix: '最新'));
    await tester.pumpAndSettle();
    await tester.changeSize(unfoldedLandscape);
    expect(replies(tester).pixels, 0);
  });

  testWidgets('横屏时刷新评论，右栏不重建', (tester) async {
    await open(tester, foldedPortrait);
    await tester.changeSize(unfoldedLandscape);
    final list = Scrollable.of(tester.element(reply.first));
    final controller = Get.find<ArticleController>(tag: 'opus1');
    controller.loadingState.value = Success(fakeReplies(20, prefix: '最新'));
    // 整页重建一次
    await tester.changeSize(const Size(940, 678));
    expect(Scrollable.of(tester.element(reply.first)), same(list));
  });

  testWidgets('普通打开时正文位置保住，正文顺序正常', (tester) async {
    await open(tester, unfoldedLandscape);
    await tester.dragFrom(left, const Offset(0, -300));
    await tester.pumpAndSettle();
    final offset = body(tester).pixels;
    expect(offset, greaterThan(200));

    for (final size in [foldedPortrait, unfoldedLandscape]) {
      await tester.changeSize(size);
      expect(body(tester).pixels, offset, reason: '$size');
      expect(
        top(tester, paragraph(15)),
        lessThan(top(tester, paragraph(16))),
        reason: '$size',
      );
    }
  });

  testWidgets('从「查看评论」打开，转横屏时正文从头正序排，转回竖屏仍停在评论', (tester) async {
    await open(tester, foldedPortrait, viewComment: true);
    final firstReply = top(tester, reply.first);
    expect(firstReply, lessThan(200));

    await tester.changeSize(unfoldedLandscape);
    expect(body(tester).pixels, 0);
    expect(body(tester).minScrollExtent, 0);
    expect(top(tester, paragraph(0)), greaterThan(0));
    expect(top(tester, paragraph(0)), lessThan(top(tester, paragraph(1))));

    await tester.changeSize(foldedPortrait);
    expect(top(tester, reply.first), firstReply);
    // 往上翻是正文的末尾，顺序正常
    await tester.dragFrom(const Offset(200, 200), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(top(tester, paragraph(38)), lessThan(top(tester, paragraph(39))));
    expect(top(tester, paragraph(39)), lessThan(top(tester, reply.first)));
  });

  testWidgets('从「查看评论」打开，横屏读过正文后转回竖屏，停在正文的位置', (tester) async {
    await open(tester, unfoldedLandscape, viewComment: true);
    await tester.dragFrom(left, const Offset(0, -300));
    await tester.pumpAndSettle();
    final offset = body(tester).pixels;
    expect(offset, greaterThan(200));

    await tester.changeSize(foldedPortrait);
    expect(body(tester).pixels, offset);
    expect(top(tester, paragraph(15)), lessThan(top(tester, paragraph(16))));
  });
}

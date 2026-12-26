import 'package:PiliPlus/grpc/bilibili/app/dynamic/v2.pb.dart'
    show DynamicItem, Module, ModuleAuthor, UserInfo;
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/common/dyn/like_list/controller.dart';
import 'package:PiliPlus/pages/common/dyn/like_list/widgets/item.dart';
import 'package:PiliPlus/pages/common/dyn/repost_list/controller.dart';
import 'package:PiliPlus/pages/common/dyn/repost_list/widgets/item.dart';
import 'package:PiliPlus/pages/dynamics/widgets/dynamic_panel.dart';
import 'package:PiliPlus/pages/dynamics_detail/controller.dart';
import 'package:PiliPlus/pages/dynamics_detail/view.dart';
import 'package:PiliPlus/pages/video/reply/widgets/reply_item_grpc.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../common/dyn/dyn_page_tester.dart';

class _DynController extends DynamicDetailController {
  _DynController() : super(count: 60);

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isEnd) return;
    isEnd = true;
    loadingState.value = Success(fakeReplies(60));
  }
}

class _RepostController extends DynRepostController {
  _RepostController() : super('1', count: 60);

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isEnd) return;
    // 标签页在 build 里开始加载
    await null;
    isEnd = true;
    loadingState.value = Success([
      for (var i = 0; i < 60; i++)
        DynamicItem(
          modules: [
            Module(
              moduleType: .module_author,
              moduleAuthor: ModuleAuthor(author: UserInfo(name: '用户$i')),
            ),
          ],
        ),
    ]);
  }
}

class _LikeController extends DynLikeController {
  _LikeController() : super('1', count: 60);

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isEnd) return;
    await null;
    isEnd = true;
    loadingState.value = Success([
      for (var i = 0; i < 60; i++) ModuleAuthor(author: UserInfo(name: '用户$i')),
    ]);
  }
}

void main() {
  initDynPageTest();

  final text = List.generate(60, (i) => '第$i段正文，长一点才能滚动，长一点才能滚动').join('\n');

  Future<void> open(WidgetTester tester, Size size) {
    tester.setSize(size);
    return tester.openPage(
      () => const DynamicDetailPage(),
      arguments: {
        'item': DynamicItemModel.fromJson({
          'id_str': '1',
          'type': 'DYNAMIC_TYPE_WORD',
          'basic': {'comment_id_str': '1', 'comment_type': 17},
          'modules': {
            'module_author': {'mid': 1, 'name': '作者', 'face': ''},
            'module_dynamic': {
              'desc': {
                'text': text,
                'rich_text_nodes': [
                  {
                    'type': 'RICH_TEXT_NODE_TYPE_TEXT',
                    'orig_text': text,
                    'text': text,
                  },
                ],
              },
            },
            'module_stat': {
              'comment': {'count': 60},
              'forward': {'count': 0},
              'like': {'count': 0},
            },
          },
        }),
      },
      put: () => Get
        ..put<DynamicDetailController>(_DynController(), tag: '1')
        ..put<DynRepostController>(_RepostController(), tag: '1')
        ..put<DynLikeController>(_LikeController(), tag: '1'),
    );
  }

  ScrollPosition body(WidgetTester tester) =>
      tester.positionOf(find.byType(DynamicPanel, skipOffstage: false));

  ScrollPosition replies(WidgetTester tester) =>
      tester.positionOf(find.byType(ReplyItemGrpc).first);

  /// 上下拖动正文或评论，返回停下后的位置
  Future<double> scroll(
    WidgetTester tester,
    ScrollPosition Function(WidgetTester) position,
    Offset from,
    double distance,
  ) async {
    await tester.dragFrom(from, Offset(0, -distance));
    await tester.pumpAndSettle();
    return position(tester).pixels;
  }

  const left = Offset(200, 500);
  const right = Offset(700, 500);
  const middle = Offset(230, 500);

  testWidgets('设置里关掉操作栏时只留发评论按钮，按钮进了竖状态栏就都不显示', (tester) async {
    // 不能 await：测试的假时钟里等不到写盘完成，值已经在内存里了
    GStorage.setting.put(SettingBoxKey.showDynActionBar, false);
    addTearDown(() {
      IOSNativeTabBar.pageActionsVisible.value = false;
      GStorage.setting.delete(SettingBoxKey.showDynActionBar);
    });
    await open(tester, foldedPortrait);
    for (final size in [unfoldedPortrait, unfoldedLandscape, foldedPortrait]) {
      await tester.changeSize(size);
      expect(find.text('转发'), findsNothing, reason: '$size');
      expect(find.byType(FloatingActionButton), findsOne, reason: '$size');
    }

    IOSNativeTabBar.pageActionsVisible.value = true;
    await tester.pumpAndSettle();
    expect(find.text('转发'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('操作栏默认显示，按钮进了竖状态栏时只去掉发评论按钮', (tester) async {
    addTearDown(() => IOSNativeTabBar.pageActionsVisible.value = false);
    await open(tester, foldedPortrait);
    expect(find.text('分享'), findsOne);
    expect(find.byType(FloatingActionButton), findsOne);

    IOSNativeTabBar.pageActionsVisible.value = true;
    await tester.pumpAndSettle();
    expect(find.text('分享'), findsOne);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('横屏在看正文时合上，正文停在原来的位置，再展开也一样', (tester) async {
    await open(tester, unfoldedLandscape);
    final offset = await scroll(tester, body, left, 400);
    expect(offset, greaterThan(300));

    await tester.changeSize(foldedPortrait);
    expect(body(tester).pixels, offset);

    await tester.changeSize(unfoldedLandscape);
    expect(body(tester).pixels, offset);
    expect(replies(tester).pixels, 0);
  });

  testWidgets('横屏在看评论时合上，竖屏停在评论原来的位置', (tester) async {
    await open(tester, unfoldedLandscape);
    final bodyOffset = await scroll(tester, body, left, 200);
    final offset = await scroll(tester, replies, right, 400);
    expect(offset, greaterThan(300));

    await tester.changeSize(foldedPortrait);
    // 正文在上面，已经滚完
    expect(body(tester).extentAfter, 0);
    expect(replies(tester).pixels, offset);

    // 再展开：两栏都回到合上之前
    await tester.changeSize(unfoldedLandscape);
    expect(body(tester).pixels, bodyOffset);
    expect(replies(tester).pixels, offset);

    // 没有再滚动过，合上还是停在评论
    await tester.changeSize(foldedPortrait);
    expect(replies(tester).pixels, offset);
  });

  testWidgets('评论滚到底时合上，不会停在列表末尾之外', (tester) async {
    await open(tester, unfoldedLandscape);
    // 前面的评论长短不一，总高度滚到后面才准
    for (var i = 0; i < 40; i++) {
      await tester.dragFrom(right, const Offset(0, -450));
      await tester.pumpAndSettle();
    }
    expect(replies(tester).extentAfter, 0);
    final landscapeEnd = replies(tester).pixels;

    await tester.changeSize(foldedPortrait);
    // 竖屏时每行更宽，列表更短
    expect(replies(tester).maxScrollExtent, lessThan(landscapeEnd));
    expect(replies(tester).extentAfter, 0);
    expect(replies(tester).outOfRange, isFalse);
  });

  testWidgets('两栏都滚动过时，合上后显示最后滚动的那一栏', (tester) async {
    await open(tester, unfoldedLandscape);
    final offset = await scroll(tester, replies, right, 400);
    final bodyOffset = await scroll(tester, body, left, 300);

    await tester.changeSize(foldedPortrait);
    expect(body(tester).pixels, bodyOffset);

    // 竖屏时看不到评论，展开后仍回到原来的位置
    await tester.changeSize(unfoldedLandscape);
    expect(body(tester).pixels, bodyOffset);
    expect(replies(tester).pixels, offset);
  });

  testWidgets('竖屏看正文时转横屏，正文停在原来的位置', (tester) async {
    await open(tester, unfoldedPortrait);
    final offset = await scroll(tester, body, middle, 300);

    await tester.changeSize(unfoldedLandscape);
    expect(body(tester).pixels, offset);
    expect(replies(tester).pixels, 0);
  });

  testWidgets('竖屏看评论时转横屏，评论停在原来的位置', (tester) async {
    await open(tester, foldedPortrait);
    // 滚过整个正文
    body(tester).jumpTo(body(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    final offset = await scroll(tester, replies, middle, 350);
    expect(offset, greaterThan(300));

    await tester.changeSize(unfoldedLandscape);
    expect(replies(tester).pixels, offset);
    // 正文比竖屏时短，停在末尾
    expect(body(tester).extentAfter, 0);

    await tester.changeSize(foldedPortrait);
    expect(replies(tester).pixels, offset);
  });

  // 合上竖屏时，手指放在正文或评论上往下拖，一直回到最上面
  Future<void> scrollToTop(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await scroll(tester, body, const Offset(230, 200), -400);
    }
    expect(body(tester).pixels, 0);
  }

  testWidgets('合上后把评论滑回顶部，再展开时评论在顶部', (tester) async {
    await open(tester, unfoldedLandscape);
    for (var i = 0; i < 4; i++) {
      await scroll(tester, replies, right, 400);
    }
    final offset = replies(tester).pixels;
    expect(offset, greaterThan(1000));
    await tester.changeSize(foldedPortrait);
    expect(replies(tester).pixels, offset);

    await scrollToTop(tester);
    await tester.changeSize(unfoldedLandscape);
    expect(body(tester).pixels, 0);
    expect(replies(tester).pixels, 0);
  });

  testWidgets('合上后点状态栏回到最上面，再展开时两栏都在顶部', (tester) async {
    await open(tester, unfoldedLandscape);
    await scroll(tester, body, left, 200);
    await scroll(tester, replies, right, 400);
    await tester.changeSize(foldedPortrait);

    // 不是手指滑动，只有位置变化
    body(tester).animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.linear,
    );
    await tester.pumpAndSettle();
    await tester.changeSize(unfoldedLandscape);
    expect(body(tester).pixels, 0);
    expect(replies(tester).pixels, 0);
  });

  testWidgets('合上后读完正文又滑到评论，再展开时正文在末尾', (tester) async {
    await open(tester, unfoldedLandscape);
    final bodyOffset = await scroll(tester, body, left, 200);
    await scroll(tester, replies, right, 400);
    await tester.changeSize(foldedPortrait);
    for (var i = 0; i < 4; i++) {
      await scroll(tester, body, const Offset(230, 200), -400);
    }
    expect(body(tester).extentAfter, greaterThan(100));
    for (var i = 0; i < 6; i++) {
      await scroll(tester, body, middle, 400);
    }
    expect(body(tester).extentAfter, 0);
    final offset = replies(tester).pixels;
    expect(offset, greaterThan(500));

    await tester.changeSize(unfoldedLandscape);
    expect(body(tester).pixels, greaterThan(bodyOffset));
    expect(body(tester).extentAfter, 0);
    expect(replies(tester).pixels, offset);
  });

  for (final scrolled in [false, true]) {
    testWidgets(
      '合上后换了排序，再展开时评论从头开始${scrolled ? '（合上后滑过正文）' : ''}',
      (tester) async {
        await open(tester, unfoldedLandscape);
        for (var i = 0; i < 8; i++) {
          await scroll(tester, replies, right, 450);
        }
        expect(replies(tester).pixels, greaterThan(3000));
        await scroll(tester, body, left, 100);

        await tester.changeSize(foldedPortrait);
        if (scrolled) await scroll(tester, body, middle, 100);
        final offset = body(tester).pixels;
        final controller = Get.find<DynamicDetailController>(tag: '1');
        controller.loadingState.value = Success(
          fakeReplies(20, prefix: '最新'),
        );
        await tester.pumpAndSettle();

        await tester.changeSize(unfoldedLandscape);
        expect(body(tester).pixels, offset);
        expect(replies(tester).pixels, 0);
      },
    );
  }

  testWidgets('被别的页面盖住时开合，返回后位置还在', (tester) async {
    await open(tester, unfoldedLandscape);
    final bodyOffset = await scroll(tester, body, left, 200);
    final offset = await scroll(tester, replies, right, 400);

    Get.toNamed('/other');
    await tester.pumpAndSettle();
    await tester.changeSize(foldedPortrait);
    Get.back();
    await tester.pumpAndSettle();
    expect(replies(tester).pixels, offset);

    Get.toNamed('/other');
    await tester.pumpAndSettle();
    await tester.changeSize(unfoldedLandscape);
    await tester.changeSize(foldedPortrait);
    await tester.changeSize(unfoldedLandscape);
    Get.back();
    await tester.pumpAndSettle();
    expect(body(tester).pixels, bodyOffset);
    expect(replies(tester).pixels, offset);
  });

  testWidgets('被别的页面盖住时转了一圈，正文靠近末尾时位置也不变', (tester) async {
    await open(tester, unfoldedPortrait);
    // 左栏宽一点，正文不多换行：盖住时如果按横屏恢复，会被截断
    Get.find<DynamicDetailController>(tag: '1').ratio = 0.7;
    body(tester).jumpTo(body(tester).maxScrollExtent - 60);
    await tester.pumpAndSettle();
    final offset = body(tester).pixels;

    Get.toNamed('/other');
    await tester.pumpAndSettle();
    await tester.changeSize(unfoldedLandscape);
    await tester.changeSize(unfoldedPortrait);
    Get.back();
    await tester.pumpAndSettle();
    expect(body(tester).pixels, offset);
  });

  testWidgets('转发、赞的列表合上后也停在原来的位置', (tester) async {
    await open(tester, unfoldedLandscape);
    for (final (index, item) in const [
      (0, DynRepostItem),
      (2, DynLikeItem),
    ]) {
      await tester.tap(find.byType(Tab).at(index));
      await tester.pumpAndSettle();
      ScrollPosition list(WidgetTester tester) =>
          tester.positionOf(find.byType(item).first);
      final offset = await scroll(tester, list, right, 400);
      expect(offset, greaterThan(300));

      await tester.changeSize(foldedPortrait);
      expect(body(tester).extentAfter, 0);
      expect(list(tester).pixels, offset);

      await tester.changeSize(unfoldedLandscape);
      expect(list(tester).pixels, offset);
    }
  });
}

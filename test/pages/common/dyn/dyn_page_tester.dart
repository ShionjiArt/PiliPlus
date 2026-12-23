import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 动态详情、音乐、文章这类「正文 + 评论」页面的测试：用真实的页面，换成
/// 假的数据，模拟 iPhone Duo 开合、旋转
void initDynPageTest() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('dyn_page_test');
    appSupportDirPath = tempDir.path;
    await GStorage.init();
  });

  // 不等 Hive.close：测试的假时钟里写过的盒子关不掉
  tearDownAll(() => tempDir.deleteSync(recursive: true));

  tearDown(Get.reset);
}

/// 展开横屏：正文在左，评论在右
const unfoldedLandscape = Size(932, 678);

/// 展开竖屏
const unfoldedPortrait = Size(678, 932);

/// 合上竖屏，自动模式合上后一定是竖屏
const foldedPortrait = Size(466, 678);

extension DynPageTester on WidgetTester {
  void setSize(Size size) {
    view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(view.reset);
  }

  /// 开合或旋转，等位置恢复、动画结束
  Future<void> changeSize(Size size) async {
    setSize(size);
    await pumpAndSettle();
  }

  /// 打开 [page]，[put] 里放好假的 controller
  Future<void> openPage(
    Widget Function() page, {
    required VoidCallback put,
    dynamic arguments,
    Map<String, String>? parameters,
  }) async {
    await pumpWidget(
      GetMaterialApp(
        initialRoute: '/',
        getPages: [
          GetPage(name: '/', page: () => const Scaffold()),
          GetPage(
            name: '/page',
            page: () {
              put();
              return page();
            },
          ),
          GetPage(name: '/other', page: () => const Scaffold()),
        ],
      ),
    );
    Get.toNamed('/page', arguments: arguments, parameters: parameters);
    await pumpAndSettle();
  }

  /// [finder] 里最近的一层列表
  ScrollPosition positionOf(Finder finder) =>
      Scrollable.of(element(finder)).position;
}

/// 长短不一的评论，[prefix] 加序号是内容
List<ReplyInfo> fakeReplies(int count, {String prefix = '评论'}) => [
  for (var i = 0; i < count; i++)
    ReplyInfo(
      id: Int64(i + 1),
      oid: Int64(1),
      mid: Int64(1),
      content: Content(
        message: '$prefix$i ${List.filled(i % 4, '更长的评论内容').join()}',
      ),
      member: Member(name: '用户$i'),
      memberV2: MemberV2(basic: MemberV2_Basic(name: '用户$i')),
    ),
];

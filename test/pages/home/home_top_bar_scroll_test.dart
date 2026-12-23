import 'dart:io';

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/models/user/info.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/pages/home/view.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

/// 不发网络请求，默认设置：上滑时首页顶栏跟手收起
class _MainController extends MainController {
  @override
  // ignore: must_call_super
  void onInit() => barOffset = RxDouble(0.0);

  @override
  // ignore: must_call_super
  void onClose() {}
}

class _HomeController extends HomeController {
  @override
  // ignore: must_call_super
  void onInit() {
    hideTopBar = true;
    tabs = [];
    tabController = TabController(length: 0, vsync: this);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('home_top_bar_test');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.userInfo = await Hive.openBox<UserInfoData>('userInfo');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  late MainController main;
  late ScrollController list;

  setUp(() {
    Get.put(AccountService());
    main = Get.put<MainController>(_MainController());
    Get.put<HomeController>(_HomeController());
    list = ScrollController();
  });

  tearDown(() {
    IOSNativeTabBar.toolsShown.value = false;
    list.dispose();
    Get.reset();
  });

  /// 首页各标签的列表要联网，这里放一个普通列表，把它的滚动通知交给首页
  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Row(
            children: [
              const Expanded(child: HomePage()),
              Expanded(
                child: Builder(
                  builder: (context) =>
                      NotificationListener<ScrollNotification>(
                        onNotification: (notification) => tester
                            .widget<NotificationListener<ScrollNotification>>(
                              find
                                  .descendant(
                                    of: find.byType(HomePage),
                                    matching: find.byType(
                                      NotificationListener<ScrollNotification>,
                                    ),
                                  )
                                  .first,
                            )
                            .onNotification!(notification),
                        child: ListView.builder(
                          controller: list,
                          itemExtent: 100,
                          itemCount: 100,
                          itemBuilder: (_, i) => Text('$i'),
                        ),
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// 慢慢拖动 [dy]，返回列表实际滚动的距离
  Future<double> drag(WidgetTester tester, double dy) async {
    final before = list.offset;
    final gesture = await tester.startGesture(const Offset(600, 300));
    // 第一步就越过触发滚动的最小距离
    await gesture.moveBy(Offset(0, dy / 2));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, dy / 20));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    return list.offset - before;
  }

  testWidgets('有顶栏时：先收起顶栏，列表内容不动', (tester) async {
    await pumpHome(tester);
    await drag(tester, -40);
    expect(main.barOffset!.value, moreOrLessEquals(40, epsilon: 1));
    expect(list.offset, moreOrLessEquals(0, epsilon: 1));
  });

  testWidgets('有竖状态栏时首页没有顶栏，列表一开始就跟手，换方向也是', (tester) async {
    IOSNativeTabBar.toolsShown.value = true;
    await pumpHome(tester);

    expect(await drag(tester, -200), moreOrLessEquals(200, epsilon: 1));
    expect(await drag(tester, 40), moreOrLessEquals(-40, epsilon: 1));
    expect(await drag(tester, -40), moreOrLessEquals(40, epsilon: 1));
  });

  testWidgets('开合后顶栏重新出现时是展开的', (tester) async {
    IOSNativeTabBar.toolsShown.value = true;
    await pumpHome(tester);
    await drag(tester, -200);
    expect(main.barOffset!.value, Style.topBarHeight);

    IOSNativeTabBar.toolsShown.value = false;
    expect(main.barOffset!.value, 0);
  });
}

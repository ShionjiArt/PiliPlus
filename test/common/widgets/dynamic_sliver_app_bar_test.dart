import 'package:PiliPlus/common/widgets/dynamic_sliver_app_bar/dynamic_sliver_app_bar.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 用户主页、话题页的可折叠头部：展开竖屏（iPhone Duo）时标题栏在状态栏
/// 那一行里，吸顶的高度和回调给出的位置都要跟着它，开合、旋转后重新算
void main() {
  const unfolded = Size(678, 932);
  const unfoldedPadding = FakeViewPadding(top: 59, bottom: 34);
  const region = TopBarRegion(
    height: 59,
    padding: EdgeInsets.only(top: 7.5, left: 24, right: 120),
    extent: 44,
    center: 29.5,
    minTop: 0,
  );
  const folded = Size(466, 678);
  const foldedPadding = FakeViewPadding(right: 84, bottom: 34);
  // 56pt 的标题栏在状态栏那一行里居中：29.5 - 28 = 1.5
  const rowTop = 1.5;
  const contentHeight = 200.0;

  setUp(() {
    AppBar.statusBarRowPadding = IOSNativeTabBar.statusBarRowPadding;
  });

  tearDown(() {
    AppBar.statusBarRowPadding = null;
    IOSNativeTabBar.topBarRegion.value = null;
  });

  void setPosture(
    WidgetTester tester,
    Size size,
    FakeViewPadding padding, {
    TopBarRegion? topBarRegion,
  }) {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = padding
      ..viewPadding = padding;
    IOSNativeTabBar.topBarRegion.value = topBarRegion;
  }

  const titleKey = Key('title');
  const contentKey = Key('content');
  const firstKey = Key('first');

  testWidgets('吸顶高度和回调跟着标题栏的位置，开合后重新算', (tester) async {
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final controller = ScrollController();
    addTearDown(controller.dispose);
    ({double height, double topPadding})? layout;
    // 和话题页一样，头部背景里的内容从标题栏的顶边开始排
    Widget header(BuildContext context) => DynamicSliverAppBar.medium(
      automaticallyImplyLeading: false,
      maxExtent: layout?.height,
      layoutCallback: (height, topPadding) =>
          layout = (height: height, topPadding: topPadding),
      title: const SizedBox(key: titleKey, height: 20, width: 50),
      flexibleSpace: Padding(
        padding: EdgeInsets.only(
          top: IOSNativeTabBar.appBarTop(
            context,
            safeTop: MediaQuery.viewPaddingOf(context).top,
          ),
        ),
        child: const SizedBox(
          key: contentKey,
          height: contentHeight,
          child: Align(alignment: .bottomLeft, child: Text('粉丝数')),
        ),
      ),
    );

    setPosture(tester, unfolded, unfoldedPadding, topBarRegion: region);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => TopBarRegionScope(child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => CustomScrollView(
              controller: controller,
              slivers: [
                header(context),
                const SliverToBoxAdapter(
                  child: SizedBox(key: firstKey, height: 3000),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    double top(Key key) => tester.getTopLeft(find.byKey(key)).dy;
    double titleOpacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byKey(titleKey, skipOffstage: false),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;

    // 旁白能不能摸到头部最下面的内容
    bool reachable() =>
        find.semantics.byLabel('粉丝数').evaluate().isNotEmpty;

    double backgroundOpacity() => tester
        .widget<FlexibleSpaceHeaderOpacity>(
          find.byType(FlexibleSpaceHeaderOpacity),
        )
        .opacity;

    /// 在顶部和滚过头部两种位置各查一次，[barTop] 是标题栏的顶边
    Future<void> check(String posture, double barTop) async {
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(top(contentKey), barTop, reason: posture);
      expect(top(firstKey), barTop + contentHeight, reason: posture);
      expect(titleOpacity(), 0, reason: posture);
      expect(reachable(), isTrue, reason: posture);
      expect(layout, (
        height: barTop + contentHeight,
        topPadding: barTop,
      ), reason: posture);

      // 差一点到吸顶：标题还没出现
      const collapsed = contentHeight - kToolbarHeight;
      controller.jumpTo(collapsed - 1);
      await tester.pumpAndSettle();
      expect(titleOpacity(), 0, reason: posture);

      // 正好吸顶：下面的内容贴着标题栏，标题出现，在标题栏里垂直居中
      controller.jumpTo(collapsed);
      await tester.pumpAndSettle();
      expect(top(firstKey), barTop + kToolbarHeight, reason: posture);
      expect(titleOpacity(), 1, reason: posture);
      expect(backgroundOpacity(), 0, reason: posture);
      expect(reachable(), isFalse, reason: posture);
      expect(
        tester.getCenter(find.byKey(titleKey)).dy,
        barTop + kToolbarHeight / 2,
        reason: posture,
      );
    }

    await check('展开竖屏', rowTop);

    // 滚过头部时合上，停在吸顶状态
    setPosture(tester, folded, foldedPadding);
    await tester.pumpAndSettle();
    expect(titleOpacity(), 1);
    await check('合上竖屏', 0);

    // 展开后系统给的位置晚到：先按顶部安全区，再挪进状态栏那一行
    setPosture(tester, unfolded, unfoldedPadding);
    await tester.pumpAndSettle();
    await check('展开，位置未到', 59);
    // 这时头部正好收起。宽度没变，只有高度和顶边变了，不用再滚动就要更新
    IOSNativeTabBar.topBarRegion.value = region;
    await tester.pumpAndSettle();
    expect(top(firstKey), rowTop + kToolbarHeight);
    expect(titleOpacity(), 1);
    expect(backgroundOpacity(), 0);
    await check('展开，位置到达', rowTop);
    semantics.dispose();
  });
}

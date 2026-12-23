import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 标题栏放进状态栏那一行的补丁（lib/scripts/material/app_bar_status_bar_row.patch）
void main() {
  // 展开竖屏：状态栏只占右上角，标题栏放进这一行
  const unfolded = Size(678, 932);
  const unfoldedPadding = FakeViewPadding(top: 59, bottom: 34);
  const region = TopBarRegion(
    height: 59,
    padding: EdgeInsets.only(top: 7.5, left: 24, right: 120),
    extent: 44,
    center: 29.5,
    minTop: 0,
  );
  // 合上竖屏：竖状态栏在右边
  const folded = Size(466, 678);
  const foldedPadding = FakeViewPadding(right: 84, bottom: 34);
  // 展开横屏：竖状态栏在左边
  const unfoldedLandscape = Size(932, 678);
  const landscapePadding = FakeViewPadding(left: 84, bottom: 21);

  setUp(() {
    AppBar.statusBarRowPadding = IOSNativeTabBar.statusBarRowPadding;
    AppBar.hideImpliedBackButton = IOSNativeTabBar.hidesPageBackButton;
  });

  tearDown(() {
    AppBar.statusBarRowPadding = null;
    AppBar.hideImpliedBackButton = null;
    IOSNativeTabBar.topBarRegion.value = null;
    IOSNativeTabBar.backAvailable.value = false;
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
    // 有竖状态栏时返回键在里面，标题栏里的去掉
    IOSNativeTabBar.backAvailable.value = topBarRegion == null;
  }

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    addTearDown(tester.view.reset);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        builder: (context, child) =>
            TopBarRegionScope(child: NativeBackScope(child: child!)),
        home: const Scaffold(),
      ),
    );
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
    await tester.pumpAndSettle();
  }

  PreferredSizeWidget tabs() => const PreferredSize(
    preferredSize: Size.fromHeight(48),
    child: _Stateful(),
  );

  for (final externalFocus in [true, false]) {
    for (final withBottom in [true, false]) {
      testWidgets(
        '开合、旋转时标题里的输入框不重建，键盘不收起'
        '（${externalFocus ? '外部' : '内部'} FocusNode，'
        '${withBottom ? '有' : '没有'} bottom）',
        (tester) async {
          setPosture(
            tester,
            unfolded,
            unfoldedPadding,
            topBarRegion: region,
          );
          final focusNode = externalFocus ? FocusNode() : null;
          if (focusNode != null) addTearDown(focusNode.dispose);
          await pumpPage(
            tester,
            Scaffold(
              appBar: AppBar(
                title: TextField(focusNode: focusNode),
                bottom: withBottom ? tabs() : null,
              ),
            ),
          );

          // 展开竖屏：标题栏在状态栏那一行里，不在它下面
          final field = find.byType(TextField);
          expect(tester.getCenter(field).dy, lessThan(59));

          await tester.tap(field);
          await tester.pump();
          await tester.enterText(field, 'abc');
          final state = tester.state<EditableTextState>(
            find.byType(EditableText),
          );
          final bottomState = withBottom
              ? tester.state(find.byType(_Stateful))
              : null;
          expect(tester.testTextInput.isVisible, isTrue);
          tester.testTextInput.log.clear();

          Future<void> check(String posture) async {
            await tester.pumpAndSettle();
            expect(
              tester.state(find.byType(EditableText)),
              same(state),
              reason: posture,
            );
            if (withBottom) {
              expect(
                tester.state(find.byType(_Stateful)),
                same(bottomState),
                reason: posture,
              );
            }
            expect(state.textEditingValue.text, 'abc');
            expect(state.widget.focusNode.hasFocus, isTrue);
            // 输入连接没有断开过，键盘一直开着
            expect(tester.testTextInput.isVisible, isTrue, reason: posture);
            expect(
              tester.testTextInput.log.map((e) => e.method),
              isNot(
                anyOf(
                  contains('TextInput.clearClient'),
                  contains('TextInput.hide'),
                ),
              ),
              reason: posture,
            );
          }

          setPosture(tester, folded, foldedPadding);
          await check('合上');
          setPosture(
            tester,
            unfolded,
            unfoldedPadding,
            topBarRegion: region,
          );
          await check('展开');
          setPosture(tester, unfoldedLandscape, landscapePadding);
          await check('转横屏');

          // 系统给的位置比旋转后的第一次布局晚到
          setPosture(tester, unfolded, unfoldedPadding);
          await check('转竖屏');
          IOSNativeTabBar.topBarRegion.value = region;
          await check('位置到达');
        },
      );
    }
  }

  testWidgets('标题栏的位置：状态栏那一行里，或顶部安全区下面', (tester) async {
    setPosture(tester, unfolded, unfoldedPadding, topBarRegion: region);
    const titleKey = Key('title');
    await pumpPage(
      tester,
      Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          titleSpacing: 0,
          centerTitle: false,
          title: const SizedBox(
            key: titleKey,
            width: double.infinity,
            height: 40,
          ),
          bottom: tabs(),
        ),
        body: const SizedBox.expand(key: Key('body')),
      ),
    );
    Rect rect(Key key) => tester.getRect(find.byKey(key));
    Rect bottom() => tester.getRect(find.byType(_Stateful));

    // 56pt 的标题栏在这一行里居中：29.5 - 28 = 1.5
    expect(rect(titleKey), const Rect.fromLTRB(24, 9.5, 678 - 120, 49.5));
    // 标签栏不避开圆角和状态栏
    expect(bottom(), const Rect.fromLTRB(0, 57.5, 678, 105.5));
    expect(rect(const Key('body')).top, 105.5);

    setPosture(tester, folded, foldedPadding);
    await tester.pumpAndSettle();
    expect(rect(titleKey), const Rect.fromLTRB(0, 8, 466 - 84, 48));
    expect(bottom(), const Rect.fromLTRB(0, 56, 466 - 84, 104));
    expect(rect(const Key('body')).top, 104);

    // 普通 iPhone：在顶部安全区下面
    setPosture(tester, const Size(402, 874), unfoldedPadding);
    await tester.pumpAndSettle();
    expect(rect(titleKey), const Rect.fromLTRB(0, 59 + 8, 402, 59 + 48));
    expect(rect(const Key('body')).top, 59 + 104);
  });

  testWidgets('没装钩子（Android、桌面）或不是主标题栏时，组件树和原来一样', (
    tester,
  ) async {
    setPosture(tester, const Size(402, 874), unfoldedPadding);

    /// 标题栏里 SafeArea 和 Padding 的个数
    Future<(int, int)> count({required bool primary}) async {
      await tester.pumpWidget(const SizedBox());
      await pumpPage(
        tester,
        Scaffold(
          appBar: AppBar(
            primary: primary,
            automaticallyImplyLeading: false,
            title: const SizedBox(),
          ),
        ),
      );
      int find_(Type type) => find
          .descendant(of: find.byType(AppBar), matching: find.byType(type))
          .evaluate()
          .length;
      return (find_(SafeArea), find_(Padding));
    }

    final (safeAreas, paddings) = await count(primary: true);
    final secondary = await count(primary: false);
    AppBar.statusBarRowPadding = null;
    // SafeArea 自己也有一个 Padding
    expect(await count(primary: true), (1, paddings - 2));
    expect(safeAreas, 1);
    expect(await count(primary: false), secondary);
    expect(secondary, (0, paddings - 3));
  });
}

class _Stateful extends StatefulWidget {
  const _Stateful();

  @override
  State<_Stateful> createState() => _StatefulState();
}

class _StatefulState extends State<_Stateful> {
  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: double.infinity, height: 48);
}

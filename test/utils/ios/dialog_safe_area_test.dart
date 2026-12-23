import 'package:PiliPlus/common/widgets/custom_toast.dart';
import 'package:PiliPlus/common/widgets/image/image_save.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:PiliPlus/utils/update.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const screen = Size(466, 800);

  setUp(() {
    DialogRoute.safeAreaBuilder = IOSNativeTabBar.dialogSafeArea;
    // 不从设置里读
    CustomToast.toastOpacity = 1;
  });

  tearDown(() {
    DialogRoute.safeAreaBuilder = null;
    IOSNativeTabBar.verticalBarHidden.value = false;
  });

  /// 合上时竖屏：右边是 84pt 的竖状态栏，底部是 Home 条
  Future<void> open(
    WidgetTester tester, {
    double contentHeight = 100,
    FakeViewPadding padding = const FakeViewPadding(right: 84, bottom: 34),
    Widget? content,
    bool sheet = false,
    Size size = screen,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = padding
      ..viewPadding = padding;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => sheet
                ? IOSNativeTabBar.showSheet<void>(
                    context: context,
                    builder: (_) => content!,
                  )
                : showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('播放信息'),
                      content:
                          content ??
                          SizedBox(height: contentHeight, width: 1000),
                    ),
                  ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  // 按钮里也有 Material，对话框自己的在最前面
  Rect dialogRect(WidgetTester tester) => tester.getRect(
    find
        .descendant(of: find.byType(Dialog), matching: find.byType(Material))
        .first,
  );

  final cover = find.byType(NetworkImgLayer);

  Rect coverRect(WidgetTester tester) => tester.getRect(cover);

  testWidgets('centers on the screen when the vertical bar is hidden', (
    tester,
  ) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    await open(tester);

    final rect = dialogRect(tester);
    expect(rect.center.dx, screen.width / 2);
    // 两边都留出竖状态栏的宽度，碰不到它一端的摄像头
    expect(rect.left, 84);
    expect(rect.right, screen.width - 84);
  });

  testWidgets('lets a tall dialog use the full height', (tester) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    await open(tester, contentHeight: 2000);

    final rect = dialogRect(tester);
    // 只有对话框自己的 24pt 边距和底部的 Home 条
    expect(rect.top, 24);
    expect(rect.bottom, screen.height - 34 - 24);
    expect(rect.right, screen.width - 84);
  });

  testWidgets('uses the full height in folded landscape', (tester) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    await open(
      tester,
      size: const Size(678, 466),
      contentHeight: 2000,
      padding: const FakeViewPadding(left: 84, bottom: 21),
    );

    final rect = dialogRect(tester);
    expect(rect.top, 24);
    expect(rect.bottom, 466 - 21 - 24);
    expect(rect.center.dx, 678 / 2);
  });

  testWidgets('keeps clear of the vertical bar while it is shown', (
    tester,
  ) async {
    await open(tester);

    final rect = dialogRect(tester);
    expect(rect.left, 40);
    expect(rect.right, screen.width - 84 - 40);
  });

  testWidgets('follows the vertical bar when it hides', (tester) async {
    await open(tester);
    expect(dialogRect(tester).right, screen.width - 84 - 40);

    IOSNativeTabBar.verticalBarHidden.value = true;
    await tester.pumpAndSettle();
    expect(dialogRect(tester).center.dx, screen.width / 2);
  });

  testWidgets('keeps the dialog state when the vertical bar hides or shows', (
    tester,
  ) async {
    // 开合时竖状态栏会隐藏或恢复；对话框里有状态的内容（测速、输入框）
    // 不能因此被重建
    var created = 0;
    await open(
      tester,
      content: _Stateful(onInit: () => created++),
    );
    expect(created, 1);
    final state = tester.state(find.byType(_Stateful));

    IOSNativeTabBar.verticalBarHidden.value = true;
    await tester.pumpAndSettle();
    IOSNativeTabBar.verticalBarHidden.value = false;
    await tester.pumpAndSettle();

    expect(created, 1);
    expect(tester.state(find.byType(_Stateful)), same(state));
  });

  testWidgets('is unchanged on a normal iPhone', (tester) async {
    await open(
      tester,
      padding: const FakeViewPadding(top: 62, bottom: 34),
    );

    final rect = dialogRect(tester);
    expect(rect.left, 40);
    expect(rect.right, screen.width - 40);
    // 和 Flutter 默认的 SafeArea 一样，在上下安全区之间居中
    expect(rect.center.dy, (62 + screen.height - 34) / 2);
  });

  // 合上横屏：竖状态栏在左边
  const landscapeBar = FakeViewPadding(left: 84, bottom: 21);

  /// 文字离 ListTile 左边的距离：竖状态栏的安全区留在 MediaQuery 里时，
  /// ListTile 会再让开一次，变成 16 + 84
  double textInset(WidgetTester tester) =>
      tester.getTopLeft(find.text('Player')).dx -
      tester.getTopLeft(find.byType(ListTile)).dx;

  const tile = SizedBox(
    width: 300,
    child: ListTile(title: Text('Player')),
  );

  testWidgets('list tiles in a dialog do not move right of the hidden bar', (
    tester,
  ) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    await open(tester, padding: landscapeBar, content: tile);

    expect(textInset(tester), 16);
    // 对话框内容的 24pt 加 ListTile 的 16pt
    expect(
      tester.getTopLeft(find.text('Player')).dx - dialogRect(tester).left,
      40,
    );
  });

  testWidgets('list tiles in a sheet do not move right of the hidden bar', (
    tester,
  ) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    await open(tester, padding: landscapeBar, content: tile, sheet: true);

    expect(textInset(tester), 16);
  });

  testWidgets('a sheet still keeps clear of the bar while it is shown', (
    tester,
  ) async {
    await open(tester, padding: landscapeBar, content: tile, sheet: true);

    expect(tester.getRect(find.byType(BottomSheet)).left, 84);
    expect(textInset(tester), 16);
  });

  /// 画在 SmartDialog 自己的全屏浮层里的内容，不经过 [DialogRoute]
  Future<void> openInSmartDialog(
    WidgetTester tester,
    WidgetBuilder builder, {
    FakeViewPadding padding = const FakeViewPadding(right: 84, bottom: 34),
    Size size = screen,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = padding
      ..viewPadding = padding;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [FlutterSmartDialog.observer],
        builder: FlutterSmartDialog.init(),
        home: const Scaffold(),
      ),
    );
    SmartDialog.show(builder: builder);
    await tester.pumpAndSettle();
  }

  Future<void> openUpdateDialog(
    WidgetTester tester, {
    FakeViewPadding padding = const FakeViewPadding(right: 84, bottom: 34),
    Size size = screen,
  }) => openInSmartDialog(
    tester,
    padding: padding,
    size: size,
    (context) => Update.buildDialog(
      context,
      {
        'tag_name': 'duo-2.2.1-6',
        'body': '- 更新说明里比较长的一行，合上竖屏时要换行，不能伸进竖状态栏\n' * 20,
      },
      isAuto: true,
    ),
  );

  testWidgets('the update dialog keeps clear of the vertical bar', (
    tester,
  ) async {
    await openUpdateDialog(tester);

    final rect = dialogRect(tester);
    expect(rect.left, 40);
    expect(rect.right, lessThanOrEqualTo(screen.width - 84 - 40));
    // 最右边的按钮也在对话框里
    expect(
      tester.getRect(find.widgetWithText(TextButton, '取消')).right,
      lessThan(rect.right),
    );
  });

  testWidgets('the update dialog is centered when the vertical bar is hidden', (
    tester,
  ) async {
    IOSNativeTabBar.verticalBarHidden.value = true;
    await openUpdateDialog(tester);

    expect(dialogRect(tester).center.dx, screen.width / 2);
  });

  testWidgets('the update dialog fits in folded landscape', (tester) async {
    await openUpdateDialog(
      tester,
      size: const Size(678, 466),
      padding: landscapeBar,
    );

    final rect = dialogRect(tester);
    expect(rect.left, greaterThanOrEqualTo(84 + 40));
    expect(rect.bottom, lessThanOrEqualTo(466 - 21 - 24));
  });

  /// 长按视频卡片弹出的封面
  Future<Rect> openCover(
    WidgetTester tester, {
    Size size = screen,
    FakeViewPadding padding = const FakeViewPadding(right: 84, bottom: 34),
    bool pgc = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = padding
      ..viewPadding = padding;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
    (pgc ? showPgcCover : imageSaveDialog)(
      title: null,
      cover: null,
      bvid: 'BV1',
    );
    await tester.pumpAndSettle();
    return coverRect(tester);
  }

  testWidgets('the cover card keeps clear of the vertical bar', (tester) async {
    final rect = await openCover(tester);
    expect(rect.left, 20);
    expect(rect.right, screen.width - 84 - 20);

    // 竖状态栏隐藏时在整个屏幕里居中，碰不到摄像头
    final element = tester.element(cover);
    IOSNativeTabBar.verticalBarHidden.value = true;
    await tester.pumpAndSettle();
    expect(coverRect(tester).left, 84);
    expect(coverRect(tester).right, screen.width - 84);
    expect(tester.element(cover), same(element));
  });

  // 番剧、影视的竖版封面本来就碰不到竖状态栏，大小不能变
  for (final (name, size, padding) in [
    ('folded portrait', screen, const FakeViewPadding(right: 84, bottom: 34)),
    ('folded landscape', const Size(678, 466), landscapeBar),
  ]) {
    testWidgets('a portrait cover keeps its size in $name', (tester) async {
      final rect = await openCover(
        tester,
        size: size,
        padding: padding,
        pgc: true,
      );
      expect(rect.width, moreOrLessEquals(466 * 0.8 * 0.75 - 24));
      expect(rect.center.dx, size.width / 2);
      expect(rect.left, greaterThanOrEqualTo(padding.left));
      expect(rect.right, lessThanOrEqualTo(size.width - padding.right));

      IOSNativeTabBar.verticalBarHidden.value = true;
      await tester.pumpAndSettle();
      expect(coverRect(tester), rect);
    });
  }

  testWidgets('the cover card is unchanged on a normal iPhone', (tester) async {
    final rect = await openCover(
      tester,
      padding: const FakeViewPadding(top: 62, bottom: 34),
    );
    expect(rect.left, 20);
    expect(rect.right, screen.width - 20);

    // 点卡片外面照常关闭
    await tester.tapAt(const Offset(10, 700));
    await tester.pumpAndSettle();
    expect(cover, findsNothing);
  });

  /// 底部提示和「登录失败」提示框，画在 SmartDialog 的全屏浮层里
  for (final (name, build) in [
    ('toast', CustomToast.new),
    ('login warning', NotifyWarning.new),
  ]) {
    /// 提示的背景
    Rect background(WidgetTester tester) => tester.getRect(
      find
          .ancestor(of: find.byType(Text), matching: find.byType(Container))
          .first,
    );

    testWidgets('a long $name wraps clear of the vertical bar, centered', (
      tester,
    ) async {
      await openInSmartDialog(
        tester,
        (_) => build('登录失败，请检查cookie是否正确，账号未登录' * 2),
      );
      final rect = background(tester);
      expect(rect.right, lessThanOrEqualTo(screen.width - 84 - 16));
      expect(rect.center.dx, screen.width / 2);

      // 位置不随竖状态栏隐藏变化
      IOSNativeTabBar.verticalBarHidden.value = true;
      await tester.pumpAndSettle();
      expect(background(tester), rect);
    });

    testWidgets('a short $name keeps its size', (tester) async {
      await openInSmartDialog(tester, (_) => build('已复制'));
      final onDuo = background(tester);
      expect(onDuo.center.dx, screen.width / 2);

      // 没有左右安全区的设备
      tester.view.resetPadding();
      tester.view.resetViewPadding();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Center(child: build('已复制'))),
        ),
      );
      final plain = background(tester);
      expect(onDuo.size, plain.size);
    });
  }
}

class _Stateful extends StatefulWidget {
  const _Stateful({required this.onInit});

  final VoidCallback onInit;

  @override
  State<_Stateful> createState() => _StatefulState();
}

class _StatefulState extends State<_Stateful> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 200, height: 80);
}

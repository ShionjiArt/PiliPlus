import 'package:PiliPlus/common/widgets/gesture/edge_back_gesture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

// 手势只在 iOS 上启用；测试里用 debugDefaultTargetPlatformOverride 模拟 iOS，
// 在任何主机上都能跑。
final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

// 测试窗口 800 x 600。左缘 48pt 内、内置 Cupertino 手势（20pt）之外起手。
const _edgeStart = Offset(30, 300);

/// 补丁 SDK（iOS）的 `LocalHistoryEntry(popGestureEnabled: true)`。
/// 没打 iOS 补丁的 SDK 没有这个参数，返回 null。
LocalHistoryEntry? _sheetEntry({VoidCallback? onRemove}) {
  try {
    return Function.apply(
      LocalHistoryEntry.new,
      const [],
      {#popGestureEnabled: true, #onRemove: onRemove},
    ) as LocalHistoryEntry;
  } on NoSuchMethodError {
    return null;
  }
}

final bool _patchedSdk = _sheetEntry() != null;

/// 打开第一页，再推入用 [EdgeBackGesture] 包着的第二页。
Future<(NavigatorState, PageRoute<void>)> _pumpPages(
  WidgetTester tester, {
  Widget Function(Widget child)? wrap,
  Widget body = const Center(child: Text('second')),
}) async {
  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigatorKey,
      home: const Scaffold(body: Center(child: Text('first'))),
    ),
  );
  final route = MaterialPageRoute<void>(
    builder: (_) {
      final Widget page = Scaffold(body: body);
      return EdgeBackGesture(child: wrap?.call(page) ?? page);
    },
  );
  navigatorKey.currentState!.push(route);
  await tester.pumpAndSettle();
  expect(route.isCurrent, isTrue);
  return (navigatorKey.currentState!, route);
}

/// 慢慢拖：每 100ms 动一步，松手时速度不会被当成快甩。
class _SlowDrag {
  _SlowDrag._(this._tester, this.gesture);

  static Future<_SlowDrag> start(WidgetTester tester, Offset at) async =>
      _SlowDrag._(tester, await tester.startGesture(at));

  final WidgetTester _tester;
  final TestGesture gesture;
  Duration _time = Duration.zero;

  Future<void> moveBy(Offset offset, {int steps = 1}) async {
    final step = offset / steps.toDouble();
    for (var i = 0; i < steps; i++) {
      _time += const Duration(milliseconds: 100);
      await gesture.moveBy(step, timeStamp: _time);
      await _tester.pump();
    }
  }

  Future<void> up() async {
    _time += const Duration(milliseconds: 100);
    await gesture.up(timeStamp: _time);
    await _tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('左缘起手拖过一半松手，返回上一页', (tester) async {
    final (navigator, route) = await _pumpPages(tester);

    final drag = await _SlowDrag.start(tester, _edgeStart);
    // 第一步 40pt 用来认领（不计入位移），之后的 440pt 让页面跟手移动。
    await drag.moveBy(const Offset(40, 0));
    await drag.moveBy(const Offset(440, 0), steps: 11);
    expect(navigator.userGestureInProgress, isTrue);
    expect(route.animation!.value, closeTo(1 - 440 / 800, 0.01));

    await drag.up();
    expect(find.text('second'), findsNothing);
    expect(find.text('first'), findsOneWidget);
    expect(navigator.userGestureInProgress, isFalse);
  }, variant: _ios);

  testWidgets('拖得短，松手弹回', (tester) async {
    final (navigator, route) = await _pumpPages(tester);

    final drag = await _SlowDrag.start(tester, _edgeStart);
    await drag.moveBy(const Offset(40, 0));
    await drag.moveBy(const Offset(120, 0), steps: 3);
    expect(navigator.userGestureInProgress, isTrue);
    expect(route.animation!.value, closeTo(1 - 120 / 800, 0.01));

    await drag.up();
    expect(find.text('second'), findsOneWidget);
    expect(route.isCurrent, isTrue);
    expect(route.animation!.value, 1.0);
    expect(navigator.userGestureInProgress, isFalse);
  }, variant: _ios);

  testWidgets('在 48pt 之外起手，不触发', (tester) async {
    final (navigator, route) = await _pumpPages(tester);

    final drag = await _SlowDrag.start(tester, const Offset(60, 300));
    await drag.moveBy(const Offset(480, 0), steps: 12);
    expect(navigator.userGestureInProgress, isFalse);
    expect(route.animation!.value, 1.0);

    await drag.up();
    expect(find.text('second'), findsOneWidget);
    expect(route.isCurrent, isTrue);
  }, variant: _ios);

  testWidgets('PopScope(canPop: false) 时不返回，也不吞掉页面里的横向拖动', (
    tester,
  ) async {
    var popInvoked = 0;
    var innerDragStarts = 0;
    final (navigator, route) = await _pumpPages(
      tester,
      wrap: (child) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) => popInvoked++,
        child: child,
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => innerDragStarts++,
        child: const Center(child: Text('second')),
      ),
    );

    final drag = await _SlowDrag.start(tester, _edgeStart);
    // 先每次 2pt 地小步移动：允许返回时边缘手势 6pt 就会抢在页面的
    // 横向拖动（18pt）之前认领。
    await drag.moveBy(const Offset(24, 0), steps: 12);
    await drag.moveBy(const Offset(456, 0), steps: 12);
    expect(navigator.userGestureInProgress, isFalse);
    expect(route.animation!.value, 1.0);
    // 相当于全屏时播放器的快进/快退：边缘手势不参与，拖动归页面自己。
    expect(innerDragStarts, 1);

    await drag.up();
    expect(find.text('second'), findsOneWidget);
    expect(route.isCurrent, isTrue);
    expect(popInvoked, 0);
    expect(navigator.userGestureInProgress, isFalse);
  }, variant: _ios);

  testWidgets('拖动中页面被移除，不报错，用户手势收尾', (tester) async {
    final (navigator, route) = await _pumpPages(tester);

    final drag = await _SlowDrag.start(tester, _edgeStart);
    await drag.moveBy(const Offset(40, 0));
    await drag.moveBy(const Offset(200, 0), steps: 5);
    expect(navigator.userGestureInProgress, isTrue);

    navigator.removeRoute(route);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(navigator.userGestureInProgress, isFalse);

    await drag.moveBy(const Offset(100, 0), steps: 2);
    await drag.up();
    expect(tester.takeException(), isNull);
    expect(find.text('second'), findsNothing);
    expect(find.text('first'), findsOneWidget);
    expect(navigator.userGestureInProgress, isFalse);
  }, variant: _ios);

  testWidgets('拖动中页面被代码关掉，松手后跟着退出', (tester) async {
    final (navigator, route) = await _pumpPages(tester);

    final drag = await _SlowDrag.start(tester, _edgeStart);
    await drag.moveBy(const Offset(40, 0));
    await drag.moveBy(const Offset(80, 0), steps: 2);
    expect(navigator.userGestureInProgress, isTrue);

    navigator.pop();
    final valueAfterPop = route.animation!.value;
    // 这次移动会先于 pop 发出的指针取消送达，页面不能再跟着它动，
    // 否则退出动画会被停住，页面卡在半路。
    await drag.moveBy(const Offset(-40, 0));
    expect(route.animation!.value, lessThanOrEqualTo(valueAfterPop));
    await drag.up();
    expect(tester.takeException(), isNull);
    expect(find.text('second'), findsNothing);
    expect(find.text('first'), findsOneWidget);
    expect(navigator.userGestureInProgress, isFalse);
  }, variant: _ios);

  testWidgets('偏纵向的滑动不认领，列表照常滚动', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final (navigator, route) = await _pumpPages(
      tester,
      body: ListView.builder(
        controller: controller,
        itemExtent: 50,
        itemCount: 100,
        itemBuilder: (_, i) => Text('item $i'),
      ),
    );

    // 每步右移 2、上移 3.5：偏离竖直约 30°。横向 6pt 先于纵向 18pt 到，
    // 但横向分量小于纵向分量，不算返回。
    final drag = await _SlowDrag.start(tester, const Offset(30, 500));
    await drag.moveBy(const Offset(40, -70), steps: 20);
    expect(navigator.userGestureInProgress, isFalse);
    expect(route.animation!.value, 1.0);
    expect(controller.offset, greaterThan(0));

    await drag.up();
    expect(route.isCurrent, isTrue);
  }, variant: _ios);

  testWidgets('向左的滑动不认领，交给页面里的横向手势', (tester) async {
    var innerDragStarts = 0;
    final (navigator, route) = await _pumpPages(
      tester,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => innerDragStarts++,
        child: const Center(child: Text('second')),
      ),
    );

    final drag = await _SlowDrag.start(tester, const Offset(40, 300));
    await drag.moveBy(const Offset(-30, 0), steps: 3);
    expect(innerDragStarts, 1);
    expect(navigator.userGestureInProgress, isFalse);

    await drag.up();
    expect(route.isCurrent, isTrue);
    expect(route.animation!.value, 1.0);
  }, variant: _ios);

  testWidgets('非跟手的过渡样式下不启用', (tester) async {
    final previous = Get.rootController.defaultTransition;
    Get.rootController.defaultTransition = Transition.fade;
    addTearDown(() => Get.rootController.defaultTransition = previous);
    final (navigator, route) = await _pumpPages(tester);

    final drag = await _SlowDrag.start(tester, _edgeStart);
    await drag.moveBy(const Offset(480, 0), steps: 12);
    expect(navigator.userGestureInProgress, isFalse);
    expect(route.animation!.value, 1.0);

    await drag.up();
    expect(route.isCurrent, isTrue);
  }, variant: _ios);

  testWidgets(
    '开着底部面板时，拖过 28pt 才认领，松手连面板带页面一起返回',
    (tester) async {
      final (navigator, route) = await _pumpPages(tester);
      var removed = 0;
      route.addLocalHistoryEntry(_sheetEntry(onRemove: () => removed++)!);
      await tester.pump();

      final drag = await _SlowDrag.start(tester, _edgeStart);
      await drag.moveBy(const Offset(20, 0));
      expect(navigator.userGestureInProgress, isFalse);
      await drag.moveBy(const Offset(20, 0));
      expect(navigator.userGestureInProgress, isTrue);
      await drag.moveBy(const Offset(440, 0), steps: 11);

      await drag.up();
      expect(removed, 1);
      expect(find.text('second'), findsNothing);
      expect(find.text('first'), findsOneWidget);
      expect(navigator.userGestureInProgress, isFalse);
    },
    variant: _ios,
    skip: !_patchedSdk,
  );

  testWidgets('不允许手势返回的本地历史（如抽屉）不触发', (tester) async {
    final (navigator, route) = await _pumpPages(tester);
    route.addLocalHistoryEntry(LocalHistoryEntry());
    await tester.pump();

    final drag = await _SlowDrag.start(tester, _edgeStart);
    await drag.moveBy(const Offset(480, 0), steps: 12);
    expect(navigator.userGestureInProgress, isFalse);
    expect(route.animation!.value, 1.0);

    await drag.up();
    expect(route.isCurrent, isTrue);
    expect(route.willHandlePopInternally, isTrue);
  }, variant: _ios);

  testWidgets('非 iOS 不启用', (tester) async {
    final (navigator, route) = await _pumpPages(tester);

    final drag = await _SlowDrag.start(tester, _edgeStart);
    await drag.moveBy(const Offset(480, 0), steps: 12);
    expect(navigator.userGestureInProgress, isFalse);
    expect(route.animation!.value, 1.0);

    await drag.up();
    expect(route.isCurrent, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

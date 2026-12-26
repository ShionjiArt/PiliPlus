import 'package:PiliPlus/common/widgets/gesture/edge_back_gesture.dart';
import 'package:PiliPlus/common/widgets/gesture/immediate_tap_gesture_recognizer.dart';
import 'package:PiliPlus/common/widgets/gesture/player_gesture_recognizer.dart';
import 'package:PiliPlus/common/widgets/gesture/two_finger_double_tap_gesture_recognizer.dart';
import 'package:flutter/gestures.dart';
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

/// 和播放器一样登记手势的画面（见 pl_player 的 `_onPointerDown`），用 iOS 上的
/// 触发距离：测试跑在电脑上，`Platform.isIOS` 是 false
class _Player extends StatefulWidget {
  const _Player({this.isLive = false, this.twoFingerDoubleTap = true});

  final bool isLive;
  final bool twoFingerDoubleTap;

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  int taps = 0;
  int doubleTaps = 0;
  int twoFingerDoubleTaps = 0;
  int scaleStarts = 0;
  int longPresses = 0;
  double scale = 1;

  late final _tap = ImmediateTapGestureRecognizer(onTapUp: (_) => taps++);
  late final _doubleTap = DoubleTapGestureRecognizer()
    ..onDoubleTapDown = ((_) => doubleTaps++);
  late final _longPress = LongPressGestureRecognizer(
    duration: const Duration(milliseconds: 300),
  )..onLongPressStart = ((_) => longPresses++);
  late final _twoFinger = TwoFingerDoubleTapGestureRecognizer(
    onTwoFingerDoubleTap: () => twoFingerDoubleTaps++,
  );
  late final _scale =
      PlayerScaleGestureRecognizer(
          dragStartBehavior: .start,
          twoFingerTapWindow: widget.twoFingerDoubleTap
              ? PlayerScaleGestureRecognizer.kTwoFingerTapWindow
              : Duration.zero,
        )
        ..gestureSettings = playerGestureSettings(isIOS: true)
        ..onStart = ((_) => scaleStarts++)
        ..onUpdate = ((details) => scale = details.scale);

  @override
  void dispose() {
    _tap.dispose();
    _doubleTap.dispose();
    _longPress.dispose();
    _twoFinger.dispose();
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: .opaque,
    onPointerDown: (event) {
      _tap.addPointer(event);
      if (!widget.isLive) {
        _doubleTap.addPointer(event);
        _longPress.addPointer(event);
      }
      if (widget.twoFingerDoubleTap) _twoFinger.addPointer(event);
      _scale.addPointer(event);
    },
    child: const SizedBox.expand(),
  );
}

void main() {
  // 真机上滑得快时，一次移动就有十几 pt
  for (final step in [5.0, 9.5, 12.0, 17.0]) {
    testWidgets('视频页：在画面上从左缘右滑能返回（每次移动 ${step}pt）', (
      tester,
    ) async {
      final (navigator, route) = await _pumpPages(
        tester,
        body: const _Player(),
      );
      final player = tester.state<_PlayerState>(find.byType(_Player));

      final drag = await _SlowDrag.start(tester, _edgeStart);
      await drag.moveBy(Offset(step * 4, 0), steps: 4);
      expect(navigator.userGestureInProgress, isTrue);
      expect(player.scaleStarts, 0);
      await drag.moveBy(const Offset(480, 0), steps: 12);
      await drag.up();
      expect(route.isCurrent, isFalse);
    }, variant: _ios);
  }

  testWidgets('直播间：在画面上从左缘 20pt 内右滑能返回（系统内置手势）', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('first')),
      ),
    );
    final route = MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: _Player(isLive: true)),
    );
    navigatorKey.currentState!.push(route);
    await tester.pumpAndSettle();
    final player = tester.state<_PlayerState>(find.byType(_Player));

    final drag = await _SlowDrag.start(tester, const Offset(10, 300));
    await drag.moveBy(const Offset(48, 0), steps: 4);
    expect(navigatorKey.currentState!.userGestureInProgress, isTrue);
    expect(player.scaleStarts, 0);
    await drag.moveBy(const Offset(480, 0), steps: 12);
    await drag.up();
    expect(route.isCurrent, isFalse);
  }, variant: _ios);

  testWidgets('两根手指放在画面上慢慢捏，是缩放，不是长按倍速或返回', (
    tester,
  ) async {
    final (navigator, route) = await _pumpPages(tester, body: const _Player());
    final player = tester.state<_PlayerState>(find.byType(_Player));

    // 一根手指在左缘 48pt 内
    final left = await tester.startGesture(_edgeStart, pointer: 1);
    final right = await tester.startGesture(const Offset(400, 300), pointer: 2);
    await tester.pump(const Duration(milliseconds: 500));
    expect(player.longPresses, 0);

    for (var i = 0; i < 10; i++) {
      await left.moveBy(const Offset(8, 0));
      await right.moveBy(const Offset(-8, 0));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(player.longPresses, 0);
    expect(navigator.userGestureInProgress, isFalse);
    expect(player.scale, lessThan(0.8));
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    expect(route.isCurrent, isTrue);
  }, variant: _ios);

  for (final twoFingerDoubleTap in [true, false]) {
    testWidgets('两根手指刚放下就捏，也是缩放（双指双击开关弹幕：$twoFingerDoubleTap）', (
      tester,
    ) async {
      final (navigator, route) = await _pumpPages(
        tester,
        body: _Player(twoFingerDoubleTap: twoFingerDoubleTap),
      );
      final player = tester.state<_PlayerState>(find.byType(_Player));

      final left = await tester.startGesture(_edgeStart, pointer: 1);
      final right = await tester.startGesture(
        const Offset(400, 300),
        pointer: 2,
      );
      // 一次只动 2pt，左边那根手指 6pt 时边缘返回也想认领
      for (var i = 0; i < 40; i++) {
        await left.moveBy(const Offset(2, 0));
        await right.moveBy(const Offset(-2, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(navigator.userGestureInProgress, isFalse);
      expect(player.longPresses, 0);
      expect(player.scaleStarts, 1);
      expect(player.scale, lessThan(0.8));
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      expect(route.isCurrent, isTrue);
      expect(player.twoFingerDoubleTaps, 0);
    }, variant: _ios);
  }

  for (final isLive in [false, true]) {
    testWidgets('${isLive ? '直播间' : '视频页'}：双指双击只触发开关弹幕', (
      tester,
    ) async {
      final (_, route) = await _pumpPages(
        tester,
        body: _Player(isLive: isLive),
      );
      final player = tester.state<_PlayerState>(find.byType(_Player));

      // 两根手指先后放下、先后抬起，抬起前各抖一下
      Future<void> tap() async {
        final first = await tester.startGesture(const Offset(300, 300));
        await tester.pump(const Duration(milliseconds: 20));
        final second = await tester.startGesture(const Offset(380, 300));
        await tester.pump(const Duration(milliseconds: 60));
        await first.moveBy(const Offset(1, 2));
        await second.moveBy(const Offset(1, 2));
        await first.up();
        await tester.pump(const Duration(milliseconds: 15));
        await second.up();
        await tester.pump(const Duration(milliseconds: 120));
      }

      await tap();
      expect(player.twoFingerDoubleTaps, 0);
      await tap();
      await tester.pump(const Duration(milliseconds: 500));
      expect(player.twoFingerDoubleTaps, 1);
      expect(player.taps, 0);
      expect(player.doubleTaps, 0);
      expect(player.longPresses, 0);
      expect(player.scaleStarts, 0);
      expect(route.isCurrent, isTrue);
    }, variant: _ios);
  }

  testWidgets('长按倍速、双击暂停和单击照常', (tester) async {
    await _pumpPages(tester, body: const _Player());
    final player = tester.state<_PlayerState>(find.byType(_Player));

    final press = await tester.startGesture(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 320));
    expect(player.longPresses, 1);
    await press.up();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 500));
    expect(player.taps, 1);
    expect(player.doubleTaps, 0);

    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 500));
    expect(player.doubleTaps, 1);
    expect(player.twoFingerDoubleTaps, 0);
    expect(player.scaleStarts, 0);
  }, variant: _ios);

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

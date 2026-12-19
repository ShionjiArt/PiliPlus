import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 视频页的宽边缘右滑返回，转场跟手。
///
/// 背景：iOS 的系统返回手势只在左缘 20pt 内起手才识别（Flutter
/// `_kBackGestureWidth`），而本仓库在原生层关掉了 UIKit 的
/// `interactivePopGestureRecognizer`（`SceneDelegate.swift:532`：只有一个
/// 视图控制器，返回由 Flutter 处理）。Duo 合上外屏单手操作时起手点常落在
/// 20pt 之外，右滑经常没有反应。
///
/// 做法与 Flutter 内置的 Cupertino 返回手势一致：
///
/// - 在左侧 [edgeWidth]（默认 48pt）内起手，并且当前页面允许手势返回时才参与
///   竞争。判断与内置手势相同（`popGestureEnabled || popGestureEnabled_`）：
///   全屏、横屏未开横屏适配、桌面小窗等由 PopScope 拦住返回时不参与，
///   播放器的手势照常；
/// - 向右、且偏离水平不超过 45° 地移动 6pt 就认领，抢在播放器的 Pan（18pt）
///   之前。纵向和向左的滑动不认领，交给列表滚动、亮度/音量和横向列表；
///   页面上开着底部面板（楼中楼、AI 总结等）时同内置手势一样要 28pt；
/// - 认领后直接驱动当前路由的 [AnimationController]，
///   页面与下层页面都跟着手指移动，而不是松手才跳；
/// - 松手时按速度与位置决定完成返回还是弹回（同 `_CupertinoBackGestureController`），
///   返回时连同底部面板一起关掉；
/// - 只在页面过渡是水平跟手的样式（native、cupertino）时启用，
///   其他样式（淡入、上下滑、无动画等）拖动时画面和手指对不上。
class EdgeBackGesture extends StatefulWidget {
  const EdgeBackGesture({
    super.key,
    required this.child,
    this.edgeWidth = 48,
  });

  final Widget child;

  /// 左侧条带宽度（逻辑像素）。合上外屏约 390pt 宽，48pt 约占 12%。
  final double edgeWidth;

  @override
  State<EdgeBackGesture> createState() => _EdgeBackGestureState();
}

/// 没有底部面板时，认领需要的横向位移。
const double _kAcceptSlop = 6;

/// 开着底部面板时认领需要的横向位移，同内置手势（`touchSlop: 28`）。
const double _kAcceptSlopWithSheet = 28;

const double _kMinFlingVelocity = 1.0; // screens / second
const Curve _kCurve = Curves.fastEaseInToSlowEaseOut;
const Duration _kDuration = Duration(milliseconds: 350);

class _EdgeBackGestureState extends State<EdgeBackGesture> {
  ModalRoute<dynamic>? _route;
  _BackGesture? _backGesture;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    // 拖动中被销毁（例如页面被移除）。识别器由 RawGestureDetector 销毁，
    // 之后不会再有回调，这里把用户手势收尾。
    _backGesture?.abandon();
    _backGesture = null;
    super.dispose();
  }

  // 只有这几种过渡是水平跟手的（native 在 iOS 上就是 Cupertino 过渡）。
  static bool _followsFinger(Transition transition) => switch (transition) {
    Transition.native ||
    Transition.cupertino ||
    Transition.cupertinoDialog => true,
    _ => false,
  };

  /// 手指按下时调用：返回 null 表示现在不能手势返回，识别器不参与竞争；
  /// 否则返回认领需要的横向位移。
  double? _acceptSlop() {
    if (!mounted || _backGesture != null) return null;
    final route = _route;
    if (route is! PageRoute<dynamic> || route.isFirst || !route.isCurrent) {
      return null;
    }
    if (!_followsFinger(Get.defaultTransition)) return null;
    // 与内置 Cupertino 手势相同：isFirst、PopScope 拦截（doNotPop）、
    // 有本地历史（底部面板）、转场没结束时都为 false。
    if (route.popGestureEnabled) return _kAcceptSlop;
    // 开着允许手势返回的底部面板时，内置手势走补丁 SDK 的 popGestureEnabled_
    // （同样会被 PopScope 拦住）。
    if (_sheetAllowsPopGesture(route)) return _kAcceptSlopWithSheet;
    return null;
  }

  void _onStart(DragStartDetails details) {
    if (_backGesture != null) return;
    final route = _route;
    if (route is! PageRoute<dynamic> || route.navigator == null) return;
    // ignore: invalid_use_of_protected_member
    final controller = route.controller;
    if (controller == null || controller.isDismissed) return;
    _backGesture = _BackGesture(route, controller);
  }

  double get _width => (context.size ?? MediaQuery.sizeOf(context)).width;

  void _onUpdate(DragUpdateDetails details) {
    final gesture = _backGesture;
    if (gesture == null) return;
    final width = _width;
    if (width == 0) return;
    gesture.dragUpdate((details.primaryDelta ?? details.delta.dx) / width);
  }

  void _onEnd(DragEndDetails details) {
    final gesture = _backGesture;
    if (gesture == null) return;
    _backGesture = null;
    final width = _width;
    gesture.dragEnd(
      width == 0 ? 0.0 : details.velocity.pixelsPerSecond.dx / width,
    );
  }

  void _onCancel() {
    final gesture = _backGesture;
    if (gesture == null) return;
    _backGesture = null;
    gesture.dragEnd(0.0);
  }

  @override
  Widget build(BuildContext context) {
    // Android 有系统返回手势，这里只补 iOS 缺的那一段。
    if (defaultTargetPlatform != TargetPlatform.iOS) return widget.child;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _EdgeDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_EdgeDragRecognizer>(
              () => _EdgeDragRecognizer(debugOwner: this),
              (instance) => instance
                ..edgeWidth = widget.edgeWidth
                ..acceptSlop = _acceptSlop
                ..onlyAcceptDragOnThreshold = true
                ..onStart = _onStart
                ..onUpdate = _onUpdate
                ..onEnd = _onEnd
                ..onCancel = _onCancel,
            ),
      },
      child: widget.child,
    );
  }
}

/// 补丁 SDK 的 `ModalRoute.popGestureEnabled_`：开着允许手势返回的底部面板，
/// 并且没有被 PopScope 拦住。
///
/// 这个 getter 只在 iOS 的 SDK 补丁（`bottom_sheet_ios_flutter.patch`）里有，
/// Android、桌面编译时没有，所以不能直接引用，按名字动态取。
bool _sheetAllowsPopGesture(ModalRoute<dynamic> route) {
  if (!route.willHandlePopInternally) return false;
  try {
    return (route as dynamic).popGestureEnabled_ == true;
  } on NoSuchMethodError {
    return false;
  }
}

/// 一次返回手势：驱动路由的 controller，松手时决定返回还是弹回。
///
/// 照 `_CupertinoBackGestureController` 写。
class _BackGesture {
  _BackGesture(this.route, this.controller) : navigator = route.navigator! {
    controller.stop();
    navigator.didStartUserGesture();
  }

  final ModalRoute<dynamic> route;
  final AnimationController controller;
  final NavigatorState navigator;

  /// [delta] 为屏幕宽度的比例，向右为正。
  void dragUpdate(double delta) {
    // 拖动中页面被别处关掉或盖住了：不再改 controller，以免停住它的退出动画。
    if (!route.isCurrent) return;
    controller.value -= delta;
  }

  /// [velocity] 为每秒多少个屏幕宽度，向右为正。
  void dragEnd(double velocity) {
    final bool isCurrent = route.isCurrent;
    final bool animateForward;
    if (!isCurrent) {
      // 拖动中页面已被别处关掉：还在栈里就复位，否则跟着退出。
      animateForward = route.isActive;
    } else if (velocity.abs() >= _kMinFlingVelocity) {
      // 向右甩（velocity > 0）= 返回。
      animateForward = velocity <= 0;
    } else {
      // 慢划则按页面已被拖走的比例判断。
      animateForward = controller.value > 0.5;
    }

    if (animateForward) {
      controller.animateTo(1.0, duration: _kDuration, curve: _kCurve);
    } else {
      if (isCurrent) _pop();
      // 已经拖到头时，pop 可能当场就结束了。
      if (controller.isAnimating) {
        controller.animateBack(0.0, duration: _kDuration, curve: _kCurve);
      } else if (route.isCurrent) {
        // 没有真的返回（起手时已经排除，这里只是保险）：复位，别停在半路。
        controller.animateTo(1.0, duration: _kDuration, curve: _kCurve);
      }
    }

    if (controller.isAnimating) {
      // 动画结束前保持 userGestureInProgress，过渡曲线不会中途切换。
      late AnimationStatusListener listener;
      listener = (_) {
        navigator.didStopUserGesture();
        controller.removeStatusListener(listener);
      };
      controller.addStatusListener(listener);
    } else {
      navigator.didStopUserGesture();
    }
  }

  /// 整页返回，连同底部面板一起关掉。
  ///
  /// 底部面板挂在本路由的本地历史上，`navigator.pop()` 每次只关一个，
  /// 页面不动；所以先逐个关掉，再返回。内置手势用补丁 SDK 的 `gesturePop`
  /// 一次清空，但那个常量也只在 iOS 补丁里有。
  void _pop() {
    for (var i = 0; i < 32 && route.willHandlePopInternally; i++) {
      if (!route.isCurrent) return;
      navigator.pop();
    }
    if (route.isCurrent) navigator.pop();
  }

  /// 组件在拖动中被销毁时调用。
  void abandon() {
    // 同内置手势：等这一帧结束再收尾，不在 dispose 里触发通知。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!navigator.mounted) return;
      navigator.didStopUserGesture();
      // 页面还在（只是本组件被换掉了），别让它停在半路。
      if (route.isCurrent &&
          !controller.isAnimating &&
          !controller.isCompleted) {
        controller.animateTo(1.0, duration: _kDuration, curve: _kCurve);
      }
    });
  }
}

class _EdgeDragRecognizer extends HorizontalDragGestureRecognizer {
  _EdgeDragRecognizer({super.debugOwner});

  double edgeWidth = 48;

  /// 见 [_EdgeBackGestureState._acceptSlop]。
  ValueGetter<double?> acceptSlop = _never;

  static double? _never() => null;

  final Map<int, Offset> _downPositions = <int, Offset>{};
  double _slop = _kAcceptSlop;
  Offset _moved = Offset.zero;

  @override
  bool isPointerAllowed(PointerEvent event) {
    // 不能返回时不参与竞争：否则过了 6pt 就赢了，播放器的拖动会被白白吞掉。
    if (event is PointerDownEvent &&
        (event.position.dx > edgeWidth || acceptSlop() == null)) {
      return false;
    }
    return super.isPointerAllowed(event);
  }

  // 触控板的双指平移不是边缘手势，内置手势也不接。
  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_downPositions.isEmpty) {
      _slop = acceptSlop() ?? _kAcceptSlop;
      _moved = Offset.zero;
    }
    _downPositions[event.pointer] = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      final down = _downPositions[event.pointer];
      if (down != null) _moved = event.position - down;
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    // 默认要 18pt（与播放器的 Pan 相同，先到先得），这里提前认领，
    // 保证从边缘开始的斜向滑动也算返回。只认向右、且水平分量不小于
    // 竖直分量的移动：纵向滑动（列表、亮度/音量）和向左的滑动都让出去。
    return _moved.dx > _slop && _moved.dx >= _moved.dy.abs();
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _downPositions.clear();
    _moved = Offset.zero;
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  String get debugDescription => 'edge back drag';
}

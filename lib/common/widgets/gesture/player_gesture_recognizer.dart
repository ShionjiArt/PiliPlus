import 'dart:async' show Timer;
import 'dart:io' show Platform;

import 'package:flutter/gestures.dart'
    show
        DeviceGestureSettings,
        Offset,
        ScaleGestureRecognizer,
        RecognizerCallback,
        GestureRecognizer,
        PointerEvent,
        PointerDownEvent,
        PointerMoveEvent,
        PointerUpEvent,
        PointerCancelEvent;

/// 播放器手势的触发距离。单指拖动（进度、亮度、音量）用的 `panSlop` 是
/// `touchSlop` 的两倍，iOS 上是 18pt。
///
/// 不要像上游 5877c678b 那样把 `panSlop` 也改成 9pt：从左边缘右滑返回要抢在
/// 播放器前面认领（视频页的 EdgeBackGesture 是 6pt，直播间用的内置手势是
/// 18pt），改小后在画面上起手就返回不了。
DeviceGestureSettings playerGestureSettings({bool? isIOS}) =>
    DeviceGestureSettings(touchSlop: isIOS ?? Platform.isIOS ? 9 : 4);

mixin PlayerGestureMixin on GestureRecognizer {
  bool isPosAllowed = true;

  @override
  T? invokeCallback<T>(
    String name,
    RecognizerCallback<T> callback, {
    String Function()? debugReport,
  }) {
    if (!isPosAllowed) return null;
    return super.invokeCallback(name, callback, debugReport: debugReport);
  }
}

class PlayerScaleGestureRecognizer extends ScaleGestureRecognizer
    with PlayerGestureMixin {
  PlayerScaleGestureRecognizer({
    super.debugOwner,
    super.supportedDevices,
    super.allowedButtonsFilter,
    super.dragStartBehavior,
    super.trackpadScrollCausesScale,
    super.trackpadScrollToScaleFactor,
    this.twoFingerTapWindow = kTwoFingerTapWindow,
  });

  /// 从第一根手指按下算起，留给双指轻点（TwoFingerDoubleTapGestureRecognizer）
  /// 的时间。要比长按倍速的 300ms 短，否则两根手指按住不动会变成倍速。
  static const kTwoFingerTapWindow = Duration(milliseconds: 250);

  /// 窗口内手指移动超过这个距离就不是轻点。要比边缘返回（EdgeBackGesture）
  /// 认领的 6pt 小，否则一根手指在左边缘时慢慢捏合会变成返回。
  static const _kTapSlop = 5.0;

  /// 没开双指双击时设为 [Duration.zero]：第二根手指一放上来就认领。
  final Duration twoFingerTapWindow;

  final _downPositions = <int, Offset>{};
  Duration _firstDownTime = Duration.zero;
  Timer? _acceptTimer;

  /// 第二根手指放上来后要尽快认领为缩放。上游 5877c678b 去掉了这一段，慢慢
  /// 捏合时会先触发长按倍速，或被边缘返回抢走；但一放上来就认领，双指双击
  /// 永远不会触发。所以只等 [twoFingerTapWindow]，手指一动就不等。
  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    switch (event) {
      case PointerDownEvent():
        if (_downPositions.isEmpty) _firstDownTime = event.timeStamp;
        _downPositions[event.pointer] = event.position;
        if (pointerCount < 2) return;
        final wait = twoFingerTapWindow - (event.timeStamp - _firstDownTime);
        if (pointerCount > 2 || wait <= Duration.zero) {
          _accept();
        } else {
          _acceptTimer ??= Timer(wait, _accept);
        }
      case PointerMoveEvent():
        if (_acceptTimer == null) return;
        final down = _downPositions[event.pointer];
        if (down != null && (event.position - down).distance > _kTapSlop) {
          _accept();
        }
      case PointerUpEvent() || PointerCancelEvent():
        _downPositions.remove(event.pointer);
    }
  }

  void _accept() {
    _cancelTimer();
    resolve(.accepted);
  }

  void _cancelTimer() {
    _acceptTimer?.cancel();
    _acceptTimer = null;
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _cancelTimer();
    _downPositions.clear();
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void dispose() {
    _cancelTimer();
    super.dispose();
  }
}

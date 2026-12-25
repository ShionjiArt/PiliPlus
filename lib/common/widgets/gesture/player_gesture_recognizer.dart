import 'dart:io' show Platform;

import 'package:flutter/gestures.dart'
    show
        DeviceGestureSettings,
        ScaleGestureRecognizer,
        RecognizerCallback,
        GestureRecognizer,
        PointerEvent,
        PointerDownEvent;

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
  });

  /// 第二根手指一放上来就认领为缩放。上游 5877c678b 去掉了这一段，慢慢捏合时
  /// 会先触发长按倍速，或被边缘返回抢走。
  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerDownEvent && pointerCount >= 2) {
      resolve(.accepted);
    }
  }
}

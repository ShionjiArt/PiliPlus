import 'package:flutter/foundation.dart';

/// 决定竖状态栏（iPhone Duo）是否隐藏。隐藏是全局状态，原生层以最后一次
/// 调用为准，所以只让当前在最上层、要隐藏它的页面（视频页）来写：
///
/// - 页面到了最上层时 [claim]，成为拥有者并隐藏竖状态栏；
/// - 页面被弹出或被盖住时 [release]，没有别的拥有者时才恢复显示。
///
/// [release] 推迟到这一帧之后再判断：从视频 B 返回视频 A 时，A 的
/// didPopNext 和 B 的 didPop 谁先执行都不影响结果；从视频 A 打开视频 B 时，
/// B 在下一帧里 [claim]，竖状态栏不会先显示再隐藏。离开最后一个视频页、
/// 回到别的页面时没有页面再 [claim]，竖状态栏恢复显示。
///
/// 从弹窗、输入框里打开新页面时，下面的视频页收不到被盖住和回到最上层的
/// 通知，会一直以为自己在最上层。所以接管时还记下页面的路由，只有它就是
/// [topPage] 时接管才生效：被盖住时暂停，回到它时自动恢复，不用页面再
/// [claim]。[topPage] 变化后同样等这一帧结束再判断
class VerticalBarOwner {
  VerticalBarOwner({
    required this.onChanged,
    required this.schedule,
    this.topPage,
  }) {
    topPage?.addListener(_scheduleUpdate);
  }

  /// 把是否隐藏发给原生层
  final ValueChanged<bool> onChanged;

  /// 在这一帧之后执行回调
  final void Function(VoidCallback callback) schedule;

  /// 最上层的页面，见 `NativeNavigationObserver.topOpaquePage`
  final ValueListenable<Object?>? topPage;

  /// 还没交还的接管，后接管的在后面
  final List<_Claim> _claims = [];

  /// 最后一次发给原生层时生效的接管，为 null 时竖状态栏是显示的
  _Claim? _applied;

  _Claim? get _active {
    for (final claim in _claims.reversed) {
      if (_isOnTop(claim)) return claim;
    }
    return null;
  }

  bool _isOnTop(_Claim claim) {
    final top = topPage?.value;
    return claim.route == null || top == null || identical(claim.route, top);
  }

  /// 正在隐藏竖状态栏的页面。接管后被别的页面盖住的不算
  Object? get owner => _active?.page;

  /// [owner] 是否还要隐藏顶部的状态栏
  bool get hidesStatusBar => _active?.statusBar ?? false;

  /// [route] 是 [page] 所在的页面路由，为 null 时接管一直生效
  void claim(Object page, {Object? route, bool statusBar = false}) {
    _claims.removeWhere((e) => identical(e.page, page));
    final claim = _Claim(page, route, statusBar);
    _claims.add(claim);
    if (_isOnTop(claim)) _apply(claim);
  }

  void release(Object page) {
    for (final claim in _claims) {
      if (!identical(claim.page, page)) continue;
      schedule(() {
        // 交还之后同一个页面又 [claim] 过时，这次交还作废
        if (_claims.remove(claim)) _update();
      });
      return;
    }
  }

  void _scheduleUpdate() {
    if (_claims.isNotEmpty) schedule(_update);
  }

  void _update() {
    final active = _active;
    if (!identical(active, _applied)) _apply(active);
  }

  void _apply(_Claim? claim) {
    _applied = claim;
    onChanged(claim != null);
  }
}

class _Claim {
  _Claim(this.page, this.route, this.statusBar);

  final Object page;
  final Object? route;
  final bool statusBar;
}

import 'dart:io' show Platform;

import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, visibleForTesting;
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver;

/// 折叠屏 iPhone（iPhone Duo）适配。
///
/// 所有直板 iPhone 的屏幕最短边都小于 600pt，只有折叠屏 iPhone 展开后的内屏
/// （7.6"，约 626×890pt）会达到平板尺寸。因此在 iPhone 上可以直接用当前窗口
/// 尺寸判断展开/合上，无需依赖机型标识符：
///
/// - 展开（内屏）：启用横屏适配（平板布局，允许任意方向）。
///   注意：iPhone Duo 内屏不遵守 supportedInterfaceOrientations，
///   方向锁定在内屏上无效，布局只能依据窗口尺寸。
/// - 合上（外屏）：恢复手机布局并锁定竖屏，与普通 iPhone 一致。
///
/// 非折叠 iPhone 的最短边永远 < 600，自动模式下行为与关闭横屏适配完全相同。
abstract final class IOSFoldableHelper {
  static bool _isIPhone = false;

  /// 当前设备是否为 iPhone（不含 iPad）
  static bool get isIPhone => _isIPhone;

  static int _systemMajorVersion = 0;

  /// iOS 主版本号，未知时为 0
  static int get systemMajorVersion => _systemMajorVersion;

  @visibleForTesting
  static set debugIsIPhone(bool value) => _isIPhone = value;

  /// 横屏适配是否由折叠状态自动决定。
  /// 尚未选择过时，已手动开启旧开关的用户保持开启
  static bool get isAuto =>
      _isIPhone &&
      GStorage.setting.get(
        SettingBoxKey.foldableAutoHorizontal,
        defaultValue:
            GStorage.setting.get(SettingBoxKey.horizontalScreen) != true,
      );

  /// 原版 PiliPlus 和平板上，旧键 horizontalScreen 是第一次读取时按「是不是平板
  /// 尺寸」自动写进去的，不是用户开的；全屏方向也会同时写成【不改变当前方向】。
  /// 导入平板的备份、或从在内屏上首次启动的原版升级后，会让折叠屏退出自动模式。
  /// 只在确认是折叠屏时调用：直板 iPhone 上这个键为 true 只可能是用户开的
  static void _migrateTabletSettings() {
    final setting = GStorage.setting;
    if (setting.get(SettingBoxKey.foldableAutoHorizontal) != null ||
        setting.get(SettingBoxKey.horizontalScreen) != true) {
      return;
    }
    setting.put(SettingBoxKey.foldableAutoHorizontal, true);
    if (setting.get(SettingBoxKey.fullScreenMode) ==
        FullScreenMode.none.index) {
      setting.put(SettingBoxKey.fullScreenMode, FullScreenMode.auto.index);
    }
  }

  /// 当前是否处于展开状态（窗口最短边 >= 600pt）
  static bool get isUnfolded => DeviceUtils.isTablet;

  /// 当前是否在折叠屏 iPhone 的内屏上（iPad 不算）。内屏不认方向锁，但锁会
  /// 留到合上，外屏先按它转，所以内屏上不要写只含一个方向的锁
  static bool get isInnerDisplay => _isIPhone && isUnfolded;

  static bool? _lastUnfolded;

  /// 上次展开/合上的时间
  static DateTime? _foldChangedAt;

  /// 开合时系统换了参照屏，手机的朝向值会跟着变，和窗口尺寸的变化谁先到不一定。
  /// 开合前后这段时间里的朝向变化不算用户转了手机
  static const foldSettleDuration = Duration(milliseconds: 1500);

  /// 是否刚展开/合上。没有开合过的设备（直板 iPhone）始终为 false
  static bool get isFoldSettling {
    final at = _foldChangedAt;
    return at != null && DateTime.now().difference(at) < foldSettleDuration;
  }

  @visibleForTesting
  static void debugResetFold() {
    _lastUnfolded = null;
    _foldChangedAt = null;
    _pendingOrientation = false;
  }

  static Future<void> init() async {
    if (!Platform.isIOS) return;
    try {
      final info = await DeviceInfoPlugin().iosInfo;
      _isIPhone = info.model.toLowerCase().contains('iphone');
      _systemMajorVersion =
          int.tryParse(info.systemVersion.split('.').first) ?? 0;
    } catch (e) {
      if (kDebugMode) debugPrint('IOSFoldableHelper init: $e');
    }
    if (!_isIPhone) return;
    // 记下启动时的状态，否则第一次开合会被当成启动。方向由 main 设置
    if (!DeviceUtils.size.isEmpty) {
      _lastUnfolded = isUnfolded;
      if (isUnfolded) _migrateTabletSettings();
    }
    WidgetsBinding.instance.addObserver(_FoldObserver());
  }

  @visibleForTesting
  static void onMetricsChanged() {
    final size = DeviceUtils.size;
    // 首帧前视图尺寸可能为 0，忽略
    if (size.isEmpty) return;
    final unfolded = size.shortestSide >= 600;
    if (unfolded == _lastUnfolded) return;
    final isLaunch = _lastUnfolded == null;
    _lastUnfolded = unfolded;
    if (!isLaunch) _foldChangedAt = DateTime.now();
    if (kDebugMode) {
      debugPrint('IOSFoldableHelper: size $size, unfolded $unfolded');
    }
    // 展开着，或者刚从展开变成合上，都说明是折叠屏
    if (_isIPhone && (unfolded || !isLaunch)) _migrateTabletSettings();
    final player = PlPlayerController.instance;
    // 朝向值比窗口尺寸先变，播放器当成转了手机，刚自动进了全屏：退出，
    // 方向在退出时按新的状态恢复
    if (!isLaunch && (player?.cancelAutoFullScreen() ?? false)) return;
    if (!isAuto) return;
    // 全屏播放中交给播放器处理，退出全屏时会按新的状态恢复方向
    if (player?.isFullScreen.value ?? false) {
      _pendingOrientation = true;
      return;
    }
    _pendingOrientation = false;
    applyOrientation();
  }

  static bool _pendingOrientation = false;

  /// 全屏期间是否展开/合上过（读取后清除）。
  /// 此时即使全屏方向为【不改变当前方向】，退出全屏也需要按新状态恢复方向
  static bool consumePendingOrientation() {
    final pending = _pendingOrientation;
    _pendingOrientation = false;
    return pending;
  }

  /// 按当前折叠状态设置允许的屏幕方向
  static Future<void>? applyOrientation() =>
      isUnfolded ? fullMode() : portraitUpMode();
}

class _FoldObserver with WidgetsBindingObserver {
  @override
  void didChangeMetrics() => IOSFoldableHelper.onMetricsChanged();
}

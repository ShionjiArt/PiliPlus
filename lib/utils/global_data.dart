import 'package:PiliPlus/utils/storage_pref.dart';

class GlobalData {
  int imgQuality = Pref.picQuality;

  num? coins;

  void afterCoin(num coin) {
    if (coins != null) {
      coins = coins! - coin;
    }
  }

  Set<int> blackMids = Pref.blackMids;

  bool dynamicsWaterfallFlow = Pref.dynamicsWaterfallFlow;

  bool showMedal = Pref.showMedal;

  /// 【横屏适配】的当前值。折叠屏 iPhone 的自动模式下它跟着开合变，
  /// 所以每次都读 [Pref.horizontalScreen]，不在启动时缓存
  bool get horizontalScreen => Pref.horizontalScreen;

  /// 上游在切换【横屏适配】后写入缓存。这里不缓存，所以什么都不做，
  /// 只为保留上游的调用
  set horizontalScreen(bool _) {}

  // 私有构造函数
  GlobalData._();

  // 单例实例
  static final GlobalData _instance = GlobalData._();

  // 获取全局实例
  factory GlobalData() => _instance;
}

extension IterableExt<E> on Iterable<E> {
  Iterable<E> whereNotBlocked(Object? /* mid */ Function(E element) test) =>
      where((e) => !GlobalData().blackMids.contains(test(e)));
}

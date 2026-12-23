import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;

/// 视频页的标签名单会随布局变：竖屏是「简介、评论」，横屏是「相关视频、评论、
/// 播放列表」里的几个（番剧没有「相关视频」）。名单变了以后要按标签的种类找回
/// 原来选中的那个，不能沿用序号：番剧竖屏的第 2 个是「评论」，横屏的第 2 个是
/// 「播放列表」。
class VideoTabSelection {
  VideoTabSelection({required this.preferComment});

  /// 第一次显示时选中「评论」
  final bool preferComment;

  static const comment = '评论';

  /// 横竖屏里位置相当的标签，算作同一种
  static const _intro = {'简介', '相关视频', '离线视频'};

  List<String>? _tabs;

  /// 全屏时名单变了，而原来选中的标签在新名单里没有：标签这时被播放器盖住，
  /// 用户没有看到换成了别的，先记下来，退出全屏、名单变回去时还选它
  ({String tab, int index})? _coveredTab;

  /// 名单没变时返回 null，第一次或名单变了时返回新名单里该选中的序号。
  ///
  /// [index] 是在旧名单里选中的序号
  int? update(
    List<String> tabs, {
    required int index,
    required bool isFullScreen,
  }) {
    final oldTabs = _tabs;
    if (listEquals(oldTabs, tabs)) return null;
    _tabs = tabs;
    if (oldTabs == null) {
      return preferComment ? math.max(0, tabs.indexOf(comment)) : 0;
    }

    final current = index < oldTabs.length ? oldTabs[index] : null;
    // 序号变了说明用户自己切换过，不再恢复
    final covered = switch (_coveredTab) {
      final e? when e.index == index => e.tab,
      _ => null,
    };
    _coveredTab = null;

    final coveredIndex = _indexOf(tabs, covered);
    if (coveredIndex != -1) return coveredIndex;

    final currentIndex = _indexOf(tabs, current);
    final newIndex = math.max(0, currentIndex);
    final lostTab =
        covered ?? (isFullScreen && currentIndex == -1 ? current : null);
    if (lostTab != null) _coveredTab = (tab: lostTab, index: newIndex);
    return newIndex;
  }

  static int _indexOf(List<String> tabs, String? tab) => _intro.contains(tab)
      ? tabs.indexWhere(_intro.contains)
      : tab == null
      ? -1
      : tabs.indexOf(tab);
}

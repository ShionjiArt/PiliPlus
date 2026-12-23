import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/pages/common/dyn/common_dyn_page.dart';
import 'package:flutter/widgets.dart';

/// 横屏右栏的评论用 [replyStorageKey] 记住位置，合上再展开后回到原来的位置
/// （竖屏时评论和正文在同一个列表里，不用这个 key）
mixin ReplyStorageMixin<T extends StatefulWidget> on CommonDynPageMixin<T> {
  bool? _wasPortrait;

  /// 上次离开横屏时的评论
  List<ReplyInfo>? _replies;

  int _version = 0;

  PageStorageKey<String> get replyStorageKey =>
      PageStorageKey('reply$_version');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_wasPortrait case final wasPortrait? when wasPortrait != isPortrait) {
      final replies = controller.loadingState.value.dataOrNull;
      if (isPortrait) {
        _replies = replies;
      } else if (!identical(_replies, replies)) {
        // 竖屏时换过排序或刷新过，记住的位置对不上新的评论，从头开始。只在转
        // 横屏时换 key，右栏本来就要新建；横屏时刷新不会重建
        _version++;
      }
    }
    _wasPortrait = isPortrait;
  }
}

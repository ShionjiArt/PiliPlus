import 'dart:math' show max;

import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

/// 提示左右两边各留的距离。提示画在全屏的浮层里，在整个屏幕里居中，所以两边
/// 留一样多，让长提示换行，不会伸进 iPhone Duo 的竖状态栏或摄像头
double _sideMargin(BuildContext context) {
  final padding = MediaQuery.viewPaddingOf(context);
  return max(padding.left, padding.right) + 16;
}

class CustomToast extends StatelessWidget {
  const CustomToast(this.msg, {super.key});

  final String msg;

  static double toastOpacity = Pref.defaultToastOp;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final side = _sideMargin(context);
    return ViewSafeArea.bottom(
      minLeft: side,
      minRight: side,
      minBottom: 30,
      child: Container(
        padding: const .symmetric(horizontal: 17, vertical: 10),
        decoration: BoxDecoration(
          color: colorScheme.primaryContainer.withValues(alpha: toastOpacity),
          borderRadius: const .all(.circular(20)),
        ),
        child: Text(
          msg,
          style: TextStyle(
            fontSize: 13,
            color: colorScheme.onPrimaryContainer,
          ),
        ),
      ),
    );
  }
}

class LoadingWidget extends StatelessWidget {
  const LoadingWidget(this.msg, {super.key});

  ///loading msg
  final String msg;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurfaceVariant = theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const .symmetric(horizontal: 30, vertical: 20),
      decoration: BoxDecoration(
        color: theme.dialogTheme.backgroundColor,
        borderRadius: const .all(.circular(15)),
      ),
      child: Column(
        spacing: 20,
        mainAxisSize: .min,
        children: [
          //loading animation
          CircularProgressIndicator(
            strokeWidth: 3,
            valueColor: AlwaysStoppedAnimation(onSurfaceVariant),
          ),
          //msg
          Text(msg, style: TextStyle(color: onSurfaceVariant)),
        ],
      ),
    );
  }
}

class NotifyWarning extends StatelessWidget {
  const NotifyWarning(this.msg, {super.key});

  final String msg;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurfaceVariant = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: .symmetric(horizontal: _sideMargin(context)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: const .all(.circular(8)),
          color: theme.dialogTheme.backgroundColor,
        ),
        padding: const .symmetric(horizontal: 20, vertical: 10),
        child: Column(
          spacing: 5,
          mainAxisSize: .min,
          children: [
            Icon(
              Icons.warning_amber_rounded,
              size: 22,
              color: onSurfaceVariant,
            ),
            Text(msg, style: TextStyle(color: onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

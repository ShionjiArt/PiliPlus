import 'package:PiliPlus/utils/ios/foldable_helper.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:material_ui/material_ui.dart';

class ViewSafeArea extends StatelessWidget {
  const ViewSafeArea.only({
    super.key,
    this.minTop = 0,
    this.minLeft = 0,
    this.minRight = 0,
    this.minBottom = 0,
    this.left = false,
    this.top = false,
    this.right = false,
    this.bottom = false,
    this.overVerticalBar = false,
    this.avoidBottomCamera = false,
    this.child,
  });

  const ViewSafeArea.horizontal({
    super.key,
    this.minTop = 0,
    this.minLeft = 0,
    this.minRight = 0,
    this.minBottom = 0,
    this.top = false,
    this.bottom = false,
    this.overVerticalBar = false,
    this.avoidBottomCamera = false,
    this.child,
  }) : left = true,
       right = true;

  const ViewSafeArea.top({
    super.key,
    this.minTop = 0,
    this.minLeft = 0,
    this.minRight = 0,
    this.minBottom = 0,
    this.left = false,
    this.right = false,
    this.bottom = false,
    this.overVerticalBar = false,
    this.avoidBottomCamera = false,
    this.child,
  }) : top = true;

  const ViewSafeArea.bottom({
    super.key,
    this.minTop = 0,
    this.minLeft = 0,
    this.minRight = 0,
    this.minBottom = 0,
    this.left = false,
    this.top = false,
    this.right = false,
    this.overVerticalBar = false,
    this.avoidBottomCamera = false,
    this.child,
  }) : bottom = true;

  const ViewSafeArea.fab({
    super.key,
    this.minTop = 0,
    this.minLeft = 0,
    this.minRight = 0,
    this.minBottom = 0,
    this.left = false,
    this.top = false,
    this.right = true,
    this.bottom = true,
    this.overVerticalBar = false,
    this.avoidBottomCamera = false,
    this.child,
  });

  final bool top;
  final bool left;
  final bool right;
  final bool bottom;
  final double minTop;
  final double minLeft;
  final double minRight;
  final double minBottom;

  /// Whether a side inset that is iPhone Duo's vertical status bar is left
  /// out. Its camera is only at one end, so a widget in the middle of the
  /// side can sit over the bar.
  final bool overVerticalBar;

  /// Whether the widget sits at the bottom edge. With [overVerticalBar] it
  /// still keeps clear of the bar's side where the camera is at the bottom
  /// end, see [bottomCameraInset].
  final bool avoidBottomCamera;
  final Widget? child;

  /// The right inset that a widget at the bottom edge must keep to stay clear
  /// of iPhone Duo's outer camera, or 0.
  ///
  /// The camera is in the top right corner in portrait and always inside the
  /// vertical status bar. Turned to landscape it is at the top end of a bar on
  /// the left, but at the bottom end of a bar on the right. The inner screen
  /// has no camera to avoid.
  static double bottomCameraInset(BuildContext context) {
    // Depend on both: turning from portrait to landscape can leave the insets
    // as they are.
    final right = MediaQuery.viewPaddingOf(context).right;
    final size = MediaQuery.sizeOf(context);
    final native = IOSNativeTabBar.safeArea.value;
    return native != null &&
            native.right >= IOSNativeTabBar.verticalBarMinInset &&
            size.width > size.height &&
            !IOSFoldableHelper.isUnfolded
        ? right
        : 0;
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.viewPaddingOf(context);
    // The native insets change together with the padding above, so this
    // widget rebuilds when they do.
    final native = overVerticalBar ? IOSNativeTabBar.safeArea.value : null;
    const minBar = IOSNativeTabBar.verticalBarMinInset;
    final leftIsBar = native != null && native.left >= minBar;
    final rightIsBar =
        native != null &&
        native.right >= minBar &&
        !(avoidBottomCamera && bottomCameraInset(context) > 0);
    return Padding(
      padding: .only(
        top: top ? padding.top + minTop : minTop,
        left: left && !leftIsBar ? padding.left + minLeft : minLeft,
        right: right && !rightIsBar ? padding.right + minRight : minRight,
        bottom: bottom ? padding.bottom + minBottom : minBottom,
      ),
      child: child,
    );
  }
}

/// Keeps a whole page clear of the left and right insets, such as iPhone Duo's
/// vertical status bar, and removes them from [MediaQuery] so widgets inside
/// do not add them again.
class SideSafeArea extends StatelessWidget {
  const SideSafeArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    // Keep the same tree without an inset: rotating or folding can change the
    // inset to or from zero, and the page must keep its state.
    return ColoredBox(
      color: padding.left == 0 && padding.right == 0
          ? Colors.transparent
          : Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(top: false, bottom: false, child: child),
    );
  }
}

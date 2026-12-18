/*
 * This file is part of PiliPlus
 *
 * PiliPlus is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * PiliPlus is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with PiliPlus.  If not, see <https://www.gnu.org/licenses/>.
 */

// ignore_for_file: library_private_types_in_public_api

import 'package:PiliPlus/common/widgets/slotted_helper.dart';
import 'package:flutter/gestures.dart'
    show TapGestureRecognizer, HitTestTarget, HitTestEntry;
import 'package:flutter/rendering.dart' show BoxHitTestResult, ClipRectLayer;
import 'package:flutter/widgets.dart';
import 'package:piliplus_share/video_box_constraints.dart';

enum _VideoCoverType { cover, playIcon, toolbar }

const _kMinHeight = 56.0;
const _kPlayIconSize = 60.0;

class VideoCoverLayout
    extends SlottedMultiChildRenderObjectWidget<_VideoCoverType, RenderBox> {
  const VideoCoverLayout({
    super.key,
    required this.cover,
    required this.playIcon,
    required this.toolbar,
    required this.onPlay,
  });

  final Widget cover;
  final Widget playIcon;
  final Widget toolbar;
  final VoidCallback onPlay;

  @override
  Iterable<_VideoCoverType> get slots => _VideoCoverType.values;

  @override
  Widget? childForSlot(slot) => switch (slot) {
    .cover => cover,
    .playIcon => playIcon,
    .toolbar => toolbar,
  };

  @override
  _RenderVideoCoverLayout createRenderObject(BuildContext context) {
    return _RenderVideoCoverLayout(
      onPlay: onPlay,
      padding: _sidePadding(context),
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderVideoCoverLayout renderObject,
  ) {
    renderObject.padding = _sidePadding(context);
  }

  /// 封面铺满，上面的按钮和播放图标避开左右安全区（例如 iPhone Duo 合上时
  /// 竖状态栏里的摄像头），和播放器控件一样
  static EdgeInsets _sidePadding(BuildContext context) {
    final padding = MediaQuery.viewPaddingOf(context);
    return EdgeInsets.only(left: padding.left, right: padding.right);
  }
}

class _RenderVideoCoverLayout extends RenderBox
    with SlottedContainerRenderObjectMixin<_VideoCoverType, RenderBox> {
  RenderBox get cover => childForSlot(.cover)!;
  RenderBox get playIcon => childForSlot(.playIcon)!;
  RenderBox get toolbar => childForSlot(.toolbar)!;

  _RenderVideoCoverLayout({
    required this.onPlay,
    required this._padding,
  }) {
    _tapGestureRecognizer = TapGestureRecognizer()..onTap = onPlay;
  }

  final VoidCallback onPlay;

  EdgeInsets _padding;
  set padding(EdgeInsets value) {
    if (_padding == value) return;
    _padding = value;
    markNeedsLayout();
  }

  late TapGestureRecognizer _tapGestureRecognizer;

  bool _hasVisualOverflow = false;

  @override
  void performLayout() {
    final constraints = this.constraints;

    final double maxHeight;
    if (constraints is VideoBoxConstraints) {
      maxHeight = constraints.videoHeight;
      _hasVisualOverflow = maxHeight > constraints.maxHeight;
    } else {
      maxHeight = constraints.maxHeight;
      _hasVisualOverflow = false;
    }
    final maxWidth = constraints.maxWidth;

    final cover = this.cover
      ..layout(BoxConstraints.tightFor(width: maxWidth, height: maxHeight));
    setOffset(cover, .zero);

    final playIcon = this.playIcon
      ..layout(
        const BoxConstraints.tightFor(
          width: _kPlayIconSize,
          height: _kPlayIconSize,
        ),
      );
    setOffset(
      playIcon,
      Offset(maxWidth - _padding.right - 72, maxHeight - 70),
    );

    final toolbar = this.toolbar
      ..layout(
        BoxConstraints.tightFor(
          width: maxWidth - _padding.horizontal,
          height: _kMinHeight,
        ),
      );
    setOffset(toolbar, Offset(_padding.left, 0));

    size = constraints.biggest;
  }

  void _paint(PaintingContext context, Offset offset) {
    void doPaint(RenderBox? child) {
      if (child != null) {
        context.paintChild(child, getOffset(child) + offset);
      }
    }

    doPaint(cover);
    doPaint(playIcon);
    doPaint(toolbar);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_hasVisualOverflow) {
      layer = context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        _paint,
        clipBehavior: .hardEdge,
        oldLayer: layer as ClipRectLayer?,
      );
    } else {
      layer = null;
      _paint(context, offset);
    }
  }

  @override
  void handleEvent(PointerEvent event, HitTestEntry<HitTestTarget> entry) {
    if (event is PointerDownEvent) {
      _tapGestureRecognizer.addPointer(event);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    onHitTest(toolbar, result, position: position);
    return true;
  }

  @override
  void dispose() {
    layer = null;
    _tapGestureRecognizer
      ..onTap = null
      ..dispose();
    super.dispose();
  }
}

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

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/slotted_helper.dart';
import 'package:PiliPlus/pages/video/widgets/video_layout_constraints.dart';
import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/rendering.dart'
    show BoxHitTestResult, RenderObjectVisitor;
import 'package:flutter/widgets.dart';

enum _VideoType { appBar, player, body, intro }

class VideoLayout
    extends SlottedMultiChildRenderObjectWidget<_VideoType, RenderBox> {
  const VideoLayout({
    super.key,
    required this.layoutType,

    required this.appBar,
    required this.player,
    required this.body,
    required this.intro,

    required this.padding,
    required this.isVertical,
    required this.isPortrait,
    required this.isFullScreen,
  });

  final VideoLayoutType layoutType;

  final Widget? appBar;
  final Widget player;
  final Widget body;
  final Widget? intro;

  final EdgeInsets padding;
  final bool isVertical;
  final bool isPortrait;
  final bool isFullScreen;

  @override
  Iterable<_VideoType> get slots => _VideoType.values;

  @override
  Widget? childForSlot(slot) => switch (slot) {
    .appBar => appBar,
    .player => player,
    .body => body,
    .intro => intro,
  };

  @override
  _RenderVideoLayout createRenderObject(BuildContext context) {
    return _RenderVideoLayout(
      layoutType: layoutType,
      padding: padding,
      isVertical: isVertical,
      isPortrait: isPortrait,
      isFullScreen: isFullScreen,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderVideoLayout renderObject,
  ) {
    renderObject
      ..layoutType = layoutType
      ..padding = padding
      ..isVertical = isVertical
      ..isPortrait = isPortrait
      ..isFullScreen = isFullScreen;
  }
}

class _RenderVideoLayout extends RenderBox
    with SlottedContainerRenderObjectMixin<_VideoType, RenderBox> {
  RenderBox? get appBar => childForSlot(.appBar);
  RenderBox get player => childForSlot(.player)!;
  RenderBox get body => childForSlot(.body)!;
  RenderBox? get intro => childForSlot(.intro);

  _RenderVideoLayout({
    required this._layoutType,
    required this._padding,
    required this._isVertical,
    required this._isPortrait,
    required this._isFullScreen,
  });

  VideoLayoutType _layoutType;
  set layoutType(VideoLayoutType value) {
    if (_layoutType == value) return;
    _layoutType = value;
    markNeedsLayout();
  }

  EdgeInsets _padding;
  EdgeInsets get padding => _padding;
  set padding(EdgeInsets value) {
    if (_padding == value) return;
    _padding = value;
    markNeedsLayout();
  }

  bool _isVertical;
  bool get isVertical => _isVertical;
  set isVertical(bool value) {
    if (_isVertical == value) return;
    _isVertical = value;
    markNeedsLayout();
  }

  bool _isPortrait;
  bool get isPortrait => _isPortrait;
  set isPortrait(bool value) {
    if (_isPortrait == value) return;
    _isPortrait = value;
    markNeedsLayout();
  }

  bool _isFullScreen;
  bool get isFullScreen => _isFullScreen;
  set isFullScreen(bool value) {
    if (_isFullScreen == value) return;
    _isFullScreen = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final constraints = this.constraints;
    final maxWidth = constraints.maxWidth;
    final maxHeight = constraints.maxHeight;
    size = constraints.biggest;

    // TODO(dom): impl
    switch (_layoutType) {
      case .V:
        throw ArgumentError();
      case .HLV:
      case .HLH:
      case .HSV:
      case .HSH:
      case .SV:
      case .SH:
    }

    Size appBarSize = .zero;
    final appBar = this.appBar;
    if (appBar != null) {
      appBarSize = Size(maxWidth, isFullScreen ? 0.0 : padding.top);
      appBar.layout(BoxConstraints.tight(appBarSize));
      setOffset(appBar, .zero);
    }

    double playerWidth, playerHeight, rightWidth;
    if (isFullScreen) {
      playerWidth = maxWidth;
      playerHeight = maxHeight;
      rightWidth = 0.0;
    } else {
      // 按扣掉左右安全区（如 iPhone Duo 的竖状态栏）后的宽度计算，
      // 保证右栏内容本身的最小宽度，相关视频的 ⋮ 不被播放数、弹幕数挡住。
      // playerWidth、rightWidth 仍含各自一侧的安全区
      final availableWidth = maxWidth - padding.horizontal;
      double contentWidth =
          clampDouble(maxHeight / availableWidth * 1.08, 0.5, 0.7) *
          availableWidth;
      double bodyWidth = availableWidth - contentWidth;
      if (availableWidth >= 560) {
        // 右栏的横向视频卡片封面固定 160 宽，栏宽不足约 380 时
        // 播放数、弹幕数会和更多按钮重叠；宽屏下尽量留足
        double minBodyWidth = clampDouble(availableWidth * 0.4, 280, 380);
        if (availableWidth >= 720 && minBodyWidth < 360) minBodyWidth = 360;
        bodyWidth = clampDouble(bodyWidth, minBodyWidth, 425);
        contentWidth = availableWidth - bodyWidth;
      }
      playerWidth = padding.left + contentWidth;
      rightWidth = bodyWidth + padding.right;
      playerHeight = contentWidth / Style.aspectRatio16x9;
    }

    final player = this.player;
    final playerSize = Size(
      isFullScreen ? playerWidth : playerWidth - padding.left,
      playerHeight,
    );
    player.layout(BoxConstraints.tight(playerSize));
    setOffset(
      player,
      Offset(isFullScreen ? 0.0 : padding.left, appBarSize.height),
    );

    if (!isFullScreen) {
      final intro = this.intro;
      if (intro != null) {
        final dy = appBarSize.height + playerHeight;
        final introSize = Size(playerWidth - padding.left, maxHeight - dy);
        intro.layout(BoxConstraints.tight(introSize));
        setOffset(intro, Offset(padding.left, dy));
      }

      final body = this.body;
      final bodySize = Size(
        rightWidth - padding.right,
        maxHeight - appBarSize.height,
      );
      body.layout(BoxConstraints.tight(bodySize));
      setOffset(body, Offset(playerWidth, appBarSize.height));
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    void doPaint(RenderBox? child) {
      if (child != null) {
        context.paintChild(child, getOffset(child) + offset);
      }
    }

    doPaint(player);
    doPaint(appBar);
    if (!_isFullScreen) {
      doPaint(body);
      doPaint(intro);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_isFullScreen) {
      return onHitTest(player, result, position: position);
    } else {
      for (final child in children) {
        final isHit = onHitTest(child, result, position: position);
        if (isHit) return true;
      }
    }
    return false;
  }

  @override
  void visitChildren(RenderObjectVisitor visitor) {
    if (_isFullScreen) {
      visitor(player);
      final appBar = this.appBar;
      if (appBar != null) visitor(appBar);
    } else {
      children.forEach(visitor);
    }
  }
}

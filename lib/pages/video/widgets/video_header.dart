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

import 'dart:math' as math;

import 'package:PiliPlus/common/style.dart';
import 'package:flutter/foundation.dart'
    show ValueGetter, clampDouble, precisionErrorTolerance;
import 'package:flutter/rendering.dart'
    show SliverGeometry, RenderSliverSingleBoxAdapter, SliverConstraints;
import 'package:material_ui/material_ui.dart';
import 'package:piliplus_share/video_box_constraints.dart';

const _kMinExtent = kToolbarHeight;

typedef VideoHeaderCallback = void Function(
  double videoHeight,
  double minVideoHeight,
  double maxVideoHeight,
);

class VideoHeader extends SingleChildRenderObjectWidget {
  const VideoHeader({
    super.key,
    required this.ratio,
    required this.isVertical,
    required this.isFullScreen,
    required this.padding,
    required this.callback,
    required this.controller,
    required this.isPlaying,
    required super.child,
  });

  final double ratio;
  final bool isVertical;
  final bool isFullScreen;
  final EdgeInsets padding;
  final VideoHeaderCallback callback;
  final ScrollController controller;
  final ValueGetter<bool> isPlaying;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderVideoHeader(
      ratio: ratio,
      isVertical: isVertical,
      isFullScreen: isFullScreen,
      padding: padding,
      callback: callback,
      controller: controller,
      isPlaying: isPlaying,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderVideoHeader renderObject,
  ) {
    renderObject
      ..ratio = ratio
      ..padding = padding
      ..isVertical = isVertical
      ..isFullScreen = isFullScreen;
  }
}

class _RenderVideoHeader extends RenderSliverSingleBoxAdapter {
  _RenderVideoHeader({
    required this._ratio,
    required this._isVertical,
    required this._isFullScreen,
    required this.padding,
    required this._callback,
    required this._controller,
    required this._isPlaying,
  });

  final VideoHeaderCallback _callback;
  final ScrollController _controller;
  final ValueGetter<bool> _isPlaying;

  EdgeInsets padding;

  bool _isDirty = false;

  double _ratio;
  set ratio(double value) {
    if (_ratio == value) return;
    _ratio = value;
    _isDirty = true;
    markNeedsLayout();
  }

  double _lastOffset = 0.0;

  /// 刚退出全屏，恢复的位置还没按现在的高度检查过
  bool _isRestoring = false;

  bool _isFullScreen;
  bool get isFullScreen => _isFullScreen;
  set isFullScreen(bool value) {
    if (_isFullScreen == value) return;
    if (value) {
      _lastOffset = constraints.scrollOffset;
      _isRestoring = false;
    } else {
      _controller.positions.single.correctPixels(_lastOffset);
      _isRestoring = true;
    }
    _isFullScreen = value;
    markNeedsLayout();
  }

  bool _isVertical;
  bool get isVertical => _isVertical;
  set isVertical(bool value) {
    if (_isVertical == value) return;
    _isVertical = value;
    markNeedsLayout();
  }

  late double _videoHeight;
  late double _minVideoHeight;
  late double _maxVideoHeight;
  SliverConstraints? _constraints;
  void _initIfNeeded(SliverConstraints constraints) {
    if (!_isDirty && _constraints == constraints) {
      _initVideoHeight();
      return;
    }

    _isDirty = false;
    _constraints = constraints;
    final crossExtent = constraints.crossAxisExtent;
    final mainExtent = constraints.viewportMainAxisExtent + padding.top;
    final double shortestSide, longestSide;
    if (crossExtent > mainExtent) {
      longestSide = crossExtent;
      shortestSide = mainExtent;
    } else {
      longestSide = mainExtent;
      shortestSide = crossExtent;
    }
    _minVideoHeight = shortestSide / Style.aspectRatio16x9;
    final maxHeight = longestSide * 0.65;
    _maxVideoHeight = _isVertical
        ? math.min(maxHeight, shortestSide / _ratio)
        : maxHeight;
    _initVideoHeight();
  }

  void _initVideoHeight() {
    _videoHeight = isVertical ? _maxVideoHeight : _minVideoHeight;
    _callback(_videoHeight, _minVideoHeight, _maxVideoHeight);
  }

  @override
  void performLayout() {
    final constraints = this.constraints;

    if (isFullScreen) {
      final crossExtent = constraints.crossAxisExtent;
      final mainExtent = constraints.viewportMainAxisExtent;
      child!.layout(
        VideoBoxConstraints.tightFor(
          width: crossExtent,
          height: mainExtent,
          videoHeight: mainExtent,
          minVideoHeight: mainExtent,
        ),
      );
      geometry = SliverGeometry(
        scrollExtent: mainExtent,
        paintExtent: mainExtent,
        layoutExtent: mainExtent,
        maxPaintExtent: mainExtent,
        maxScrollObstructionExtent: _kMinExtent,
        cacheExtent: mainExtent,
      );
    } else {
      _initIfNeeded(constraints);

      if (_isRestoring) {
        _isRestoring = false;
        // 全屏时可能开始播放、换了视频或开合过，原来的位置会把播放器遮住。
        // correctPixels 改的位置，滚动视图不会再收回到范围内
        final maxOffset =
            _videoHeight - (_isPlaying() ? _minVideoHeight : _kMinExtent);
        final correction = maxOffset - constraints.scrollOffset;
        if (correction < -precisionErrorTolerance) {
          geometry = SliverGeometry(scrollOffsetCorrection: correction);
          return;
        }
      }

      final double shrinkOffset = math.min(
        constraints.scrollOffset,
        _videoHeight,
      );
      final childExtent = math.max(_kMinExtent, _videoHeight - shrinkOffset);
      final childSize = Size(constraints.crossAxisExtent, childExtent);
      child!.layout(
        VideoBoxConstraints.tight(
          childSize,
          videoHeight: _videoHeight,
          minVideoHeight: _minVideoHeight,
        ),
      );
      final double effectiveRemainingPaintExtent = math.max(
        0,
        constraints.remainingPaintExtent - constraints.overlap,
      );
      final double layoutExtent = clampDouble(
        _videoHeight - constraints.scrollOffset,
        0.0,
        effectiveRemainingPaintExtent,
      );
      geometry = SliverGeometry(
        scrollExtent: _videoHeight,
        paintOrigin: constraints.overlap,
        paintExtent: math.min(childExtent, effectiveRemainingPaintExtent),
        layoutExtent: layoutExtent,
        maxPaintExtent: _videoHeight,
        maxScrollObstructionExtent: _kMinExtent,
        cacheExtent: layoutExtent > 0.0
            ? -constraints.cacheOrigin + layoutExtent
            : layoutExtent,
        hasVisualOverflow: false,
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child != null && geometry!.visible) {
      context.paintChild(child!, offset);
    }
  }

  @override
  double childMainAxisPosition(RenderBox child) => 0.0;
}

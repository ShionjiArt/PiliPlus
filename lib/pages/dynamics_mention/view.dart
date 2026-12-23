import 'dart:async';

import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/loading_widget/loading_widget.dart';
import 'package:PiliPlus/common/widgets/modal_bottom_sheet_layout.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/sliver/sliver_pinned_header.dart';
import 'package:PiliPlus/common/widgets/view_insets_safe_area.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/dynamic/dyn_mention/group.dart';
import 'package:PiliPlus/models_new/dynamic/dyn_mention/item.dart';
import 'package:PiliPlus/pages/dynamics_mention/controller.dart';
import 'package:PiliPlus/pages/dynamics_mention/widgets/item.dart';
import 'package:PiliPlus/pages/search/controller.dart' show DebounceStreamState;
import 'package:PiliPlus/utils/extension/iterable_ext.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class DynMentionPanel extends StatefulWidget {
  const DynMentionPanel({
    super.key,
    this.scrollController,
    this.onCachePos,
    this.top,
  });

  final ScrollController? scrollController;
  final ValueChanged<double>? onCachePos;
  final MentionItem? top;

  static Future<Object? /* ListOr<MentionItem> */> onDynMention(
    BuildContext context, {
    double offset = 0,
    ValueChanged<double>? onCachePos,
    MentionItem? top,
  }) {
    var snapSizes = const [_size];
    return IOSNativeTabBar.showSheet(
      context: Get.context!,
      isScrollControlled: true,
      constraints: const BoxConstraints(),
      builder: (context) => ModalBottomSheetLayout.width(
        child: ValueListenableBuilder(
          valueListenable: IOSNativeTabBar.verticalBarHidden,
          builder: (context, _, _) {
            // 换了列表（哪怕值一样）面板就会重新吸附，中断正在进行的拖动；
            // 键盘动画的每一帧都会走到这里，所以比例没变时沿用原来的
            final size = _initialSize(context);
            if (size != snapSizes.single) snapSizes = [size];
            return DraggableScrollableSheet(
              expand: false,
              snap: true,
              minChildSize: 0,
              maxChildSize: 1,
              initialChildSize: offset == 0 ? size : 1,
              initialScrollOffset: offset,
              snapSizes: snapSizes,
              builder: (context, scrollController) => DynMentionPanel(
                scrollController: scrollController,
                onCachePos: onCachePos,
                top: top,
              ),
            );
          },
        ),
      ),
    );
  }

  /// 面板默认占的高度
  static const _size = 0.65;

  /// 合上竖屏的视频页里弹窗顶部要为摄像头让出一截，按剩下的高度算会矮一些，
  /// 弹出键盘时盖住搜索框，所以把比例调高补回来
  static double _initialSize(BuildContext context) {
    final inset = IOSNativeTabBar.sheetCameraInset(context);
    if (inset == 0) return _size;
    final height = MediaQuery.sizeOf(context).height;
    return _size * height / (height - inset);
  }

  @override
  State<DynMentionPanel> createState() => _DynMentionPanelState();
}

class _DynMentionPanelState
    extends DebounceStreamState<DynMentionPanel, String> {
  final _controller = Get.put(DynMentionController());
  @override
  Duration get duration => const Duration(milliseconds: 300);

  @override
  void initState() {
    super.initState();
    if (_controller.loadingState.value is Error) {
      _controller.onReload();
    }
  }

  @override
  void onValueChanged(String value) => _controller
    ..enableClear.value = value.isNotEmpty
    ..onRefresh().whenComplete(
      () => WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.scrollController?.jumpToTop(),
      ),
    );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final padding = MediaQuery.paddingOf(context).bottom;
    return Column(
      children: [
        SizedBox(
          height: 35,
          child: Center(
            child: Container(
              width: 32,
              height: 3,
              decoration: BoxDecoration(
                color: theme.colorScheme.outline,
                borderRadius: const BorderRadius.all(Radius.circular(3)),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 5),
          child: TextField(
            focusNode: _controller.focusNode,
            controller: _controller.controller,
            onChanged: ctr!.add,
            decoration: InputDecoration(
              visualDensity: .standard,
              border: const OutlineInputBorder(
                gapPadding: 0,
                borderSide: BorderSide.none,
                borderRadius: BorderRadius.all(Radius.circular(25)),
              ),
              isDense: true,
              filled: true,
              fillColor: theme.colorScheme.onInverseSurface,
              hintText: '输入你想@的人',
              hintStyle: const TextStyle(fontSize: 14),
              prefixIcon: const Padding(
                padding: EdgeInsets.only(left: 12, right: 4),
                child: Icon(Icons.search, size: 20),
              ),
              prefixIconConstraints: const .new(minHeight: 0, minWidth: 0),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              suffixIcon: Obx(
                () => _controller.enableClear.value
                    ? Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: GestureDetector(
                          child: Container(
                            padding: const EdgeInsetsDirectional.all(2),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: theme.colorScheme.secondaryContainer,
                            ),
                            child: Icon(
                              Icons.clear,
                              size: 16,
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                          onTap: () => _controller
                            ..enableClear.value = false
                            ..controller.clear()
                            ..onRefresh().whenComplete(
                              () =>
                                  WidgetsBinding.instance.addPostFrameCallback(
                                    (_) => widget.scrollController?.jumpToTop(),
                                  ),
                            ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              suffixIconConstraints: const BoxConstraints(
                minHeight: 0,
                minWidth: 0,
              ),
            ),
          ),
        ),
        Expanded(
          child: ScaffoldLayout(
            body: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is UserScrollNotification) {
                  if (_controller.focusNode.hasFocus) {
                    _controller.focusNode.unfocus();
                  }
                } else if (notification is ScrollEndNotification) {
                  widget.onCachePos?.call(notification.metrics.pixels);
                }
                return false;
              },
              child: CustomScrollView(
                controller: widget.scrollController,
                slivers: [
                  Obx(
                    () => _buildBody(theme, _controller.loadingState.value),
                  ),
                  SliverToBoxAdapter(child: SizedBox(height: padding + 100)),
                ],
              ),
            ),
            fab: Obx(() {
              return Padding(
                padding: .only(
                  right: kFloatingActionButtonMargin,
                  bottom: kFloatingActionButtonMargin + padding,
                ),
                child: ViewInsetsSafeArea(
                  child: AnimatedSlide(
                    offset: _controller.showBtn.value
                        ? .zero
                        : const Offset(0, 3),
                    duration: const Duration(milliseconds: 120),
                    child: FloatingActionButton(
                      onPressed: () {
                        if (_controller.mentionList.isNullOrEmpty) {
                          _controller.showBtn.value = false;
                          return;
                        }
                        Get.back(result: _controller.mentionList);
                        _controller.showBtn.value = false;
                      },
                      child: const Icon(Icons.check),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _buildBody(
    ThemeData theme,
    LoadingState<List<MentionGroup>?> loadingState,
  ) {
    return switch (loadingState) {
      Loading() => const SliverPadding(
        padding: EdgeInsets.only(top: 8),
        sliver: linearLoading,
      ),
      Success<List<MentionGroup>?>(:final response) =>
        response != null && response.isNotEmpty
            ? SliverMainAxisGroup(
                slivers: [
                  if (_controller.controller.text.isEmpty)
                    if (widget.top case final top?)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const .only(top: 5),
                          child: DynMentionItem(
                            item: top,
                            onTap: () => Get.back(result: top),
                          ),
                        ),
                      ),
                  ...response.map((group) {
                    if (group.items.isNullOrEmpty) {
                      return const SliverToBoxAdapter();
                    }
                    return SliverMainAxisGroup(
                      slivers: [
                        SliverPinnedHeader(
                          backgroundColor:
                              theme.bottomSheetTheme.backgroundColor,
                          child: Padding(
                            padding: const .symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Text(group.groupName!),
                          ),
                        ),
                        SliverList.builder(
                          itemCount: group.items!.length,
                          itemBuilder: (context, index) {
                            final item = group.items![index];
                            return DynMentionItem(
                              item: item,
                              onTap: () => Get.back(result: item),
                              onCheck: (value) =>
                                  _controller.onCheck(value, item),
                            );
                          },
                        ),
                      ],
                    );
                  }),
                ],
              )
            : HttpError(onReload: _controller.onReload),
      Error(:final errMsg) => HttpError(
        errMsg: errMsg,
        onReload: _controller.onReload,
      ),
    };
  }
}

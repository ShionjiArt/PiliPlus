import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/button/style.dart';
import 'package:PiliPlus/common/widgets/flutter/dyn_tab_bar.dart';
import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/flutter/text_field/controller.dart';
import 'package:PiliPlus/common/widgets/gesture/horizontal_drag_gesture_recognizer.dart';
import 'package:PiliPlus/common/widgets/icon/custom_icons.dart';
import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/common/widgets/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/scaffold/floating_app_bar_scaffold.dart';
import 'package:PiliPlus/common/widgets/scaffold/mini_scaffold.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/scroll_behavior.dart';
import 'package:PiliPlus/common/widgets/scroll_physics.dart'
    show ReloadScrollPhysics, platformAlwaysClampingPhysics;
import 'package:PiliPlus/common/widgets/sliver/sliver_floating_header.dart';
import 'package:PiliPlus/common/widgets/sliver/sliver_pinned_gap.dart';
import 'package:PiliPlus/common/widgets/sliver/sliver_to_box_adapter.dart';
import 'package:PiliPlus/common/widgets/tap_region_surface.dart';
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/dynamics.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/reply/reply_option_type.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/common/dyn/common_dyn_page.dart';
import 'package:PiliPlus/pages/common/dyn/dyn_layout.dart';
import 'package:PiliPlus/pages/common/dyn/like_list/controller.dart';
import 'package:PiliPlus/pages/common/dyn/like_list/view.dart';
import 'package:PiliPlus/pages/common/dyn/repost_list/controller.dart';
import 'package:PiliPlus/pages/common/dyn/repost_list/view.dart';
import 'package:PiliPlus/pages/dynamics/widgets/author_panel.dart';
import 'package:PiliPlus/pages/dynamics/widgets/dynamic_panel.dart';
import 'package:PiliPlus/pages/dynamics_create/view.dart';
import 'package:PiliPlus/pages/dynamics_detail/controller.dart';
import 'package:PiliPlus/pages/dynamics_repost/view.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/ios/native_page_actions.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:PiliPlus/utils/reply_scheme_helper.dart';
import 'package:PiliPlus/utils/request_utils.dart';
import 'package:PiliPlus/utils/share_utils.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 切换横竖屏前的滚动位置，见 [_DynamicDetailPageState._saveOffsets]
typedef _Offsets = ({
  /// 正文
  double body,

  /// [tab] 标签页的列表（评论、转发、赞）
  double list,
  int tab,

  /// 记下 [list] 时列表的内容，换了排序或刷新后就不是同一份了
  Object? data,

  /// 正在看的是列表，不是正文。竖屏时两者在同一列里，只能看到一个
  bool showList,
});

class DynamicDetailPage extends StatefulWidget {
  const DynamicDetailPage({super.key});

  @override
  State<DynamicDetailPage> createState() => _DynamicDetailPageState();
}

class _DynamicDetailPageState extends CommonDynPageMultiState<DynamicDetailPage>
    with DynReplyLocateStateMixin {
  late final TabController tabController;
  @override
  late final DynamicDetailController controller;
  late final DynRepostController _repostController;
  late final DynLikeController _likeController;

  /// 顶栏是否浮在内容上面，见 [build]
  bool _floatingAppBar = false;

  late final RxBool _isRefreshing = false.obs;

  void _stopRefresh() {
    if (!mounted) return;
    _isRefreshing.value = false;
  }

  void _onRefresh(Future<void> future) {
    _isRefreshing.value = true;
    future.whenComplete(_stopRefresh);
  }

  @override
  dynamic get arguments => {'item': controller.dynItem};

  @override
  void initState() {
    super.initState();
    tabController = TabController(
      length: DynType.values.length,
      initialIndex: DynType.reply.index,
      vsync: this,
    );

    final args = Get.arguments;
    final item = args['item'] as DynamicItemModel;
    final id = item.idStr.toString();
    if (args['viewComment'] == true || args.containsKey(rootRpIdKey)) {
      WidgetsBinding.instance.addPostFrameCallback(_jumpToComment);
    }
    final stat = item.modules.moduleStat;
    controller = Get.putOrFind<DynamicDetailController>(
      () => DynamicDetailController(count: stat?.comment?.count ?? -1),
      tag: id,
    );
    _repostController = Get.putOrFind<DynRepostController>(
      () => DynRepostController(id, count: stat?.forward?.count ?? -1),
      tag: id,
    );
    _likeController = Get.putOrFind<DynLikeController>(
      () => DynLikeController(id, count: stat?.like?.count ?? -1),
      tag: id,
    );
  }

  /// 正文所在的列表：竖屏时是 NestedScrollView 的外层，横屏时是左栏
  ScrollableState? _scrollable;

  // 竖屏时正文是 NestedScrollView 的头部，横屏时是左栏单独的列表，切换时整个
  // 重建，滚动位置要自己带过去（iPhone Duo 开合、旋转）

  bool? _wasPortrait;

  /// 标签页列表的控制器：竖屏时是 NestedScrollView 的内层，横屏时和左栏共用
  ScrollController? _listController;

  /// 横屏时最后滚动的是不是右栏
  bool _listScrolledLast = false;

  _Offsets? _offsets;

  /// [_offsets] 还没有用到新的布局上
  bool _offsetsPending = false;

  /// 这次竖屏时看过正文、看过列表。没看过的那个，转横屏时回到上次横屏的位置
  bool _bodySeen = true;
  bool _listSeen = true;

  /// 当前标签页的列表。楼中楼面板用自己的控制器，不在这里面
  ScrollPosition? _listPosition(ScrollPosition body) => _listController
      ?.positions
      .where((e) => e != body && e.hasContentDimensions)
      .firstOrNull;

  Object? _listData(int tab) => switch (DynType.values[tab]) {
    .repost => _repostController.loadingState.value.dataOrNull,
    .reply => controller.loadingState.value.dataOrNull,
    .like => _likeController.loadingState.value.dataOrNull,
  };

  /// 竖屏时正文没滚完就是在看正文，滚完了就是在看列表
  bool _onPortraitScroll(ScrollUpdateNotification notification) {
    final body = _scrollable?.position;
    if (notification.metrics.axis == .vertical &&
        body != null &&
        body.hasContentDimensions) {
      if (body.extentAfter < 1) {
        _listSeen = true;
      } else {
        _bodySeen = true;
      }
    }
    return false;
  }

  /// 在布局切换之前调用，此时还是旧的列表
  void _saveOffsets(bool wasPortrait) {
    // 被别的页面盖住，上次的还没恢复，现在的位置无效
    if (_offsetsPending) return;
    final body = _scrollable?.position;
    if (body == null || !body.hasContentDimensions) return;
    final tab = tabController.index;
    final data = _listData(tab);
    final list = _listPosition(body)?.pixels ?? 0;
    if (wasPortrait) {
      // 正文没滚完时列表总在顶部，滚到列表时正文总在末尾；竖屏时没看过的那个
      // 沿用上次横屏时的位置
      final last = _offsets;
      final showList = list > 0 && body.extentAfter < 1;
      _offsets = (
        body: last == null || _bodySeen ? body.pixels : last.body,
        list:
            last == null ||
                _listSeen ||
                last.tab != tab ||
                !identical(last.data, data)
            ? list
            : last.list,
        tab: tab,
        data: data,
        showList: showList,
      );
      _listScrolledLast = showList;
    } else {
      _offsets = (
        body: body.pixels,
        list: list,
        tab: tab,
        data: data,
        showList: list > 0 && _listScrolledLast,
      );
    }
    _offsetsPending = true;
    _restoreOffsets();
  }

  void _restoreOffsets() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final body = _scrollable?.position;
      if (body == null ||
          !body.hasContentDimensions ||
          !TickerMode.getValuesNotifier(context).value.enabled) {
        // 被别的页面盖住，不排版或按切换前的大小排版，等露出来再恢复
        _restoreOffsets();
        return;
      }
      _offsetsPending = false;
      final offsets = _offsets!;
      final list = offsets.tab == tabController.index
          ? _listPosition(body)
          : null;
      // 竖屏时只恢复正在看的那个
      final restoreList = list != null && (!isPortrait || offsets.showList);
      if (!isPortrait || !restoreList) {
        body.jumpTo(math.min(offsets.body, body.maxScrollExtent));
      }
      // 竖屏时 NestedScrollView 会先把正文滚到底。竖屏的位置 Flutter 自己存过，
      // 换到横屏时往往已经在那里了
      if (restoreList && list.pixels != offsets.list) {
        list.jumpTo(offsets.list);
      }
      // 转到竖屏后，从正在看的那个开始算
      _bodySeen = !restoreList;
      _listSeen = restoreList;
    });
  }

  @override
  bool onNotification(UserScrollNotification notification) {
    if (!isPortrait && notification.metrics.axis == .vertical) {
      _listScrolledLast =
          notification.context?.findAncestorStateOfType<ScrollableState>() !=
          _scrollable;
    }
    return super.onNotification(notification);
  }

  @override
  void dispose() {
    _scrollable = null;
    _listController = null;
    if (_nativeRoute case final route?) {
      IOSNativeTabBar.removePageActions(route);
    }
    _statVersion.dispose();
    tabController.dispose();
    super.dispose();
  }

  // iPhone Duo：底部操作栏的转发、分享、评论、点赞也放进竖状态栏。两边共用
  // 下面的方法，任何一边操作后，两边的数字一起更新

  ModalRoute<dynamic>? _nativeRoute;
  bool _nativeUpdateScheduled = false;

  /// 转发数、点赞状态变了，底部操作栏据此重建
  final _statVersion = ValueNotifier(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_wasPortrait case final wasPortrait? when wasPortrait != isPortrait) {
      _saveOffsets(wasPortrait);
    }
    _wasPortrait = isPortrait;
    final route = ModalRoute.of(context);
    if (route != _nativeRoute) {
      if (_nativeRoute case final previous?) {
        IOSNativeTabBar.removePageActions(previous);
      }
      _nativeRoute = route;
      _scheduleNativeActions();
    }
  }

  void _onStatChanged() {
    if (!mounted) return;
    _statVersion.value++;
    _scheduleNativeActions();
  }

  void _scheduleNativeActions() {
    if (!IOSNativeTabBar.isAvailable || _nativeUpdateScheduled) return;
    _nativeUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _nativeUpdateScheduled = false;
      if (mounted) _publishNativeActions();
    });
  }

  void _publishNativeActions() {
    final route = _nativeRoute;
    if (route == null) return;
    final stat = controller.dynItem.modules.moduleStat;
    // 和底部操作栏一样：有数量时显示数量，没有时显示文字
    String caption(DynamicStat? stat, String text) =>
        stat?.count == null ? text : NumUtils.compactCount(stat!.count!);
    IOSNativeTabBar.setPageActions(
      route: route,
      // 从上到下：点赞、评论、转发（带数量）、分享（只放图标），最下面单独
      // 一个发评论（代替页面上的绿色悬浮按钮）。设置里关掉了动态操作栏时
      // 只放发评论。
      // 通话时竖栏顶部更高、下面更短，按钮要尽量紧凑，否则系统会把放不下的
      // 收进 ⋯ 菜单
      actions: [
        if (controller.showDynActionBar) ...[
          NativePageAction(
            id: 'like',
            title: '点赞',
            count: caption(stat?.like, '点赞'),
            selected: stat?.like?.status ?? false,
            selectedColor: colorScheme.primary.toARGB32(),
          ),
          NativePageAction(
            id: 'comment',
            title: '评论',
            count: caption(stat?.comment, '评论'),
          ),
          NativePageAction(
            id: 'repost',
            title: '转发',
            count: caption(stat?.forward, '转发'),
          ),
          // 分享不带数量也不写字
          const NativePageAction(id: 'share', title: '分享'),
        ],
        const NativePageAction(id: 'reply', title: '发评论', standalone: true),
      ],
      onAction: _onNativeAction,
    );
  }

  void _reply() {
    try {
      feedBack();
      controller.onReply(
        null,
        oid: controller.oid,
        replyType: controller.replyType,
        mentionItem: controller.mentionItem,
      );
    } catch (_) {}
  }

  Future<void> _onNativeAction(String id) async {
    if (!mounted || !(_nativeRoute?.isCurrent ?? false)) return;
    switch (id) {
      case 'repost':
        _repost();
      case 'share':
        _share();
      case 'comment':
        _jumpToComment();
      case 'like':
        await _like();
      case 'reply':
        _reply();
    }
  }

  void _repost() {
    final dynItem = controller.dynItem;
    final forward = dynItem.modules.moduleStat?.forward;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => RepostPanel(
        item: dynItem,
        onSuccess: () {
          if (forward != null) {
            forward.count = (forward.count ?? 0) + 1;
            _onStatChanged();
          }
        },
        replyInfo: (oid: controller.oid, replyType: controller.replyType),
        mentionItem: dynItem.modules.moduleAuthor?.mentionItem,
      ),
    );
  }

  void _share() => ShareUtils.shareText(
    '${HttpString.opusBaseUrl}/${controller.dynItem.idStr}',
  );

  Future<void> _like() => RequestUtils.onLikeDynamic(
    controller.dynItem,
    controller.dynItem.modules.moduleStat?.like?.status ?? false,
    _onStatChanged,
  );

  @override
  Widget build(BuildContext context) {
    // iPhone Duo：返回键在竖状态栏里，竖屏时顶栏只在往上滑过作者后才显示
    // 作者。顶栏改为浮在内容上面、平时隐藏，顶部不再空出一条，作者直接在最上面；
    // 标签栏滑到顶时停在顶栏下面（见 [_buildPortrait]）
    _floatingAppBar =
        isPortrait && IOSNativeTabBar.hidesPageBackButton(context);
    return SelectionTapRegionSurface(
      isScrolling: () => _scrollable?.shouldIgnorePointer ?? false,
      // 开合时 [_floatingAppBar] 会变，树的结构保持不变，滚动位置不丢
      child: FloatingAppBarScaffold(
        floating: _floatingAppBar,
        showFloatingAppBar: controller.showTitle,
        appBarBuilder: _buildAppBar,
        body: ViewSafeArea.horizontal(
          child: fabAnimWrapper(
            child: isPortrait ? _buildPortrait() : _buildHorizontal(),
          ),
        ),
        fab: SlideTransition(
          position: fabAnimation,
          child: _buildBottom(),
        ),
      ),
    );
  }

  void _onEdit() {
    final item = controller.dynItem;
    List<RichTextItem>? items;
    final moduleDynamic = item.modules.moduleDynamic;
    final desc = moduleDynamic?.desc;
    final opus = moduleDynamic?.major?.opus;

    Pair<int, String>? topic;
    if (moduleDynamic?.topic case final t?) {
      try {
        topic = Pair(first: t.id!, second: t.name!);
      } catch (_) {
        if (kDebugMode) rethrow;
      }
    }

    final richTextNodes = desc?.richTextNodes ?? opus?.summary?.richTextNodes;
    if (richTextNodes != null && richTextNodes.isNotEmpty) {
      items = <RichTextItem>[];
      final buffer = StringBuffer();
      try {
        for (final e in richTextNodes) {
          if (e.type == 'RICH_TEXT_NODE_TYPE_EMOJI') {
            items.add(
              RichTextItem(
                text: Style.placeHolder,
                rawText: e.origText,
                type: .emoji,
                range: TextRange(
                  start: buffer.length,
                  end: buffer.length + Style.placeHolder.length,
                ),
                emote: Emote(
                  url: e.emoji!.url!,
                  width: 22,
                ),
              ),
            );
            buffer.write(Style.placeHolder);
            continue;
          }
          final range = TextRange(
            start: buffer.length,
            end: buffer.length + e.origText!.length,
          );
          final item = switch (e.type) {
            'RICH_TEXT_NODE_TYPE_AT' => RichTextItem(
              text: e.origText!,
              type: .at,
              range: range,
              id: e.rid,
            ),
            'RICH_TEXT_NODE_TYPE_BV' ||
            'RICH_TEXT_NODE_TYPE_TOPIC' ||
            'RICH_TEXT_NODE_TYPE_LOTTERY' ||
            'RICH_TEXT_NODE_TYPE_VIEW_PICTURE' => RichTextItem(
              text: e.origText!,
              type: .common,
              range: range,
              id: e.rid,
            ),
            'RICH_TEXT_NODE_TYPE_VOTE' => RichTextItem(
              text: e.origText!,
              type: .vote,
              range: range,
              id: e.rid,
            ),
            _ => RichTextItem(
              text: e.origText!,
              range: range,
            ),
          };
          items.add(item);
          buffer.write(e.origText!);
        }

        bool isValid = true;
        int cursor = 0;
        for (final e in items) {
          final range = e.range;
          if (range.start == cursor) {
            cursor = range.end;
          } else {
            isValid = false;
            break;
          }
        }
        assert(isValid);
      } catch (e) {
        if (kDebugMode) rethrow;
      }
    } else {
      final text = desc?.text ?? opus?.summary?.text;
      if (text != null && text.isNotEmpty) {
        items = [
          RichTextItem.fromStart(text),
        ];
      }
    }
    ReplyOptionType? replyOption;
    if (controller.loadingState.value case Error(:final code)) {
      if (code == 12061 || code == 12002) {
        replyOption = .close;
      }
    }
    CreateDynPanel.onCreateDyn(
      context,
      title: opus?.title,
      items: items,
      pics: opus?.pics,
      topic: topic,
      replyOption: replyOption ?? .allow,
      isPrivate: item.modules.moduleAuthor?.badgeText != null,
      editConfig: (
        dynId: item.idStr,
        repostDynId: item.orig?.idStr,
      ),
      onSuccess: () {
        Timer(
          const Duration(milliseconds: 500),
          () async {
            if (!mounted) return;
            final res = await DynamicsHttp.dynamicDetail(id: item.idStr);
            if (res case Success(:final response)) {
              if (mounted) {
                controller.dynItem = response;
                setState(() {});
              }
            }
          },
        );
      },
    );
  }

  PreferredSizeWidget _buildAppBar() => AppBar(
    title: Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Obx(
        () {
          final showTitle = controller.showTitle.value;
          return AnimatedOpacity(
            opacity: showTitle ? 1 : 0,
            duration: const Duration(milliseconds: 300),
            child: IgnorePointer(
              ignoring: !showTitle,
              child: AuthorPanel(
                item: controller.dynItem,
                isDetail: true,
                onSetPubSetting: controller.onSetPubSetting,
                onEdit: _onEdit,
                onSetReplySubject: controller.onSetReplySubject,
              ),
            ),
          );
        },
      ),
    ),
    actions: isPortrait ? null : [ratioWidget(), const SizedBox(width: 16)],
  );

  Widget _buildTabBar() {
    return SizedBox(
      height: 40,
      // 横屏右栏较窄，数字大或字体大时放不下，改为可以左右滑动
      child: LayoutBuilder(
        builder: (_, constraints) => DynTabBar(
          padding: .zero,
          isScrollable: !isPortrait,
          minLabelBarWidth: isPortrait ? null : constraints.maxWidth,
          indicatorSize: .tab,
          tabAlignment: .start,
          controller: tabController,
          labelPadding: const .symmetric(horizontal: 12),
          dividerColor: colorScheme.outline.withValues(alpha: 0.1),
          onTap: (value) {
            if (!tabController.indexIsChanging) {
              final positions = PrimaryScrollController.of(context).positions;
              if (positions.length == 1) {
                final postion = positions.single;
                if (postion.pixels >= postion.maxScrollExtent) {
                  postion.jumpTo(postion.pixels);
                }
                switch (value) {
                  case 0:
                    _onRefresh(_repostController.onRefresh());
                  case 1:
                    _onRefresh(controller.onRefresh());
                  case 2:
                    _onRefresh(_likeController.onRefresh());
                }
              } else if (positions.length > 1) {
                positions.elementAt(1).jumpTo(0);
              }
            }
          },
          tabs: DynType.values
              .map(
                (e) => Tab(
                  child: Obx(() {
                    final count = switch (e) {
                      .repost => _repostController.count.value,
                      .reply => controller.count.value,
                      .like => _likeController.count.value,
                    };
                    return Text(
                      '${e.label}${count < 0 ? '' : ' ${NumUtils.numFormat(count)}'}',
                    );
                  }),
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  Widget _buildTabBody([bool isPortrait = true]) {
    Widget reply = CustomScrollView(
      primary: true,
      key: const PageStorageKey(DynType.reply),
      physics: ReloadScrollPhysics(
        controller: controller,
        parent: isPortrait ? platformAlwaysClampingPhysics : null,
      ),
      slivers: [
        buildReplyHeader(isPortrait),
        Obx(() => replyList(controller.loadingState.value)),
      ],
    );
    if (!isPortrait) {
      reply = refreshIndicator(onRefresh: controller.onRefresh, child: reply);
    }

    final child = Builder(
      builder: (context) {
        _listController = PrimaryScrollController.maybeOf(context);
        return TabBarView(
          controller: tabController,
          hitTestBehavior: .translucent,
          physics: const NeverScrollableScrollPhysics(),
          horizontalDragGestureRecognizer:
              CustomHorizontalDragGestureRecognizer.new,
          children: DynType.values
              .map(
                (e) => switch (e) {
                  .repost => DynRepostPage(
                    isPortrait: isPortrait,
                    id: controller.dynItem.idStr,
                    controller: _repostController,
                  ),
                  .reply => reply,
                  .like => DynLikePage(
                    isPortrait: isPortrait,
                    id: controller.dynItem.idStr,
                    controller: _likeController,
                  ),
                },
              )
              .toList(),
        );
      },
    );
    if (isPortrait) {
      return Stack(
        clipBehavior: .none,
        children: [
          child,
          Positioned(
            left: 0,
            right: 0,
            top: displacement,
            child: RefreshIndicator_(isRefreshing: _isRefreshing),
          ),
        ],
      );
    }
    return child;
  }

  Widget _buildDynPanel() {
    return SliverToBoxWithOffsetAdapter(
      offset: 55,
      onVisibilityChanged: controller.showTitle.call,
      child: Builder(
        builder: (context) {
          _scrollable = Scrollable.maybeOf(context);
          return DynamicPanel(
            item: controller.dynItem,
            isDetail: true,
            isDetailPortraitW: isPortrait,
            onSetPubSetting: controller.onSetPubSetting,
            onEdit: _onEdit,
            onSetReplySubject: controller.onSetReplySubject,
          );
        },
      ),
    );
  }

  List<Widget> _headerSliverBuilder(
    BuildContext context,
    bool innerBoxIsScrolled,
  ) {
    return [
      _buildDynPanel(),
      // 一直保留，不浮动时高度为 0，免得开合时头部的结构变化
      SliverPinnedGap(extent: _floatingAppBar ? kToolbarHeight : 0),
    ];
  }

  Widget _buildPortrait() {
    return DynLayout(
      left: NotificationListener<ScrollUpdateNotification>(
        onNotification: _onPortraitScroll,
        child: NestedScrollView(
          scrollBehavior: const NoOverscrollIndicator(),
          headerSliverBuilder: _headerSliverBuilder,
          body: ScaffoldLayout(
            appBar: _buildTabBar(),
            body: _buildTabBody(),
          ),
        ),
      ),
    );
  }

  Widget _buildHorizontal() {
    return DynLayout(
      left: CustomScrollView(
        primary: true,
        slivers: [
          ViewSliverSafeArea.bottom(
            sliver: _buildDynPanel(),
          ),
        ],
      ),
      right: MiniScaffold(
        body: ScaffoldLayout(
          appBar: _buildTabBar(),
          body: _buildTabBody(false),
        ),
      ),
      ratio: controller.ratio,
    );
  }

  /// iPhone Duo：发评论放进了竖状态栏，页面上的悬浮按钮这时不显示
  Widget _unlessInRail(Widget child) => ValueListenableBuilder(
    valueListenable: IOSNativeTabBar.pageActionsVisible,
    builder: (context, inRail, child) =>
        inRail ? const SizedBox.shrink() : child!,
    child: child,
  );

  Widget _buildBottom() {
    // 设置里关掉了动态操作栏时只显示发评论按钮；竖状态栏里的按钮也按这个
    // 设置决定，两边一致
    if (!controller.showDynActionBar) {
      return _unlessInRail(fabButton);
    }

    final primary = colorScheme.primary;
    final outline = colorScheme.outline;
    final btnStyle = ButtonStyle(
      tapTargetSize: .padded,
      overlayColor: overlayColor(outline),
      foregroundColor: WidgetStatePropertyAll(outline),
      padding: const WidgetStatePropertyAll(.symmetric(horizontal: 15)),
    );

    Widget textIconButton({
      required IconData icon,
      required String text,
      required DynamicStat? stat,
      required ValueChanged<Color> onPressed,
      IconData? activatedIcon,
    }) {
      final bool status;
      final String count;
      if (stat != null) {
        status = stat.status ?? false;
        count = stat.count != null ? NumUtils.numFormat(stat.count) : text;
      } else {
        status = false;
        count = text;
      }
      final color = status ? primary : outline;
      final child = Icon(status ? activatedIcon : icon, size: 16, color: color);
      return TextButton.icon(
        icon: child,
        style: btnStyle,
        onPressed: () => onPressed(child.color!),
        label: Text(count, style: TextStyle(color: color)),
      );
    }

    return Builder(
      builder: (context) {
        final padding = MediaQuery.viewPaddingOf(context);
        return Padding(
          padding: .only(left: padding.left, right: padding.right),
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .end,
            children: [
              // 发评论在竖状态栏里时不显示
              _unlessInRail(
                Padding(
                  padding: const .only(
                    right: kFloatingActionButtonMargin,
                    bottom: kFloatingActionButtonMargin,
                  ),
                  child: replyButton,
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.08),
                    ),
                  ),
                ),
                child: Padding(
                  padding: .only(bottom: padding.bottom),
                  // 竖状态栏里点了转发或点赞，这里也要更新
                  child: ValueListenableBuilder(
                    valueListenable: _statVersion,
                    builder: (context, _, _) {
                      final moduleStat = controller.dynItem.modules.moduleStat;
                      return Row(
                        children: [
                          Expanded(
                            child: textIconButton(
                              icon: FontAwesomeIcons.shareFromSquare,
                              text: '转发',
                              stat: moduleStat?.forward,
                              onPressed: (_) => _repost(),
                            ),
                          ),
                          Expanded(
                            child: textIconButton(
                              icon: CustomIcons.share_node,
                              text: '分享',
                              stat: null,
                              onPressed: (_) => _share(),
                            ),
                          ),
                          Expanded(
                            child: textIconButton(
                              icon: FontAwesomeIcons.comment,
                              text: '评论',
                              stat: moduleStat?.comment,
                              onPressed: _jumpToComment,
                            ),
                          ),
                          Expanded(
                            child: textIconButton(
                              icon: FontAwesomeIcons.thumbsUp,
                              activatedIcon: FontAwesomeIcons.solidThumbsUp,
                              text: '点赞',
                              stat: moduleStat?.like,
                              onPressed: (_) => _like(),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget buildReplyHeader([bool isPortrait = true]) {
    final secondary = colorScheme.secondary;
    final child = Padding(
      padding: const .fromLTRB(12, 2.5, 6, 2.5),
      child: Obx(
        () {
          final sortType = controller.sortType.value;
          return Row(
            mainAxisAlignment: .spaceBetween,
            children: [
              Text(sortType.desc),
              TextButton.icon(
                style: Style.buttonStyle.copyWith(
                  overlayColor: overlayColor(secondary),
                  foregroundColor: WidgetStatePropertyAll(secondary),
                ),
                onPressed: controller.queryBySort,
                icon: Icon(Icons.sort, size: 16, color: secondary),
                label: Text(
                  sortType.descShort,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          );
        },
      ),
    );
    return SliverFloatingHeaderWidget(
      backgroundColor: colorScheme.surface,
      child: child,
    );
  }

  void _jumpToComment([_]) {
    if (!isPortrait) return;
    try {
      final position = PrimaryScrollController.of(context).position;
      position.jumpTo(position.maxScrollExtent);
    } catch (_) {}
  }
}

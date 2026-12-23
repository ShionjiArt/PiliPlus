import 'package:PiliPlus/common/widgets/rail_page_view.dart';
import 'package:PiliPlus/pages/live_room/widgets/live_room_layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _chat = ValueKey('chat');
const _input = ValueKey('input');
const _player = ValueKey('player');

// iPhone Duo 的窗口大小和竖状态栏宽度
const _folded = Size(466, 678);
const _unfoldedLandscape = Size(951, 669);
const _rail = 84.0;

void main() {
  Future<void> pump(
    WidgetTester tester,
    Size size, {
    EdgeInsets padding = EdgeInsets.zero,
    bool isVertical = false,
    bool isFullScreen = false,
    Widget chat = const SizedBox.expand(key: _chat),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: size),
          child: RailViewportScope(
            insets: EdgeInsets.only(right: padding.right),
            windowWidth: size.width,
            child: LiveRoomLayout(
              padding: padding,
              appBarTop: padding.top,
              isVertical: isVertical,
              isPortrait: size.height >= size.width,
              isFullScreen: isFullScreen,
              chat: chat,
              appBar: const SizedBox.expand(),
              player: const SizedBox.expand(key: _player),
              input: const SizedBox.expand(key: _input),
              background: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }

  Rect rect(WidgetTester tester, Key key) => tester.getRect(find.byKey(key));

  group('竖屏', () {
    for (final isVertical in [true, false]) {
      final name = isVertical ? '竖屏直播' : '横屏直播';

      testWidgets('$name：聊天区让开竖状态栏，输入栏和播放器仍是整宽', (tester) async {
        await pump(
          tester,
          _folded,
          padding: const EdgeInsets.only(right: _rail),
          isVertical: isVertical,
        );
        expect(rect(tester, _chat).left, 0);
        expect(rect(tester, _chat).right, _folded.width - _rail);
        expect(rect(tester, _input).width, _folded.width);
        expect(rect(tester, _player).width, _folded.width);

        await pump(
          tester,
          _folded,
          padding: const EdgeInsets.only(left: _rail),
          isVertical: isVertical,
        );
        expect(rect(tester, _chat).left, _rail);
        expect(rect(tester, _chat).right, _folded.width);
      });

      testWidgets('$name：没有左右安全区时聊天区是整宽', (tester) async {
        await pump(tester, _folded, isVertical: isVertical);
        expect(rect(tester, _chat).left, 0);
        expect(rect(tester, _chat).width, _folded.width);
      });
    }

    testWidgets('聊天区左右切换时延伸到竖状态栏下面，每页仍让开它', (tester) async {
      await pump(
        tester,
        _folded,
        padding: const EdgeInsets.only(right: _rail),
        chat: const RailPageView(
          children: [
            SizedBox.expand(key: _chat),
            SizedBox.expand(),
          ],
        ),
      );
      expect(tester.getSize(find.byType(PageView)).width, _folded.width);
      expect(rect(tester, _chat).width, _folded.width - _rail);
    });
  });

  group('横屏', () {
    for (final (name, padding) in [
      ('右边', const EdgeInsets.only(right: _rail)),
      ('左边', const EdgeInsets.only(left: _rail)),
    ]) {
      testWidgets('竖状态栏在$name时按让开它之后的宽度分配', (tester) async {
        await pump(tester, _unfoldedLandscape, padding: padding);
        final player = rect(tester, _player);
        final chat = rect(tester, _chat);
        final input = rect(tester, _input);
        expect(player.left, padding.left);
        expect(player.width, moreOrLessEquals(867 * 0.7));
        expect(chat.left, player.right);
        expect(chat.width, moreOrLessEquals(867 * 0.3));
        expect(chat.right, moreOrLessEquals(951 - padding.right));
        expect(input.left, chat.left);
        expect(input.width, chat.width);
      });
    }

    testWidgets('没有左右安全区时和原来一样', (tester) async {
      await pump(tester, _unfoldedLandscape);
      expect(rect(tester, _player).left, 0);
      expect(rect(tester, _player).width, moreOrLessEquals(951 * 0.7));
      expect(rect(tester, _chat).right, moreOrLessEquals(951));
    });

    testWidgets('全屏时播放器铺满整个屏幕', (tester) async {
      await pump(
        tester,
        _unfoldedLandscape,
        padding: const EdgeInsets.only(right: _rail),
        isFullScreen: true,
      );
      expect(rect(tester, _player), Offset.zero & _unfoldedLandscape);
    });
  });
}

import 'package:PiliPlus/pages/mine/controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../common/dyn/dyn_page_tester.dart';

/// 「进入/退出无痕模式」底部提示条
void main() {
  initDynPageTest();

  setUpAll(
    () => Accounts.account.put(
      '1',
      LoginAccount(
        cookieJar: BiliCookieJar.fromJson({
          'DedeUserID': '1',
          'bili_jct': '1',
        }),
      ),
    ),
  );

  for (final (name, size, padding, left, right) in const [
    ('合上竖屏', foldedPortrait, FakeViewPadding(right: 84, bottom: 34), 0, 84),
    ('合上横屏', Size(678, 466), FakeViewPadding(left: 84, bottom: 21), 84, 0),
  ]) {
    testWidgets('$name时提示条的内容让开竖状态栏，背景铺满', (tester) async {
      tester.setSize(size);
      tester.view
        ..padding = padding
        ..viewPadding = padding;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [FlutterSmartDialog.observer],
          builder: FlutterSmartDialog.init(),
          home: const Scaffold(),
        ),
      );
      MineController.anonymity.value = false;

      Future<void> check(List<String> texts) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        for (final text in texts) {
          final rect = tester.getRect(find.text(text));
          expect(rect.left, greaterThanOrEqualTo(left + 20), reason: text);
          expect(
            rect.right,
            lessThanOrEqualTo(size.width - right - 20),
            reason: text,
          );
        }
        final background = tester.getRect(
          find
              .ancestor(
                of: find.text(texts.first),
                matching: find.byType(ColoredBox),
              )
              .first,
        );
        expect(background.left, 0);
        expect(background.right, size.width);
        expect(background.bottom, size.height);
      }

      MineController.onChangeAnonymity();
      await check(['已进入无痕模式', '保存为永久', '仅本次（默认）']);
      MineController.onChangeAnonymity();
      await check(['已退出无痕模式']);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  }
}

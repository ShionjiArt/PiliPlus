import 'package:PiliPlus/common/widgets/image_viewer/hero_dialog_route.dart';
import 'package:PiliPlus/pages/common/publish/publish_route.dart';
import 'package:PiliPlus/utils/ios/native_navigation_observer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late NativeNavigationObserver observer;
  late List<bool> canGoBack;
  late List<String?> topNames;
  final navigatorKey = GlobalKey<NavigatorState>();

  Future<void> pumpApp(WidgetTester tester) async {
    canGoBack = [];
    topNames = [];
    observer = NativeNavigationObserver(
      onCanGoBackChanged: canGoBack.add,
      onTopRouteChanged: (route) => topNames.add(route?.settings.name),
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: [observer],
        home: const SizedBox(),
      ),
    );
  }

  MaterialPageRoute<void> page(String name) => MaterialPageRoute(
    settings: RouteSettings(name: name),
    builder: (_) => const SizedBox(),
  );

  testWidgets('the root page cannot go back', (tester) async {
    await pumpApp(tester);
    expect(observer.canGoBack, isFalse);
    expect(observer.topRoute?.isFirst, isTrue);
  });

  testWidgets('a pushed page can go back, and popping returns', (
    tester,
  ) async {
    await pumpApp(tester);
    navigatorKey.currentState!.push(page('/detail'));
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isTrue);
    expect(topNames.last, '/detail');

    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isFalse);
    expect(canGoBack.last, isFalse);
  });

  testWidgets('a dialog on a root page is not a secondary page', (
    tester,
  ) async {
    await pumpApp(tester);
    final calls = canGoBack.length;
    showDialog<void>(
      context: navigatorKey.currentContext!,
      builder: (_) => const AlertDialog(),
    );
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isFalse);
    expect(canGoBack.length, calls, reason: 'popups are not reported');

    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isFalse);
    expect(canGoBack.length, calls);
  });

  testWidgets('a bottom sheet over a secondary page keeps that page on top', (
    tester,
  ) async {
    await pumpApp(tester);
    navigatorKey.currentState!.push(page('/detail'));
    await tester.pumpAndSettle();
    showModalBottomSheet<void>(
      context: navigatorKey.currentContext!,
      builder: (_) => const SizedBox(height: 100),
    );
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isTrue);
    expect(observer.topRoute?.settings.name, '/detail');
  });

  testWidgets('replacing a page keeps the stack depth', (tester) async {
    await pumpApp(tester);
    navigatorKey.currentState!.push(page('/a'));
    await tester.pumpAndSettle();
    navigatorKey.currentState!.pushReplacement(page('/b'));
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isTrue);
    expect(observer.topRoute?.settings.name, '/b');

    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isFalse);
  });

  // 系统标签栏按 canGoBack 隐藏（见 IOSNativeTabBar._onCanGoBackChanged）
  testWidgets('the image viewer over the root page hides the tab bar', (
    tester,
  ) async {
    await pumpApp(tester);
    navigatorKey.currentState!.push(
      HeroDialogRoute<void>(pageBuilder: (_, _, _) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isTrue);
    expect(canGoBack.last, isTrue);

    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isFalse);
    expect(canGoBack.last, isFalse);
  });

  testWidgets('a PublishRoute popup over the root page keeps the tab bar', (
    tester,
  ) async {
    await pumpApp(tester);
    final calls = canGoBack.length;
    navigatorKey.currentState!.push(
      PublishRoute<void>(pageBuilder: (_, _, _) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(observer.canGoBack, isFalse);
    expect(canGoBack.length, calls);
  });

  // 竖状态栏的接管按它暂停和恢复，见 VerticalBarOwner
  group('topOpaquePage', () {
    String? top() => observer.topOpaquePage.value?.settings.name;

    testWidgets(
      'a page opened from a popup is on top, then the page below it',
      (
        tester,
      ) async {
        await pumpApp(tester);
        navigatorKey.currentState!.push(page('/video'));
        await tester.pumpAndSettle();
        showModalBottomSheet<void>(
          context: navigatorKey.currentContext!,
          builder: (_) => const SizedBox(height: 100),
        );
        await tester.pumpAndSettle();
        expect(top(), '/video');

        navigatorKey.currentState!.push(page('/detail'));
        await tester.pumpAndSettle();
        expect(top(), '/detail');

        navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        expect(top(), '/video');
      },
    );

    testWidgets('the image viewer does not cover the page below it', (
      tester,
    ) async {
      await pumpApp(tester);
      navigatorKey.currentState!.push(page('/video'));
      await tester.pumpAndSettle();
      navigatorKey.currentState!.push(
        HeroDialogRoute<void>(pageBuilder: (_, _, _) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      expect(top(), '/video');
      expect(observer.topRoute, isA<HeroDialogRoute<void>>());

      navigatorKey.currentState!.push(page('/detail'));
      await tester.pumpAndSettle();
      expect(top(), '/detail');
    });

    testWidgets('follows a replaced page', (tester) async {
      await pumpApp(tester);
      navigatorKey.currentState!.push(page('/a'));
      await tester.pumpAndSettle();
      navigatorKey.currentState!.pushReplacement(page('/b'));
      await tester.pumpAndSettle();
      expect(top(), '/b');
    });
  });

  testWidgets('pageOf finds the page without depending on its route', (
    tester,
  ) async {
    await pumpApp(tester);
    var builds = 0;
    late BuildContext inPage;
    final route = MaterialPageRoute<void>(
      builder: (_) => Builder(
        builder: (context) {
          builds++;
          inPage = context;
          return const SizedBox();
        },
      ),
    );
    navigatorKey.currentState!.push(route);
    await tester.pumpAndSettle();
    expect(observer.pageOf(inPage), same(route));

    late BuildContext inSheet;
    showModalBottomSheet<void>(
      context: inPage,
      builder: (context) {
        inSheet = context;
        return const SizedBox(height: 100);
      },
    );
    await tester.pumpAndSettle();
    expect(builds, 1);
    expect(observer.pageOf(inPage), same(route));
    expect(observer.pageOf(inSheet), isNull);
  });
}

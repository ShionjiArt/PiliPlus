import 'package:PiliPlus/common/widgets/image_viewer/hero_dialog_route.dart';
import 'package:PiliPlus/pages/common/publish/publish_route.dart';
import 'package:PiliPlus/utils/ios/native_navigation_observer.dart';
import 'package:PiliPlus/utils/ios/vertical_bar_owner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('VerticalBarOwner', () {
    late List<bool> sent;
    late List<VoidCallback> pending;
    late VerticalBarOwner owner;

    setUp(() {
      sent = [];
      pending = [];
      owner = VerticalBarOwner(onChanged: sent.add, schedule: pending.add);
    });

    void endFrame() {
      final callbacks = List.of(pending);
      pending.clear();
      for (final callback in callbacks) {
        callback();
      }
    }

    const a = 'A', b = 'B';

    test('B 返回 A：先 A 的 didPopNext 再 B 的 didPop，仍保持隐藏', () {
      owner
        ..claim(b)
        ..claim(a)
        ..release(b);
      endFrame();
      expect(sent.last, isTrue);
      expect(owner.owner, a);
    });

    test('B 返回 A：先 B 的 didPop 再 A 的 didPopNext，仍保持隐藏', () {
      owner
        ..claim(b)
        ..release(b)
        ..claim(a);
      endFrame();
      expect(sent.last, isTrue);
      expect(owner.owner, a);
    });

    test('离开最后一个视频页时恢复显示', () {
      owner
        ..claim(a)
        ..release(a);
      expect(sent.last, isTrue, reason: '等这一帧结束再决定');
      endFrame();
      expect(sent.last, isFalse);
      expect(owner.owner, isNull);
    });

    test('从 A 打开 B 时不会先显示再隐藏', () {
      owner
        ..claim(a)
        ..release(a)
        ..claim(b);
      endFrame();
      expect(sent, [true, true]);
    });

    test('交还后同一帧里又回到最上层，仍保持隐藏', () {
      owner
        ..claim(a)
        ..release(a)
        ..claim(a);
      endFrame();
      expect(sent.last, isTrue);
      expect(owner.owner, a);
    });

    test('不是拥有者的页面交还时什么也不做', () {
      owner
        ..claim(a)
        ..release(b);
      endFrame();
      expect(sent, [true]);
      expect(pending, isEmpty);
    });

    group('记下路由时', () {
      late ValueNotifier<Object?> top;

      setUp(() {
        top = ValueNotifier('routeA');
        owner = VerticalBarOwner(
          onChanged: sent.add,
          schedule: pending.add,
          topPage: top,
        );
      });

      tearDown(() => top.dispose());

      test('被盖住时恢复显示，回到它时再隐藏', () {
        owner.claim(a, route: 'routeA');
        top.value = 'detail';
        expect(sent, [true], reason: '等这一帧结束再决定');
        endFrame();
        expect(sent, [true, false]);
        expect(owner.owner, isNull);

        top.value = 'routeA';
        endFrame();
        expect(sent, [true, false, true]);
        expect(owner.owner, a);
      });

      test('被盖住时再接管（开合、回到前台）不会去改竖状态栏', () {
        owner.claim(a, route: 'routeA');
        top.value = 'detail';
        endFrame();
        sent.clear();

        owner.claim(a, route: 'routeA', statusBar: true);
        endFrame();
        expect(sent, isEmpty);

        // 回来后用的是最新的设置
        top.value = 'routeA';
        endFrame();
        expect(sent, [true]);
        expect(owner.hidesStatusBar, isTrue);
      });

      test('被盖住的 A 再接管时抢不走最上层的 B', () {
        owner.claim(a, route: 'routeA');
        top.value = 'routeB';
        owner
          ..claim(b, route: 'routeB', statusBar: true)
          ..claim(a, route: 'routeA');
        endFrame();
        expect(owner.owner, b);
        expect(owner.hidesStatusBar, isTrue);
        expect(sent, everyElement(isTrue));
      });

      test('一次退回多个页面时不会先隐藏再显示', () {
        owner.claim(a, route: 'routeA');
        top.value = 'detail';
        endFrame();
        sent.clear();

        // detail → A → 主页
        top
          ..value = 'routeA'
          ..value = 'home';
        owner.release(a);
        endFrame();
        expect(sent, isEmpty);
      });
    });
  });

  // 用真实的 Navigator 和 RouteObserver 验证通知顺序，页面的写法和视频页一致
  group('与 RouteObserver 一起', () {
    late List<bool> sent;
    late VerticalBarOwner owner;
    late RouteObserver<PageRoute<dynamic>> observer;
    final navigatorKey = GlobalKey<NavigatorState>();

    Future<void> pumpApp(WidgetTester tester) async {
      sent = [];
      owner = VerticalBarOwner(
        onChanged: sent.add,
        schedule: (callback) {
          WidgetsBinding.instance.addPostFrameCallback((_) => callback());
        },
      );
      observer = RouteObserver<PageRoute<dynamic>>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [observer],
          home: const Text('home'),
        ),
      );
    }

    Future<void> pushVideo(WidgetTester tester, String name) async {
      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              _FakeVideoPage(name: name, owner: owner, observer: observer),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> pop(WidgetTester tester) async {
      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
    }

    testWidgets('视频 A → 视频 B → 返回 A：竖状态栏保持隐藏', (tester) async {
      await pumpApp(tester);
      await pushVideo(tester, 'A');
      expect(sent.last, isTrue);

      await pushVideo(tester, 'B');
      expect(sent.last, isTrue);
      expect(sent, isNot(contains(false)), reason: '打开 B 时不应闪一下');

      await pop(tester);
      expect(sent.last, isTrue);
      expect(owner.owner, isA<_FakeVideoPageState>());
    });

    testWidgets('离开最后一个视频页时恢复显示', (tester) async {
      await pumpApp(tester);
      await pushVideo(tester, 'A');
      await pushVideo(tester, 'B');
      await pop(tester);
      await pop(tester);
      expect(sent.last, isFalse);
      expect(owner.owner, isNull);
    });

    testWidgets('停在 B 时被盖住的 A 开合、旋转也不会改回显示', (tester) async {
      await pumpApp(tester);
      await pushVideo(tester, 'A');
      await pushVideo(tester, 'B');
      sent.clear();

      // 开合、旋转会让所有页面的 MediaQuery 变化
      tester.view.physicalSize = const Size(2400, 1600);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpAndSettle();
      expect(sent, everyElement(isTrue));
      expect(sent, isNotEmpty);
    });
  });

  // 和 App 一样同时用 RouteObserver 和 NativeNavigationObserver。从弹窗、输入框里
  // 打开新页面时，RouteObserver 不通知下面的视频页
  group('从弹窗里打开新页面', () {
    late List<bool> sent;
    late VerticalBarOwner owner;
    late RouteObserver<PageRoute<dynamic>> observer;
    late NativeNavigationObserver navigation;
    final navigatorKey = GlobalKey<NavigatorState>();
    NavigatorState navigator() => navigatorKey.currentState!;

    Future<void> pumpApp(WidgetTester tester) async {
      sent = [];
      navigation = NativeNavigationObserver(onCanGoBackChanged: (_) {});
      owner = VerticalBarOwner(
        onChanged: sent.add,
        schedule: (callback) {
          WidgetsBinding.instance.addPostFrameCallback((_) => callback());
          WidgetsBinding.instance.ensureVisualUpdate();
        },
        topPage: navigation.topOpaquePage,
      );
      // 只认普通页面，和 App 里的 RouteObserver<GetPageRoute> 一样收不到大图
      observer = RouteObserver<MaterialPageRoute<dynamic>>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [observer, navigation],
          home: const Text('home'),
        ),
      );
    }

    Future<void> pushVideo(WidgetTester tester, String name) async {
      navigator().push(
        MaterialPageRoute<void>(
          builder: (_) => _FakeVideoPage(
            name: name,
            owner: owner,
            observer: observer,
            navigation: navigation,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> pushDetail(WidgetTester tester) async {
      navigator().push(
        MaterialPageRoute<void>(builder: (_) => const Text('detail')),
      );
      await tester.pumpAndSettle();
    }

    Future<void> pop(WidgetTester tester) async {
      navigator().pop();
      await tester.pumpAndSettle();
    }

    void openSheet() => showModalBottomSheet<void>(
      context: navigatorKey.currentContext!,
      builder: (_) => const SizedBox(height: 100),
    );

    void openDialog() => showDialog<void>(
      context: navigatorKey.currentContext!,
      builder: (_) => const AlertDialog(),
    );

    void openInput() => navigator().push(
      PublishRoute<void>(pageBuilder: (_, _, _) => const SizedBox()),
    );

    for (final (name, open) in [
      ('底部弹窗', openSheet),
      ('对话框', openDialog),
      ('评论输入框', openInput),
    ]) {
      testWidgets('$name → 普通页面：恢复显示；返回后再隐藏', (tester) async {
        await pumpApp(tester);
        await pushVideo(tester, 'A');
        open();
        await tester.pumpAndSettle();
        expect(sent, everyElement(isTrue), reason: '弹窗开着时仍然隐藏');

        await pushDetail(tester);
        expect(sent.last, isFalse);

        // 在新页面上开合、旋转，被盖住的视频页不能又去隐藏
        tester.view.physicalSize = const Size(2400, 1600);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpAndSettle();
        expect(sent.last, isFalse);

        await pop(tester);
        expect(sent.last, isTrue);
        await pop(tester);
        expect(sent.last, isTrue);
        await pop(tester);
        expect(sent.last, isFalse);
        expect(owner.owner, isNull);
      });

      testWidgets('$name → 视频 B → 返回 A：一直隐藏', (tester) async {
        await pumpApp(tester);
        await pushVideo(tester, 'A');
        open();
        await tester.pumpAndSettle();
        await pushVideo(tester, 'B');
        await pop(tester);
        expect(find.text('B', skipOffstage: false), findsNothing);
        expect(sent, everyElement(isTrue));
        expect((owner.owner! as _FakeVideoPageState).widget.name, 'A');
      });
    }

    testWidgets('视频 A 直接打开视频 B 再返回：一直隐藏', (tester) async {
      await pumpApp(tester);
      await pushVideo(tester, 'A');
      await pushVideo(tester, 'B');
      await pop(tester);
      expect(sent, everyElement(isTrue));
      expect((owner.owner! as _FakeVideoPageState).widget.name, 'A');
      await pop(tester);
      expect(sent.last, isFalse);
    });

    testWidgets('视频 A 直接打开普通页面再返回', (tester) async {
      await pumpApp(tester);
      await pushVideo(tester, 'A');
      await pushDetail(tester);
      expect(sent.last, isFalse);
      await pop(tester);
      expect(sent.last, isTrue);
    });

    testWidgets('视频 A 被视频 B 替换：一直隐藏，离开后恢复', (tester) async {
      await pumpApp(tester);
      await pushVideo(tester, 'A');
      navigator().pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => _FakeVideoPage(
            name: 'B',
            owner: owner,
            observer: observer,
            navigation: navigation,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(sent, everyElement(isTrue));
      await pop(tester);
      expect(sent.last, isFalse);
      expect(owner.owner, isNull);
    });

    testWidgets('看大图时照旧隐藏', (tester) async {
      await pumpApp(tester);
      await pushVideo(tester, 'A');
      navigator().push(
        HeroDialogRoute<void>(pageBuilder: (_, _, _) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      expect(sent, everyElement(isTrue));
      await pop(tester);
      expect(sent, everyElement(isTrue));
    });
  });
}

class _FakeVideoPage extends StatefulWidget {
  const _FakeVideoPage({
    required this.name,
    required this.owner,
    required this.observer,
    this.navigation,
  });

  final String name;
  final VerticalBarOwner owner;
  final RouteObserver<PageRoute<dynamic>> observer;
  final NativeNavigationObserver? navigation;

  @override
  State<_FakeVideoPage> createState() => _FakeVideoPageState();
}

class _FakeVideoPageState extends State<_FakeVideoPage> with RouteAware {
  bool _isOnTop = false;
  bool _subscribed = false;

  void _update() {
    if (_isOnTop) {
      widget.owner.claim(this, route: widget.navigation?.pageOf(context));
    } else {
      widget.owner.release(this);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_subscribed) {
      _subscribed = true;
      widget.observer.subscribe(this, ModalRoute.of(context)! as PageRoute);
    }
    MediaQuery.sizeOf(context);
    if (_isOnTop) _update();
  }

  @override
  void didPush() => _isOnTop = true;

  @override
  void didPop() {
    _isOnTop = false;
    _update();
  }

  @override
  void didPushNext() {
    _isOnTop = false;
    _update();
  }

  @override
  void didPopNext() {
    _isOnTop = true;
    _update();
  }

  @override
  void dispose() {
    widget.observer.unsubscribe(this);
    widget.owner.release(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(widget.name);
}

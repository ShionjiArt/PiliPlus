import 'package:PiliPlus/common/widgets/rail_page_view.dart';
import 'package:PiliPlus/utils/ios/native_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(() => IOSNativeTabBar.safeArea.value = null);

  // 打开大图的一两帧里用记下的安全区，不用原生层的
  const kept = EdgeInsets.only(top: 40, bottom: 10);

  late EdgeInsets padding;
  late EdgeInsets? rail;

  Widget app({required bool overridePadding}) => MediaQuery(
    data: const MediaQueryData(
      size: Size(466, 678),
      padding: kept,
      viewPadding: kept,
    ),
    child: NativeSafeArea(
      scale: 1,
      overridePadding: overridePadding,
      child: _Stateful(
        onBuild: (context) {
          padding = MediaQuery.paddingOf(context);
          rail = RailViewportScope.of(context)?.insets;
        },
      ),
    ),
  );

  for (final (name, insets) in [
    ('有原生容器', const EdgeInsets.only(right: 84, bottom: 34)),
    ('没有原生容器', null),
  ]) {
    testWidgets('$name：是否覆盖内边距只改数值，不重建下面的组件', (tester) async {
      IOSNativeTabBar.safeArea.value = insets;
      await tester.pumpWidget(app(overridePadding: true));
      final state = tester.state(find.byType(_Stateful));
      expect(padding, insets ?? kept);

      await tester.pumpWidget(app(overridePadding: false));
      expect(padding, kept);
      if (insets != null) {
        expect(rail, const EdgeInsets.only(right: 84), reason: '竖状态栏的位置照常给出');
      }
      expect(tester.state(find.byType(_Stateful)), same(state));

      await tester.pumpWidget(app(overridePadding: true));
      expect(padding, insets ?? kept);
      expect(tester.state(find.byType(_Stateful)), same(state));
    });
  }
}

class _Stateful extends StatefulWidget {
  const _Stateful({required this.onBuild});

  final void Function(BuildContext context) onBuild;

  @override
  State<_Stateful> createState() => _StatefulState();
}

class _StatefulState extends State<_Stateful> {
  @override
  Widget build(BuildContext context) {
    widget.onBuild(context);
    return const SizedBox();
  }
}
